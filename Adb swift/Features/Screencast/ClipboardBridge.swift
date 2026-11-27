import AppKit
import Network

/// Two-way Mac ⇄ Android clipboard sync without a mirroring window.
///
/// Runs the scrcpy server bundled with the installed scrcpy (video/audio off, control on) and speaks
/// its control protocol directly: the phone pushes CLIPBOARD messages whenever its clipboard changes,
/// and we send SET_CLIPBOARD whenever the Mac pasteboard changes. Protocol per scrcpy
/// app/src/control_msg.c and device_msg.c; the server rejects a client whose version differs,
/// so the version is read from the same scrcpy binary that ships the server jar.
@MainActor
final class ClipboardBridge {
    private static let deviceJarPath = "/data/local/tmp/adbswift-clipboard-server.jar"
    private static let setClipboardType: UInt8 = 9 // SC_CONTROL_MSG_TYPE_SET_CLIPBOARD
    private static let deviceClipboardType: UInt8 = 0 // DEVICE_MSG_TYPE_CLIPBOARD
    private static let deviceAckClipboardType: UInt8 = 1 // DEVICE_MSG_TYPE_ACK_CLIPBOARD
    private static let maxTextBytes = (1 << 18) - 14 // SC_CONTROL_MSG_CLIPBOARD_TEXT_MAX_LENGTH

    private let adbPath: String
    private let serial: String
    private let onStop: (String?) -> Void

    private var serverProcess: Process?
    private var connection: NWConnection?
    private var forwardPort: Int?
    private var pollTimer: Timer?
    private var lastChangeCount = NSPasteboard.general.changeCount
    private var lastSyncedText: String?
    private var isStopped = false

    /// `onStop` gets nil when stopped on purpose, or the reason when the session died.
    init(adbPath: String, serial: String, onStop: @escaping (String?) -> Void) {
        self.adbPath = adbPath
        self.serial = serial
        self.onStop = onStop
    }

    func start(scrcpyPath: String, client: ADBClient) async {
        do {
            let version = try await Self.scrcpyVersion(scrcpyPath: scrcpyPath, client: client)
            let jar = URL(fileURLWithPath: scrcpyPath).resolvingSymlinksInPath()
                .deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("share/scrcpy/scrcpy-server").path
            guard FileManager.default.fileExists(atPath: jar) else {
                throw BridgeError(String(localized: "scrcpy-server not found next to scrcpy (\(jar))."))
            }

            let scid = String(format: "%08x", UInt32.random(in: 1...0x7fff_ffff))
            _ = try await client.runADB(adbPath: adbPath, arguments: ["push", jar, Self.deviceJarPath], deviceSerial: serial)
            let portText = try await client.runADB(
                adbPath: adbPath,
                arguments: ["forward", "tcp:0", "localabstract:scrcpy_\(scid)"],
                deviceSerial: serial
            )
            guard let port = Int(portText.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                throw BridgeError(String(localized: "adb forward did not return a port."))
            }
            forwardPort = port
            guard !isStopped else { return cleanUp() }

            try launchServer(version: version, scid: scid)
            let connection = try await connect(port: port)
            guard !isStopped else { return cleanUp() }
            self.connection = connection

            startPollingPasteboard()
            try await readDeviceMessages(connection)
        } catch {
            finish(reason: (error as? BridgeError)?.message ?? error.localizedDescription)
            return
        }
        finish(reason: String(localized: "The device closed the clipboard connection."))
    }

    func stop() {
        guard !isStopped else { return }
        isStopped = true
        cleanUp()
    }

    // MARK: - Session

    private func launchServer(version: String, scid: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: adbPath)
        process.arguments = [
            "-s", serial, "shell",
            "CLASSPATH=\(Self.deviceJarPath)", "app_process", "/", "com.genymobile.scrcpy.Server", version,
            "scid=\(scid)", "log_level=warn", "video=false", "audio=false", "tunnel_forward=true", "cleanup=false",
        ]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in self.finish(reason: String(localized: "The clipboard server stopped on the device.")) }
        }
        try process.run()
        serverProcess = process
    }

    /// adb accepts the TCP connection before the server listens, then drops it; the server's
    /// one dummy byte is what proves it is really there (same retry scheme as scrcpy's client).
    private func connect(port: Int) async throws -> NWConnection {
        for _ in 0..<100 {
            guard !isStopped else { throw CancellationError() }
            let connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(integerLiteral: UInt16(port)), using: .tcp)
            connection.start(queue: .main)
            if (try? await Self.receive(connection, count: 1)) != nil {
                _ = try await Self.receive(connection, count: 64) // device name field
                return connection
            }
            connection.cancel()
            try await Task.sleep(for: .milliseconds(100))
        }
        throw BridgeError(String(localized: "Could not connect to the device clipboard server."))
    }

    private func readDeviceMessages(_ connection: NWConnection) async throws {
        while !isStopped {
            let type = try await Self.receive(connection, count: 1).first ?? .max
            switch type {
            case Self.deviceClipboardType:
                let length = Int(try await Self.receive(connection, count: 4).bigEndianUInt32)
                let data = length > 0 ? try await Self.receive(connection, count: length) : Data()
                applyPhoneClipboard(String(decoding: data, as: UTF8.self))
            case Self.deviceAckClipboardType:
                _ = try await Self.receive(connection, count: 8)
            default:
                // UHID output is never requested; anything else means the stream is out of sync.
                throw BridgeError(String(localized: "Unknown message from the device (\(type))."))
            }
        }
    }

    // MARK: - Phone → Mac

    private func applyPhoneClipboard(_ text: String) {
        guard text != lastSyncedText else { return }
        lastSyncedText = text
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        lastChangeCount = pasteboard.changeCount
    }

    // MARK: - Mac → phone

    /// ponytail: NSPasteboard has no change notification; 0.5 s changeCount polling is what every clipboard tool does.
    private func startPollingPasteboard() {
        lastChangeCount = NSPasteboard.general.changeCount
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pushMacClipboardIfChanged() }
        }
    }

    private func pushMacClipboardIfChanged() {
        let pasteboard = NSPasteboard.general
        guard pasteboard.changeCount != lastChangeCount else { return }
        lastChangeCount = pasteboard.changeCount

        // Password managers flag secrets as concealed/transient (nspasteboard.org); those never leave the Mac.
        let types = pasteboard.types?.map(\.rawValue) ?? []
        guard !types.contains("org.nspasteboard.ConcealedType"),
              !types.contains("org.nspasteboard.TransientType"),
              let text = pasteboard.string(forType: .string),
              text != lastSyncedText,
              let connection else { return }
        lastSyncedText = text

        var payload = Data(text.utf8)
        if payload.count > Self.maxTextBytes {
            // A cut mid-character decodes to one trailing U+FFFD; dropping it keeps valid UTF-8 under the limit.
            var cut = String(decoding: payload.prefix(Self.maxTextBytes), as: UTF8.self)
            if cut.last == "\u{FFFD}" { cut.removeLast() }
            payload = Data(cut.utf8)
        }
        var message = Data([Self.setClipboardType])
        message.append(contentsOf: Self.bigEndianBytes(UInt64(0))) // sequence 0 = no ACK wanted
        message.append(0) // paste = false: only set the clipboard
        message.append(contentsOf: Self.bigEndianBytes(UInt32(payload.count)))
        message.append(payload)
        connection.send(content: message, completion: .contentProcessed { _ in })
    }

    // MARK: - Teardown

    private func finish(reason: String) {
        guard !isStopped else { return }
        isStopped = true
        cleanUp()
        onStop(reason)
    }

    private func cleanUp() {
        pollTimer?.invalidate()
        pollTimer = nil
        connection?.cancel()
        connection = nil
        if let serverProcess, serverProcess.isRunning {
            serverProcess.terminationHandler = nil
            serverProcess.terminate()
        }
        serverProcess = nil
        if let forwardPort {
            let remove = Process()
            remove.executableURL = URL(fileURLWithPath: adbPath)
            remove.arguments = ["-s", serial, "forward", "--remove", "tcp:\(forwardPort)"]
            try? remove.run()
        }
        forwardPort = nil
    }

    // MARK: - Helpers

    private static func scrcpyVersion(scrcpyPath: String, client: ADBClient) async throws -> String {
        let output = try await client.executeProcess(executablePath: scrcpyPath, arguments: ["--version"])
        let firstLine = String(decoding: output.stdout, as: UTF8.self).split(separator: "\n").first ?? ""
        let parts = firstLine.split(separator: " ")
        guard parts.count >= 2, parts[0] == "scrcpy" else {
            throw BridgeError(String(localized: "Could not read the scrcpy version."))
        }
        return String(parts[1])
    }

    private static func receive(_ connection: NWConnection, count: Int) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let data, data.count == count {
                    continuation.resume(returning: data)
                } else {
                    continuation.resume(throwing: BridgeError(String(localized: "Connection closed by the device.")))
                }
            }
        }
    }

    private static func bigEndianBytes<T: FixedWidthInteger>(_ value: T) -> [UInt8] {
        withUnsafeBytes(of: value.bigEndian, Array.init)
    }
}

private struct BridgeError: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

private extension Data {
    var bigEndianUInt32: UInt32 { reduce(0) { $0 << 8 | UInt32($1) } }
}

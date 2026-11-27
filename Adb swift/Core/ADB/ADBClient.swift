import Foundation

actor ADBClient {
    static let shared = ADBClient()

    struct CommandOutput: Sendable {
        let stdout: Data
        let stderr: Data
        let exitCode: Int32
    }

    /// Executes an external binary and returns its raw stdout/stderr Data.
    func executeProcess(
        executablePath: String,
        arguments: [String],
        extraEnvironment: [String: String] = [:]
    ) async throws -> CommandOutput {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executablePath)
            process.arguments = arguments
            if !extraEnvironment.isEmpty {
                process.environment = ProcessInfo.processInfo.environment.merging(extraEnvironment) { $1 }
            }

            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe

            // Drain pipes concurrently on background queues to prevent buffer deadlocks on large outputs
            let stdoutBox = DataCollector()
            let stderrBox = DataCollector()

            stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
                let chunk = handle.availableData
                if !chunk.isEmpty {
                    stdoutBox.append(chunk)
                }
            }

            stderrPipe.fileHandleForReading.readabilityHandler = { handle in
                let chunk = handle.availableData
                if !chunk.isEmpty {
                    stderrBox.append(chunk)
                }
            }

            process.terminationHandler = { terminatedProcess in
                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                stderrPipe.fileHandleForReading.readabilityHandler = nil

                let remainingOut = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                if !remainingOut.isEmpty {
                    stdoutBox.append(remainingOut)
                }
                let remainingErr = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                if !remainingErr.isEmpty {
                    stderrBox.append(remainingErr)
                }

                let output = CommandOutput(
                    stdout: stdoutBox.data,
                    stderr: stderrBox.data,
                    exitCode: terminatedProcess.terminationStatus
                )
                continuation.resume(returning: output)
            }

            do {
                try process.run()
            } catch {
                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                stderrPipe.fileHandleForReading.readabilityHandler = nil
                continuation.resume(throwing: ADBError.processLaunchFailed(reason: error.localizedDescription))
            }
        }
    }

    /// Executes an ADB command returning raw Data (useful for screencap, binary pulls, etc.)
    func runADBData(
        adbPath: String,
        arguments: [String],
        deviceSerial: String? = nil
    ) async throws -> Data {
        var fullArgs: [String] = []
        if let deviceSerial, !deviceSerial.isEmpty {
            fullArgs.append(contentsOf: ["-s", deviceSerial])
        }
        fullArgs.append(contentsOf: arguments)

        let output = try await executeProcess(executablePath: adbPath, arguments: fullArgs)
        guard output.exitCode == 0 else {
            let errText = String(data: output.stderr, encoding: .utf8) ?? ""
            let outText = String(data: output.stdout, encoding: .utf8) ?? ""
            throw ADBError.commandFailed(
                command: (["adb"] + fullArgs).joined(separator: " "),
                exitCode: output.exitCode,
                stderr: errText.isEmpty ? outText : errText
            )
        }
        return output.stdout
    }

    /// Executes an ADB command returning UTF-8 decoded string output.
    func runADB(
        adbPath: String,
        arguments: [String],
        deviceSerial: String? = nil
    ) async throws -> String {
        let data = try await runADBData(adbPath: adbPath, arguments: arguments, deviceSerial: deviceSerial)
        return String(decoding: data, as: UTF8.self)
    }

    /// Streams lines from a long-running ADB command (e.g. `logcat`, `top`, `shell`).
    nonisolated func streamADBLines(
        adbPath: String,
        arguments: [String],
        deviceSerial: String? = nil
    ) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: adbPath)

            var fullArgs: [String] = []
            if let deviceSerial, !deviceSerial.isEmpty {
                fullArgs.append(contentsOf: ["-s", deviceSerial])
            }
            fullArgs.append(contentsOf: arguments)
            process.arguments = fullArgs

            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe

            let lineBuffer = LineBuffer()

            stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                guard !data.isEmpty else { return }
                let lines = lineBuffer.append(data)
                for line in lines {
                    continuation.yield(line)
                }
            }

            process.terminationHandler = { terminatedProcess in
                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                if let tail = lineBuffer.flushRemaining(), !tail.isEmpty {
                    continuation.yield(tail)
                }
                if terminatedProcess.terminationStatus == 0 || terminatedProcess.terminationReason == .uncaughtSignal {
                    continuation.finish()
                } else {
                    let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                    let errStr = String(data: errData, encoding: .utf8) ?? ""
                    continuation.finish(
                        throwing: ADBError.commandFailed(
                            command: (["adb"] + fullArgs).joined(separator: " "),
                            exitCode: terminatedProcess.terminationStatus,
                            stderr: errStr
                        )
                    )
                }
            }

            continuation.onTermination = { _ in
                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                if process.isRunning {
                    process.terminate()
                }
            }

            do {
                try process.run()
            } catch {
                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                continuation.finish(throwing: ADBError.processLaunchFailed(reason: error.localizedDescription))
            }
        }
    }

    // MARK: - High-level Phase 1 ADB Operations

    func fetchVersion(adbPath: String) async throws -> String {
        let raw = try await runADB(adbPath: adbPath, arguments: ["version"])
        return raw.components(separatedBy: .newlines).first ?? raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func listDevices(adbPath: String) async throws -> [ADBDevice] {
        let raw = try await runADB(adbPath: adbPath, arguments: ["devices", "-l"])
        return ADBDevice.parseDevicesOutput(raw)
    }

    func restartServer(adbPath: String) async throws {
        _ = try? await executeProcess(executablePath: adbPath, arguments: ["kill-server"])
        _ = try await runADB(adbPath: adbPath, arguments: ["start-server"])
    }

    func connectWireless(hostPort: String, adbPath: String) async throws -> String {
        let out = try await runADB(adbPath: adbPath, arguments: ["connect", hostPort])
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func disconnectWireless(hostPort: String, adbPath: String) async throws -> String {
        let out = try await runADB(adbPath: adbPath, arguments: ["disconnect", hostPort])
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func pairWireless(hostPort: String, code: String, adbPath: String) async throws -> String {
        let out = try await runADB(adbPath: adbPath, arguments: ["pair", hostPort, code])
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func enableTCPIPMode(port: Int = 5555, deviceSerial: String, adbPath: String) async throws -> String {
        let out = try await runADB(adbPath: adbPath, arguments: ["tcpip", "\(port)"], deviceSerial: deviceSerial)
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func listAVDs(emulatorPath: String) async throws -> [String] {
        let output = try await executeProcess(executablePath: emulatorPath, arguments: ["-list-avds"])
        let text = String(decoding: output.stdout, as: UTF8.self)
        return text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("INFO") && !$0.hasPrefix("WARNING") }
    }

    nonisolated func launchAVD(name: String, wipeData: Bool = false, emulatorPath: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: emulatorPath)
        var args = ["-avd", name]
        if wipeData {
            args.append("-wipe-data")
        }
        process.arguments = args
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }
}

// MARK: - Thread-safe helpers for Process Pipe reading

private final class DataCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()

    nonisolated init() {}

    nonisolated func append(_ chunk: Data) {
        lock.lock()
        buffer.append(chunk)
        lock.unlock()
    }

    nonisolated var data: Data {
        lock.lock()
        defer { lock.unlock() }
        return buffer
    }
}

private final class LineBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var partial = Data()

    nonisolated init() {}

    nonisolated func append(_ chunk: Data) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        partial.append(chunk)

        var lines: [String] = []
        let newlineByte = UInt8(ascii: "\n")
        while let range = partial.firstRange(of: Data([newlineByte])) {
            let lineData = partial.subdata(in: partial.startIndex..<range.lowerBound)
            partial.removeSubrange(partial.startIndex..<range.upperBound)
            var line = String(decoding: lineData, as: UTF8.self)
            if line.hasSuffix("\r") {
                line.removeLast()
            }
            lines.append(line)
        }
        return lines
    }

    nonisolated func flushRemaining() -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard !partial.isEmpty else { return nil }
        let line = String(decoding: partial, as: UTF8.self)
        partial.removeAll()
        return line
    }
}

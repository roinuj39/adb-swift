import Foundation
import Synchronization

actor ADBClient {
    static let shared = ADBClient()

    struct CommandOutput: Sendable {
        let stdout: Data
        let stderr: Data
        let exitCode: Int32
    }

    /// Executes an external binary and returns its raw stdout/stderr Data.
    /// Cancelling the calling task terminates the child process.
    func executeProcess(
        executablePath: String,
        arguments: [String],
        extraEnvironment: [String: String] = [:]
    ) async throws -> CommandOutput {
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

        // Drain both pipes as data arrives so large outputs never fill the kernel buffer and deadlock.
        let stdoutBox = DataCollector()
        let stderrBox = DataCollector()
        stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
            stdoutBox.append(handle.availableData)
        }
        stderrPipe.fileHandleForReading.readabilityHandler = { handle in
            stderrBox.append(handle.availableData)
        }

        let box = ProcessBox(process)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                process.terminationHandler = { terminatedProcess in
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.fileHandleForReading.readabilityHandler = nil
                    stdoutBox.append(stdoutPipe.fileHandleForReading.readDataToEndOfFile())
                    stderrBox.append(stderrPipe.fileHandleForReading.readDataToEndOfFile())
                    continuation.resume(returning: CommandOutput(
                        stdout: stdoutBox.data,
                        stderr: stderrBox.data,
                        exitCode: terminatedProcess.terminationStatus
                    ))
                }
                do {
                    try process.run()
                } catch {
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.fileHandleForReading.readabilityHandler = nil
                    continuation.resume(throwing: ADBError.processLaunchFailed(reason: error.localizedDescription))
                }
            }
        } onCancel: {
            box.terminate()
        }
    }

    /// Executes an ADB command returning raw Data (useful for screencap, binary pulls, etc.)
    func runADBData(
        adbPath: String,
        arguments: [String],
        deviceSerial: String? = nil
    ) async throws -> Data {
        let fullArgs = Self.adbArguments(arguments, deviceSerial: deviceSerial)
        let output = try await executeProcess(executablePath: adbPath, arguments: fullArgs)
        try Task.checkCancellation()
        guard output.exitCode == 0 else {
            let errText = String(decoding: output.stderr, as: UTF8.self)
            let outText = String(decoding: output.stdout, as: UTF8.self)
            throw ADBError.commandFailed(
                command: (["adb"] + fullArgs).joined(separator: " "),
                exitCode: output.exitCode,
                stderr: errText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? outText : errText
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
        let fullArgs = Self.adbArguments(arguments, deviceSerial: deviceSerial)
        return AsyncThrowingStream { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: adbPath)
            process.arguments = fullArgs

            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe

            let lineBuffer = LineBuffer()
            let stderrBox = DataCollector()

            stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                guard !data.isEmpty else { return }
                for line in lineBuffer.append(data) {
                    continuation.yield(line)
                }
            }
            // stderr must be drained too, otherwise a chatty adb blocks on a full pipe.
            stderrPipe.fileHandleForReading.readabilityHandler = { handle in
                stderrBox.append(handle.availableData)
            }

            process.terminationHandler = { terminatedProcess in
                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                stderrPipe.fileHandleForReading.readabilityHandler = nil
                if let tail = lineBuffer.flushRemaining(), !tail.isEmpty {
                    continuation.yield(tail)
                }
                if terminatedProcess.terminationStatus == 0 || terminatedProcess.terminationReason == .uncaughtSignal {
                    continuation.finish()
                } else {
                    stderrBox.append(stderrPipe.fileHandleForReading.readDataToEndOfFile())
                    continuation.finish(
                        throwing: ADBError.commandFailed(
                            command: (["adb"] + fullArgs).joined(separator: " "),
                            exitCode: terminatedProcess.terminationStatus,
                            stderr: String(decoding: stderrBox.data, as: UTF8.self)
                        )
                    )
                }
            }

            let box = ProcessBox(process)
            continuation.onTermination = { _ in
                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                stderrPipe.fileHandleForReading.readabilityHandler = nil
                box.terminate()
            }

            do {
                try process.run()
            } catch {
                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                stderrPipe.fileHandleForReading.readabilityHandler = nil
                continuation.finish(throwing: ADBError.processLaunchFailed(reason: error.localizedDescription))
            }
        }
    }

    // MARK: - Helpers

    nonisolated private static func adbArguments(_ arguments: [String], deviceSerial: String?) -> [String] {
        var fullArgs: [String] = []
        if let deviceSerial, !deviceSerial.isEmpty {
            fullArgs.append(contentsOf: ["-s", deviceSerial])
        }
        fullArgs.append(contentsOf: arguments)
        return fullArgs
    }

    /// Quotes a value for the device's `sh`, so spaces, quotes, `$`, `;` and `&` stay literal.
    nonisolated static func shellQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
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

/// Lets a cancellation handler reach the child process without capturing the non-Sendable `Process`.
private nonisolated final class ProcessBox: @unchecked Sendable {
    private let process: Process

    init(_ process: Process) {
        self.process = process
    }

    func terminate() {
        if process.isRunning {
            process.terminate()
        }
    }
}

private nonisolated final class DataCollector: Sendable {
    private let buffer = Mutex(Data())

    func append(_ chunk: Data) {
        guard !chunk.isEmpty else { return }
        buffer.withLock { $0.append(chunk) }
    }

    var data: Data {
        buffer.withLock { $0 }
    }
}

private nonisolated final class LineBuffer: Sendable {
    private let partial = Mutex(Data())

    func append(_ chunk: Data) -> [String] {
        partial.withLock { partial in
            partial.append(chunk)
            var lines: [String] = []
            let newline = UInt8(ascii: "\n")
            while let index = partial.firstIndex(of: newline) {
                var line = String(decoding: partial[partial.startIndex..<index], as: UTF8.self)
                partial.removeSubrange(partial.startIndex...index)
                if line.hasSuffix("\r") {
                    line.removeLast()
                }
                lines.append(line)
            }
            return lines
        }
    }

    func flushRemaining() -> String? {
        partial.withLock { partial in
            guard !partial.isEmpty else { return nil }
            defer { partial.removeAll() }
            return String(decoding: partial, as: UTF8.self)
        }
    }
}

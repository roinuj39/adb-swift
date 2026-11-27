import Foundation

extension ADBClient {
    // MARK: - Logcat Operations

    func clearLogcat(adbPath: String, deviceSerial: String) async throws {
        _ = try await runADB(
            adbPath: adbPath,
            arguments: ["logcat", "-c"],
            deviceSerial: deviceSerial
        )
    }

    nonisolated func streamLogcat(adbPath: String, deviceSerial: String) -> AsyncThrowingStream<String, Error> {
        streamADBLines(
            adbPath: adbPath,
            arguments: ["logcat", "-v", "threadtime", "-T", "250"],
            deviceSerial: deviceSerial
        )
    }

    // MARK: - Process Monitor Operations

    func fetchProcesses(adbPath: String, deviceSerial: String) async throws -> [ADBProcessItem] {
        let raw = try await runADB(
            adbPath: adbPath,
            arguments: ["shell", "ps -A -o PID,USER,%CPU,%MEM,RSS,NAME 2>/dev/null || ps -A -o PID,USER,0,0,RSS,ARGS"],
            deviceSerial: deviceSerial
        )
        return ADBProcessItem.parsePSOutput(raw)
    }

    func killProcess(pid: Int, packageNameOrName: String, adbPath: String, deviceSerial: String) async throws {
        // Try `am force-stop` if it looks like a package name, plus `kill -9 <pid>`
        if packageNameOrName.contains(".") && !packageNameOrName.hasPrefix("/") {
            _ = try? await runADB(
                adbPath: adbPath,
                arguments: ["shell", "am", "force-stop", packageNameOrName],
                deviceSerial: deviceSerial
            )
        }
        _ = try? await runADB(
            adbPath: adbPath,
            arguments: ["shell", "kill", "-9", "\(pid)"],
            deviceSerial: deviceSerial
        )
    }

    // MARK: - Performance Monitor Operations

    func fetchPerformanceSnapshot(adbPath: String, deviceSerial: String) async throws -> RawPerformanceSnapshot {
        let raw = try await runADB(
            adbPath: adbPath,
            arguments: ["shell", RawPerformanceSnapshot.shellCommand],
            deviceSerial: deviceSerial
        )
        return RawPerformanceSnapshot.parse(raw)
    }

    // MARK: - Interactive Shell Operations

    func executeShellCommand(_ command: String, workingDirectory: String, adbPath: String, deviceSerial: String) async throws -> (output: String, newWorkingDirectory: String) {
        let wrapped = "cd \(Self.shellQuoted(workingDirectory)) 2>/dev/null; \(command); echo \"\"; echo \"__ADBSWIFT_PWD__:$(pwd)\""
        let raw = try await runADB(
            adbPath: adbPath,
            arguments: ["shell", wrapped],
            deviceSerial: deviceSerial
        )

        var lines = raw.components(separatedBy: .newlines)
        var detectedPWD = workingDirectory

        if let pwdIndex = lines.lastIndex(where: { $0.hasPrefix("__ADBSWIFT_PWD__:") }) {
            let pwdLine = lines[pwdIndex]
            detectedPWD = String(pwdLine.dropFirst("__ADBSWIFT_PWD__:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            lines.removeSubrange(pwdIndex..<lines.count)
        }

        let cleanedOutput = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return (cleanedOutput, detectedPWD.isEmpty ? workingDirectory : detectedPWD)
    }
}

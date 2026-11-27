import Foundation
import Observation

/// Transcript, working directory and command history of one device's shell, kept while the
/// user visits other panels.
@Observable
@MainActor
final class ShellSession {
    let serial: String
    private(set) var transcript: [ShellCommandRecord] = []
    private(set) var workingDirectory = "/"
    private(set) var isExecuting = false

    /// Distinct commands in the order they were run, for ↑/↓ recall.
    private(set) var commandHistory: [String] = []

    init(serial: String) {
        self.serial = serial
    }

    func clearTranscript() {
        transcript.removeAll()
    }

    /// Runs `command` in the persistent working directory and appends the result to the transcript.
    func run(_ command: String, adbPath: String, client: ADBClient) async {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isExecuting else { return }
        if trimmed == "clear" {
            clearTranscript()
            return
        }
        remember(trimmed)
        isExecuting = true
        defer { isExecuting = false }

        do {
            let result = try await client.executeShellCommand(
                trimmed,
                workingDirectory: workingDirectory,
                adbPath: adbPath,
                deviceSerial: serial
            )
            workingDirectory = result.newWorkingDirectory
            transcript.append(ShellCommandRecord(timestamp: .now, command: trimmed, output: result.output, isError: false))
        } catch {
            transcript.append(ShellCommandRecord(timestamp: .now, command: trimmed, output: error.localizedDescription, isError: true))
        }
    }

    private func remember(_ command: String) {
        commandHistory.removeAll { $0 == command }
        commandHistory.append(command)
        if commandHistory.count > 200 {
            commandHistory.removeFirst(commandHistory.count - 200)
        }
    }
}

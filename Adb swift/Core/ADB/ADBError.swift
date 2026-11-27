import Foundation

nonisolated enum ADBError: LocalizedError, Sendable {
    case binaryNotFound(searchedPaths: [String])
    case noDeviceSelected
    case commandFailed(command: String, exitCode: Int32, stderr: String)
    case processLaunchFailed(reason: String)

    var errorDescription: String? {
        switch self {
        case .binaryNotFound(let paths):
            return String(localized: "The 'adb' binary was not found. Searched paths: \(paths.joined(separator: ", "))")
        case .noDeviceSelected:
            return String(localized: "No Android device is selected.")
        case .commandFailed(let command, let exitCode, let stderr):
            let cleanErr = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if cleanErr.isEmpty {
                return String(localized: "The command '\(command)' failed with exit code \(exitCode).")
            }
            return String(localized: "\(cleanErr) (exit code \(exitCode))")
        case .processLaunchFailed(let reason):
            return String(localized: "Could not start the process: \(reason)")
        }
    }
}

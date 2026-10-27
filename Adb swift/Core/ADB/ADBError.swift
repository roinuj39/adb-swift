import Foundation

nonisolated enum ADBError: LocalizedError, Sendable {
    case binaryNotFound(searchedPaths: [String])
    case noDeviceSelected
    case commandFailed(command: String, exitCode: Int32, stderr: String)
    case processLaunchFailed(reason: String)

    var errorDescription: String? {
        switch self {
        case .binaryNotFound(let paths):
            return "No se encontró el binario 'adb'. Rutas buscadas: \(paths.joined(separator: ", "))"
        case .noDeviceSelected:
            return "No hay ningún dispositivo Android seleccionado."
        case .commandFailed(let command, let exitCode, let stderr):
            let cleanErr = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if cleanErr.isEmpty {
                return "El comando '\(command)' falló con código \(exitCode)."
            }
            return "\(cleanErr) (código \(exitCode))"
        case .processLaunchFailed(let reason):
            return "No se pudo iniciar el proceso: \(reason)"
        }
    }
}

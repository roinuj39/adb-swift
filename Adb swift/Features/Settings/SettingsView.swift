import SwiftUI

struct SettingsView: View {
    @Bindable var workspace: ADBWorkspaceState

    var body: some View {
        Form {
            Section("Herramientas del SDK de Android (Binarios Externos)") {
                VStack(alignment: .leading, spacing: 6) {
                    TextField("Ruta personalizada de adb (opcional)", text: $workspace.settings.customADBPath)
                        .textFieldStyle(.roundedBorder)

                    HStack(spacing: 6) {
                        if let resolvedADB = workspace.settings.resolvedADBPath {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                            Text("Activo: \(resolvedADB)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        } else {
                            Image(systemName: "xmark.octagon.fill")
                                .foregroundStyle(.red)
                            Text("No se encontró 'adb' en las rutas estándar del sistema.")
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    }

                    if let version = workspace.adbVersion {
                        Text(version)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)

                VStack(alignment: .leading, spacing: 6) {
                    TextField("Ruta personalizada de emulator (opcional)", text: $workspace.settings.customEmulatorPath)
                        .textFieldStyle(.roundedBorder)

                    if let resolvedEmulator = workspace.settings.resolvedEmulatorPath {
                        Label("Activo: \(resolvedEmulator)", systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Label("Binario 'emulator' no detectado (opcional para AVD Manager)", systemImage: "info.circle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)

                VStack(alignment: .leading, spacing: 6) {
                    TextField("Ruta personalizada de scrcpy (opcional)", text: $workspace.settings.customScrcpyPath)
                        .textFieldStyle(.roundedBorder)

                    if let resolvedScrcpy = workspace.settings.resolvedScrcpyPath {
                        Label("Activo: \(resolvedScrcpy)", systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Label("Binario 'scrcpy' no detectado (opcional para Screencast)", systemImage: "info.circle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }

            Section("Monitoreo y Servidor ADB") {
                Toggle("Detectar cambios de dispositivos automáticamente", isOn: $workspace.settings.autoRefreshDevices)

                HStack {
                    Button("Volver a verificar entorno") {
                        Task {
                            await workspace.refreshEnvironmentAndDevices()
                        }
                    }

                    Button("Reiniciar servidor ADB") {
                        Task {
                            await workspace.restartADBServer()
                        }
                    }
                    .disabled(!workspace.isADBConfigured || workspace.isRefreshing)
                }
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 540, minHeight: 380)
    }
}

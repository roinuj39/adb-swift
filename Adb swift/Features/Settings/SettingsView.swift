import SwiftUI

struct SettingsView: View {
    @Bindable var workspace: ADBWorkspaceState
    @State private var launchesAtLogin = QuickActions.launchesAtLogin

    var body: some View {
        Form {
            Section("Appearance") {
                Picker("Appearance", selection: $workspace.settings.appearance) {
                    Text("System").tag(AppSettings.Appearance.system)
                    Text("Light").tag(AppSettings.Appearance.light)
                    Text("Dark").tag(AppSettings.Appearance.dark)
                }
                .pickerStyle(.segmented)
            }

            Section("Automation") {
                Toggle("Open at Login", isOn: $launchesAtLogin)
                    .onChange(of: launchesAtLogin) { _, enabled in
                        QuickActions.setLaunchesAtLogin(enabled)
                        launchesAtLogin = QuickActions.launchesAtLogin
                    }
                Toggle("Notify When a Device Connects or Disconnects", isOn: $workspace.settings.notifyDeviceChanges)
                Toggle("Start Mirroring When a Device Connects", isOn: $workspace.settings.autoStartMirroring)
                Toggle("Sync Clipboard When a Device Connects", isOn: $workspace.settings.autoStartClipboard)
            }

            Section("Android SDK Tools (External Binaries)") {
                VStack(alignment: .leading, spacing: 6) {
                    TextField("Custom adb path (optional)", text: $workspace.settings.customADBPath)
                        .textFieldStyle(.roundedBorder)

                    HStack(spacing: 6) {
                        if let resolvedADB = workspace.settings.resolvedADBPath {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                            Text("Active: \(resolvedADB)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        } else {
                            Image(systemName: "xmark.octagon.fill")
                                .foregroundStyle(.red)
                            Text("'adb' was not found in the standard system paths.")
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
                    TextField("Custom emulator path (optional)", text: $workspace.settings.customEmulatorPath)
                        .textFieldStyle(.roundedBorder)

                    if let resolvedEmulator = workspace.settings.resolvedEmulatorPath {
                        Label("Active: \(resolvedEmulator)", systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Label("'emulator' binary not detected (optional for AVD Manager)", systemImage: "info.circle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)

                VStack(alignment: .leading, spacing: 6) {
                    TextField("Custom scrcpy path (optional)", text: $workspace.settings.customScrcpyPath)
                        .textFieldStyle(.roundedBorder)

                    if let resolvedScrcpy = workspace.settings.resolvedScrcpyPath {
                        Label("Active: \(resolvedScrcpy)", systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Label("'scrcpy' binary not detected (optional for Screencast)", systemImage: "info.circle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }

            Section("Monitoring & ADB Server") {
                Toggle("Detect device changes automatically", isOn: $workspace.settings.autoRefreshDevices)

                HStack {
                    Button("Recheck Environment") {
                        Task {
                            await workspace.refreshEnvironmentAndDevices()
                        }
                    }

                    Button("Restart ADB Server") {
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

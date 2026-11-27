import AppKit
import SwiftUI

struct SettingsView: View {
    @Bindable var workspace: ADBWorkspaceState

    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") {
                GeneralSettingsTab(workspace: workspace)
            }
            Tab("Tools", systemImage: "wrench.and.screwdriver") {
                ToolsSettingsTab(workspace: workspace)
            }
            Tab("Automation", systemImage: "sparkles") {
                AutomationSettingsTab(workspace: workspace)
            }
        }
        .frame(width: 580)
        .onDisappear {
            // Paths or monitoring may have changed; pick them up right away.
            Task { await workspace.refreshEnvironmentAndDevices() }
        }
    }
}

// MARK: - General

private struct GeneralSettingsTab: View {
    @Bindable var workspace: ADBWorkspaceState

    var body: some View {
        Form {
            Section("Appearance") {
                Picker("Appearance", selection: $workspace.settings.appearance) {
                    ForEach(AppSettings.Appearance.allCases) { appearance in
                        Text(appearance.title).tag(appearance)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section("Monitoring & ADB Server") {
                Toggle("Detect device changes automatically", isOn: $workspace.settings.autoRefreshDevices)

                LabeledContent("ADB") {
                    HStack(spacing: 8) {
                        Button("Recheck Environment") {
                            Task { await workspace.refreshEnvironmentAndDevices() }
                        }
                        Button("Restart ADB Server") {
                            Task { await workspace.restartADBServer() }
                        }
                        .disabled(!workspace.isADBConfigured || workspace.isRefreshing)
                    }
                }

                if let version = workspace.adbVersion {
                    LabeledContent("Version", value: version)
                        .font(.callout.monospaced())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Tools

private struct ToolsSettingsTab: View {
    @Bindable var workspace: ADBWorkspaceState

    var body: some View {
        Form {
            Section {
                ToolPathRow(
                    title: "adb",
                    customPath: $workspace.settings.customADBPath,
                    resolvedPath: workspace.settings.resolvedADBPath,
                    missingText: String(localized: "'adb' was not found. Install Android Platform-Tools or choose the binary."),
                    isRequired: true
                )
            } header: {
                Text("Android Debug Bridge")
            } footer: {
                Text("Required. Looked up in $ANDROID_HOME, $ANDROID_SDK_ROOT, ~/Library/Android/sdk, /opt/homebrew/bin and /usr/local/bin.")
            }

            Section {
                ToolPathRow(
                    title: "scrcpy",
                    customPath: $workspace.settings.customScrcpyPath,
                    resolvedPath: workspace.settings.resolvedScrcpyPath,
                    missingText: String(localized: "'scrcpy' not detected. Install it with 'brew install scrcpy'."),
                    isRequired: false
                )
            } header: {
                Text("scrcpy")
            } footer: {
                Text("Needed for mirroring, clipboard sync and screen recording.")
            }

            Section {
                ToolPathRow(
                    title: "emulator",
                    customPath: $workspace.settings.customEmulatorPath,
                    resolvedPath: workspace.settings.resolvedEmulatorPath,
                    missingText: String(localized: "'emulator' binary not detected (optional for AVD Manager)"),
                    isRequired: false
                )
            } header: {
                Text("Android Emulator")
            } footer: {
                Text("Optional. Only used to start AVDs from the device manager.")
            }
        }
        .formStyle(.grouped)
    }
}

/// Text field + Choose… button for one external binary, with the resolved path underneath.
private struct ToolPathRow: View {
    let title: String
    @Binding var customPath: String
    let resolvedPath: String?
    let missingText: String
    let isRequired: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TextField("Custom \(title) path (optional)", text: $customPath)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()

                Button("Choose…") { chooseBinary() }

                if !customPath.isEmpty {
                    Button {
                        customPath = ""
                    } label: {
                        Label("Use Default", systemImage: "arrow.uturn.backward")
                            .labelStyle(.iconOnly)
                    }
                    .help("Clear the custom path and use the automatically detected binary")
                }
            }

            if let resolvedPath {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text(resolvedPath)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    Spacer()
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: resolvedPath)])
                    } label: {
                        Label("Reveal in Finder", systemImage: "magnifyingglass")
                            .labelStyle(.iconOnly)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Reveal in Finder")
                }
            } else {
                Label(missingText, systemImage: isRequired ? "xmark.octagon.fill" : "info.circle")
                    .font(.caption)
                    .foregroundStyle(isRequired ? .red : .secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private func chooseBinary() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.treatsFilePackagesAsDirectories = true
        panel.message = String(localized: "Choose the '\(title)' executable")
        panel.directoryURL = URL(fileURLWithPath: resolvedPath ?? "/opt/homebrew/bin").deletingLastPathComponent()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        customPath = url.path
    }
}

// MARK: - Automation

private struct AutomationSettingsTab: View {
    @Bindable var workspace: ADBWorkspaceState
    @State private var launchesAtLogin = QuickActions.launchesAtLogin

    var body: some View {
        Form {
            Section("Mac") {
                Toggle("Open at Login", isOn: $launchesAtLogin)
                    .onChange(of: launchesAtLogin) { _, enabled in
                        QuickActions.setLaunchesAtLogin(enabled)
                        launchesAtLogin = QuickActions.launchesAtLogin
                    }
                Toggle("Notify When a Device Connects or Disconnects", isOn: $workspace.settings.notifyDeviceChanges)
            }

            Section {
                Toggle("Start Mirroring When a Device Connects", isOn: $workspace.settings.autoStartMirroring)
                Toggle("Sync Clipboard When a Device Connects", isOn: $workspace.settings.autoStartClipboard)
            } header: {
                Text("When a Device Connects")
            } footer: {
                Text("Both need scrcpy. Devices already plugged in when the app starts are included.")
            }
        }
        .formStyle(.grouped)
    }
}

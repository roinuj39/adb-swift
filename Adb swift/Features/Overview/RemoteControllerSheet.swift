import SwiftUI

struct RemoteControllerSheet: View {
    @Bindable var workspace: ADBWorkspaceState
    let device: ADBDevice

    @Environment(\.dismiss) private var dismiss

    @State private var inputText: String = ""
    @State private var statusMessage: String?
    @State private var isError = false
    @State private var pendingReboot: RebootMode?

    private enum RebootMode: String, Identifiable {
        case system, recovery, bootloader

        var id: String { rawValue }

        var title: String {
            switch self {
            case .system: String(localized: "Reboot System")
            case .recovery: String(localized: "Recovery Mode")
            case .bootloader: String(localized: "Bootloader Mode")
            }
        }

        /// Argument for `adb reboot`; nil is a normal reboot.
        var adbArgument: String? {
            self == .system ? nil : rawValue
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    navigationAndPowerSection
                    dpadSection
                    volumeAndBrightnessSection
                    statusBarAndInputSection
                    rebootSection

                    if let statusMessage {
                        Label(
                            statusMessage,
                            systemImage: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
                        )
                        .font(.caption)
                        .foregroundStyle(isError ? .red : .secondary)
                    }
                }
                .padding(20)
            }
            .navigationTitle("Remote Control — \(device.displayName)")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Close") {
                        dismiss()
                    }
                }
            }
            .confirmationDialog("Reboot \(device.displayName)?", item: $pendingReboot, titleVisibility: .visible) { mode in
                Button(mode.title, role: .destructive) {
                    Task { await reboot(mode) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { mode in
                switch mode {
                case .system:
                    Text("The device will restart. Mirroring and clipboard sync stop until it comes back.")
                case .recovery, .bootloader:
                    Text("The device will leave Android and will not appear in the app until it boots normally again.")
                }
            }
        }
        .frame(minWidth: 460, minHeight: 540)
    }

    private var navigationAndPowerSection: some View {
        GroupBox("Navigation & Power") {
            VStack(spacing: 10) {
                HStack(spacing: 12) {
                    remoteButton("Back", symbol: "chevron.backward", key: .back)
                    remoteButton("Home", symbol: "circle.circle", key: .home)
                    remoteButton("Recents", symbol: "square.on.square", key: .appSwitch)
                    remoteButton("Menu", symbol: "line.3.horizontal", key: .menu)
                }

                HStack(spacing: 12) {
                    remoteButton("Power", symbol: "power", key: .power, tint: .red)
                    remoteButton("Wake Up", symbol: "sun.max.fill", key: .wakeup)
                    remoteButton("Sleep", symbol: "moon.fill", key: .sleep)
                }
            }
            .padding(6)
        }
    }

    private var dpadSection: some View {
        GroupBox("Directional D-Pad") {
            VStack(spacing: 8) {
                remoteButton("Up", symbol: "chevron.up", key: .dpadUp)
                    .frame(width: 110)

                HStack(spacing: 12) {
                    remoteButton("Left", symbol: "chevron.left", key: .dpadLeft)
                        .frame(width: 110)
                    remoteButton("OK", symbol: "circle.inset.filled", key: .dpadCenter, tint: .accentColor)
                        .frame(width: 90)
                    remoteButton("Right", symbol: "chevron.right", key: .dpadRight)
                        .frame(width: 110)
                }

                remoteButton("Down", symbol: "chevron.down", key: .dpadDown)
                    .frame(width: 110)
            }
            .frame(maxWidth: .infinity)
            .padding(6)
        }
    }

    private var volumeAndBrightnessSection: some View {
        GroupBox("Audio, Media & Brightness") {
            VStack(spacing: 10) {
                HStack(spacing: 12) {
                    remoteButton("Vol -", symbol: "speaker.wave.1.fill", key: .volumeDown)
                    remoteButton("Mute", symbol: "speaker.slash.fill", key: .volumeMute)
                    remoteButton("Vol +", symbol: "speaker.wave.3.fill", key: .volumeUp)
                }

                HStack(spacing: 12) {
                    remoteButton("Previous", symbol: "backward.fill", key: .mediaPrevious)
                    remoteButton("Play/Pause", symbol: "playpause.fill", key: .mediaPlayPause)
                    remoteButton("Next", symbol: "forward.fill", key: .mediaNext)
                }

                HStack(spacing: 12) {
                    remoteButton("Brightness -", symbol: "sun.min", key: .brightnessDown)
                    remoteButton("Brightness +", symbol: "sun.max", key: .brightnessUp)
                }
            }
            .padding(6)
        }
    }

    private var statusBarAndInputSection: some View {
        GroupBox("Status Bar & Text Input") {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    Button {
                        Task { await runStatusBar("expand-notifications", label: String(localized: "Notifications expanded")) }
                    } label: {
                        Label("Notifications", systemImage: "bell.badge")
                            .frame(maxWidth: .infinity)
                    }

                    Button {
                        Task { await runStatusBar("expand-settings", label: String(localized: "Quick Settings expanded")) }
                    } label: {
                        Label("Quick Settings", systemImage: "switch.2")
                            .frame(maxWidth: .infinity)
                    }

                    Button {
                        Task { await runStatusBar("collapse", label: String(localized: "Status bar collapsed")) }
                    } label: {
                        Label("Collapse", systemImage: "chevron.up.2")
                            .frame(maxWidth: .infinity)
                    }
                }

                Divider()

                HStack(spacing: 8) {
                    TextField("Type text on the device…", text: $inputText)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit {
                            Task { await sendText() }
                        }

                    Button("Send") {
                        Task { await sendText() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(inputText.isEmpty)
                }
            }
            .padding(6)
        }
    }

    private var rebootSection: some View {
        GroupBox("Reboot Options (adb reboot)") {
            HStack(spacing: 10) {
                ForEach([RebootMode.system, .recovery, .bootloader]) { mode in
                    Button(mode.title) {
                        pendingReboot = mode
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(6)
        }
    }

    // MARK: - Helpers

    private func remoteButton(
        _ title: LocalizedStringResource,
        symbol: String,
        key: AndroidKeyEvent,
        tint: Color? = nil
    ) -> some View {
        Button {
            Task { await sendKey(key, label: String(localized: title)) }
        } label: {
            VStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.headline)
                Text(title)
                    .font(.caption2)
            }
            .frame(maxWidth: .infinity, minHeight: 42)
        }
        .buttonStyle(.bordered)
        .tint(tint)
    }

    private func sendKey(_ key: AndroidKeyEvent, label: String) async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        do {
            try await workspace.client.sendKeyEvent(key, adbPath: adbPath, deviceSerial: device.id)
            statusMessage = String(localized: "Sent: \(label) (keycode \(key.rawValue))")
            isError = false
        } catch {
            statusMessage = error.localizedDescription
            isError = true
        }
    }

    private func runStatusBar(_ action: String, label: String) async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        do {
            try await workspace.client.setStatusBarExpanded(action, adbPath: adbPath, deviceSerial: device.id)
            statusMessage = label
            isError = false
        } catch {
            statusMessage = error.localizedDescription
            isError = true
        }
    }

    private func sendText() async {
        guard let adbPath = workspace.settings.resolvedADBPath, !inputText.isEmpty else { return }
        let textToSend = inputText
        do {
            try await workspace.client.sendInputText(textToSend, adbPath: adbPath, deviceSerial: device.id)
            statusMessage = String(localized: "Text sent to the device.")
            isError = false
            inputText = ""
        } catch {
            statusMessage = error.localizedDescription
            isError = true
        }
    }

    private func reboot(_ mode: RebootMode) async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        do {
            try await workspace.client.rebootDevice(mode: mode.adbArgument, adbPath: adbPath, deviceSerial: device.id)
            statusMessage = String(localized: "Reboot command sent.")
            isError = false
        } catch {
            statusMessage = error.localizedDescription
            isError = true
        }
    }
}

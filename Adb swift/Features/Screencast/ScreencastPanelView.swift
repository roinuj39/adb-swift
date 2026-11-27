import AppKit
import SwiftUI

struct ScreencastPanelView: View {
    @Bindable var workspace: ADBWorkspaceState
    let device: ADBDevice

    @Bindable private var mirroring = ScrcpyCompanionOverlayManager.shared
    @State private var isLiveMirrorActive: Bool = false
    @State private var liveFrameImage: NSImage?
    @State private var quickTextInput: String = ""
    @State private var isShowingScrcpyConfig: Bool = false

    var body: some View {
        HSplitView {
            interactiveMirrorCanvas
                .frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)

            remoteAndScrcpySidebar
                .frame(minWidth: 330, idealWidth: 360, maxWidth: 410)
        }
        .task(id: "\(device.id):\(isLiveMirrorActive)") {
            if !isLiveMirrorActive {
                await captureSingleFrame()
                return
            }
            while !Task.isCancelled && isLiveMirrorActive {
                await captureSingleFrame()
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    // MARK: - Interactive Live Mirror Canvas

    private var interactiveMirrorCanvas: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Toggle(isOn: $isLiveMirrorActive) {
                    Label(
                        isLiveMirrorActive ? "Live Mirror On" : "Turn On Built-in Mirror",
                        systemImage: isLiveMirrorActive ? "dot.radiowaves.left.and.right" : "play.tv"
                    )
                }
                .toggleStyle(.button)
                .tint(isLiveMirrorActive ? .green : .accentColor)

                Button {
                    Task { await captureSingleFrame() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .help("Refresh Frame")

                Spacer()

                Text("Click the screen to send taps in real time")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.bar)

            Divider()

            GeometryReader { geo in
                if let image = liveFrameImage, image.size.width > 0, image.size.height > 0 {
                    let imgSize = image.size
                    let scale = min(
                        (geo.size.width - 32) / imgSize.width,
                        (geo.size.height - 32) / imgSize.height
                    )
                    let displayWidth = max(1, imgSize.width * scale)
                    let displayHeight = max(1, imgSize.height * scale)

                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: displayWidth, height: displayHeight)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .shadow(color: .black.opacity(0.3), radius: 12, y: 4)
                        .gesture(
                            SpatialTapGesture()
                                .onEnded { event in
                                    let x = Int((event.location.x / scale).rounded())
                                    let y = Int((event.location.y / scale).rounded())
                                    Task { await sendTapAndRefresh(x: x, y: y) }
                                }
                        )
                        .frame(width: geo.size.width, height: geo.size.height)
                } else {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("Getting screen image…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(Color(nsColor: .underPageBackgroundColor))

            Divider()

            // Quick Bottom Dock (Android Navigation Bar)
            HStack(spacing: 14) {
                Button {
                    triggerKey(.back)
                } label: {
                    Label("Back", systemImage: "chevron.backward")
                        .frame(minWidth: 70)
                }
                .buttonStyle(.borderedProminent)
                .tint(.secondary)

                Button {
                    triggerKey(.home)
                } label: {
                    Label("Home", systemImage: "circle.circle.fill")
                        .frame(minWidth: 75)
                }
                .buttonStyle(.borderedProminent)

                Button {
                    triggerKey(.appSwitch)
                } label: {
                    Label("Recents", systemImage: "square.on.square")
                        .frame(minWidth: 85)
                }
                .buttonStyle(.borderedProminent)
                .tint(.secondary)

                Divider().frame(height: 18)

                Button {
                    triggerKey(.volumeDown)
                } label: {
                    Image(systemName: "speaker.wave.1.fill")
                }
                .help("Volume Down")

                Button {
                    triggerKey(.volumeUp)
                } label: {
                    Image(systemName: "speaker.wave.3.fill")
                }
                .help("Volume Up")

                Button {
                    triggerKey(.power)
                } label: {
                    Image(systemName: "power")
                }
                .tint(.red)
                .help("Power / Lock Button")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.bar)
        }
    }

    // MARK: - Right Sidebar: Remote Controls + Scrcpy Launcher

    private var remoteAndScrcpySidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                scrcpyHeaderCard

                Divider()

                navigationAndStatusBarSection

                Divider()

                dpadAndSwipesSection

                Divider()

                volumePowerAndMediaSection

                Divider()

                quickTextInputSection

                Divider()

                DisclosureGroup("Advanced scrcpy Settings", isExpanded: $isShowingScrcpyConfig) {
                    scrcpyParametersForm
                        .padding(.top, 10)
                }
                .font(.subheadline.weight(.semibold))
            }
            .padding(16)
        }
        .background(.background)
    }

    // MARK: - 1. Scrcpy Header Card

    private var scrcpyHeaderCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("External scrcpy Window", systemImage: "tv.and.mediabox")
                    .font(.headline)
                Spacer()
                Text("\(mirroring.options.maxFPS) FPS")
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.accentColor.opacity(0.15), in: Capsule())
            }

            if workspace.settings.resolvedScrcpyPath != nil {
                Button {
                    mirroring.toggleMirroring(workspace: workspace)
                } label: {
                    Label(
                        mirroring.isMirroring ? "Stop Mirroring" : "Start Mirroring (⇧⌘M)",
                        systemImage: mirroring.isMirroring ? "stop.circle.fill" : "play.rectangle.on.rectangle.fill"
                    )
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            } else {
                Text("Install scrcpy ('brew install scrcpy') to open the low-latency external window.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - 2. Navigation & System Bars

    private var navigationAndStatusBarSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Navigation and System", systemImage: "hand.tap.fill")
                .font(.subheadline.weight(.semibold))

            HStack(spacing: 8) {
                remoteActionTile(String(localized: "Back"), symbol: "chevron.backward", prominent: true) {
                    triggerKey(.back)
                }
                remoteActionTile(String(localized: "Home"), symbol: "house.fill", prominent: true) {
                    triggerKey(.home)
                }
                remoteActionTile(String(localized: "Recents"), symbol: "square.stack.3d.Forward.dottedline", prominent: true) {
                    triggerKey(.appSwitch)
                }
            }

            HStack(spacing: 8) {
                remoteActionTile(String(localized: "Notifications"), symbol: "bell.badge.fill") {
                    Task {
                        guard let adbPath = workspace.settings.resolvedADBPath else { return }
                        try? await workspace.client.expandNotificationsPanel(adbPath: adbPath, deviceSerial: device.id)
                        await delayedRefreshFrame()
                    }
                }
                remoteActionTile(String(localized: "Quick Settings"), symbol: "switch.2") {
                    Task {
                        guard let adbPath = workspace.settings.resolvedADBPath else { return }
                        try? await workspace.client.expandQuickSettingsPanel(adbPath: adbPath, deviceSerial: device.id)
                        await delayedRefreshFrame()
                    }
                }
                remoteActionTile(String(localized: "Close Bar"), symbol: "chevron.up.2") {
                    Task {
                        guard let adbPath = workspace.settings.resolvedADBPath else { return }
                        try? await workspace.client.collapseStatusBar(adbPath: adbPath, deviceSerial: device.id)
                        await delayedRefreshFrame()
                    }
                }
            }
        }
    }

    // MARK: - 3. D-Pad & Quick Swipes

    private var dpadAndSwipesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("D-Pad and Swipe Gestures", systemImage: "dpad.fill")
                .font(.subheadline.weight(.semibold))

            HStack(spacing: 16) {
                // D-Pad Cross
                VStack(spacing: 6) {
                    dpadButton(symbol: "chevron.up", key: .dpadUp)
                    HStack(spacing: 6) {
                        dpadButton(symbol: "chevron.left", key: .dpadLeft)
                        dpadButton(symbol: "circle.fill", key: .dpadCenter, prominent: true)
                        dpadButton(symbol: "chevron.right", key: .dpadRight)
                    }
                    dpadButton(symbol: "chevron.down", key: .dpadDown)
                }

                // Quick Swipes on Screen
                VStack(spacing: 6) {
                    remoteActionTile(String(localized: "Swipe Up (Scroll)"), symbol: "arrow.up.circle") {
                        performQuickSwipe(dx: 0, dy: -650)
                    }
                    remoteActionTile(String(localized: "Swipe Down"), symbol: "arrow.down.circle") {
                        performQuickSwipe(dx: 0, dy: 650)
                    }
                    HStack(spacing: 6) {
                        remoteActionTile(String(localized: "Swipe Left"), symbol: "arrow.left.circle") {
                            performQuickSwipe(dx: -500, dy: 0)
                        }
                        remoteActionTile(String(localized: "Swipe Right"), symbol: "arrow.right.circle") {
                            performQuickSwipe(dx: 500, dy: 0)
                        }
                    }
                }
            }
        }
    }

    // MARK: - 4. Volume, Power, Brightness & Media

    private var volumePowerAndMediaSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Power, Volume and Media", systemImage: "speaker.wave.2.bubble.fill")
                .font(.subheadline.weight(.semibold))

            LazyVGrid(
                columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())],
                spacing: 8
            ) {
                remoteKeyGridButton(.power)
                remoteKeyGridButton(.wakeup)
                remoteKeyGridButton(.sleep)

                remoteKeyGridButton(.volumeDown)
                remoteKeyGridButton(.volumeUp)
                remoteKeyGridButton(.volumeMute)

                remoteKeyGridButton(.mediaPrevious)
                remoteKeyGridButton(.mediaPlayPause)
                remoteKeyGridButton(.mediaNext)

                remoteKeyGridButton(.brightnessDown)
                remoteKeyGridButton(.brightnessUp)
                remoteKeyGridButton(.sysRq)
            }
        }
    }

    // MARK: - 5. Quick Text & Keyboard Keys

    private var quickTextInputSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Text Input and Keys", systemImage: "keyboard.fill")
                .font(.subheadline.weight(.semibold))

            HStack(spacing: 6) {
                TextField("Type on the phone…", text: $quickTextInput)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        sendTextToDevice()
                    }

                Button("Send") {
                    sendTextToDevice()
                }
                .buttonStyle(.borderedProminent)
                .disabled(quickTextInput.isEmpty)
            }

            HStack(spacing: 6) {
                remoteKeyGridButton(.enter)
                remoteKeyGridButton(.del)
                remoteKeyGridButton(.tab)
                remoteKeyGridButton(.escape)
            }
        }
    }

    // MARK: - 6. Scrcpy Parameters Form

    private var scrcpyParametersForm: some View {
        MirroringOptionsForm(options: $mirroring.options)
            .font(.caption)
    }

    // MARK: - UI Component Builders

    private func remoteActionTile(
        _ title: String,
        symbol: String,
        prominent: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .semibold))
                Text(title)
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 42)
        }
        .buttonStyle(.bordered)
        .tint(prominent ? .accentColor : .primary)
    }

    private func remoteKeyGridButton(_ key: AndroidKeyEvent) -> some View {
        remoteActionTile(key.label, symbol: key.symbol) {
            triggerKey(key)
        }
    }

    private func dpadButton(symbol: String, key: AndroidKeyEvent, prominent: Bool = false) -> some View {
        Button {
            triggerKey(key)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .bold))
                .frame(width: 34, height: 34)
        }
        .buttonStyle(.bordered)
        .tint(prominent ? .accentColor : .secondary)
    }

    // MARK: - Actions & ADB Calls

    private func triggerKey(_ key: AndroidKeyEvent) {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        Task {
            try? await workspace.client.sendKeyEvent(key, adbPath: adbPath, deviceSerial: device.id)
            await delayedRefreshFrame()
        }
    }

    private func performQuickSwipe(dx: Int, dy: Int) {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        let width = Int(liveFrameImage?.size.width ?? 1080)
        let height = Int(liveFrameImage?.size.height ?? 2400)
        let centerX = width / 2
        let centerY = height / 2
        let targetX = max(50, min(width - 50, centerX + dx))
        let targetY = max(100, min(height - 100, centerY + dy))

        Task {
            try? await workspace.client.sendSwipe(
                x1: centerX,
                y1: centerY,
                x2: targetX,
                y2: targetY,
                durationMs: 260,
                adbPath: adbPath,
                deviceSerial: device.id
            )
            await delayedRefreshFrame()
        }
    }

    private func sendTextToDevice() {
        let text = quickTextInput
        guard !text.isEmpty, let adbPath = workspace.settings.resolvedADBPath else { return }
        quickTextInput = ""
        Task {
            try? await workspace.client.sendInputText(text, adbPath: adbPath, deviceSerial: device.id)
            await delayedRefreshFrame()
        }
    }

    private func delayedRefreshFrame() async {
        guard !isLiveMirrorActive else { return }
        try? await Task.sleep(for: .milliseconds(350))
        await captureSingleFrame()
    }

    private func captureSingleFrame() async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        if let data = try? await workspace.client.captureScreenshotPNG(adbPath: adbPath, deviceSerial: device.id),
           let image = NSImage(data: data) {
            self.liveFrameImage = image
        }
    }

    private func sendTapAndRefresh(x: Int, y: Int) async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        try? await workspace.client.sendTap(x: x, y: y, adbPath: adbPath, deviceSerial: device.id)
        await delayedRefreshFrame()
    }
}

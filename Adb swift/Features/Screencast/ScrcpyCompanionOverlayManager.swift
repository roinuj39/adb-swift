import AppKit
import CoreGraphics
import SwiftUI

/// One-click phone mirroring (scrcpy) plus a floating control bar docked to the
/// scrcpy window that moves with it. The bar can be collapsed and holds the
/// mirroring settings, so everything is reachable from the mirroring window itself.
@Observable
@MainActor
final class ScrcpyCompanionOverlayManager {
    static let shared = ScrcpyCompanionOverlayManager()

    private static let usbOptionsKey = "adbswift.mirroring.options.usb"
    private static let wifiOptionsKey = "adbswift.mirroring.options.wifi"
    private static let collapsedKey = "adbswift.mirroring.controlsCollapsed"

    private var usbOptions: ScrcpyLaunchOptions {
        didSet { Self.save(usbOptions, forKey: Self.usbOptionsKey) }
    }

    private var wifiOptions: ScrcpyLaunchOptions {
        didSet { Self.save(wifiOptions, forKey: Self.wifiOptionsKey) }
    }

    /// True when the active device is connected over Wi-Fi; picks which settings profile is used.
    var isWirelessTarget: Bool {
        workspace.flatMap(Self.activeDevice(in:))?.isWireless ?? false
    }

    /// Settings profile for the active device's connection (Wi-Fi or USB).
    var options: ScrcpyLaunchOptions {
        get { isWirelessTarget ? wifiOptions : usbOptions }
        set { if isWirelessTarget { wifiOptions = newValue } else { usbOptions = newValue } }
    }

    var isCollapsed: Bool {
        didSet { UserDefaults.standard.set(isCollapsed, forKey: Self.collapsedKey) }
    }

    var lastError: String?

    /// Launcher apps on the active device, for the menu bar.
    var phoneApps: [PhoneApp] = []

    /// Running scrcpy sessions we launched, by device serial; several phones can mirror at once.
    private(set) var mirrorSessions: [String: pid_t] = [:]
    var isMirroring: Bool { !mirrorSessions.isEmpty }
    func isMirroring(_ serial: String) -> Bool { mirrorSessions[serial] != nil }

    /// PID owning the frontmost scrcpy window, which the control bar is docked to.
    private(set) var mirrorPID: pid_t?
    /// Device the docked control bar acts on.
    var dockedSerial: String? {
        mirrorPID.flatMap { pid in mirrorSessions.first { $0.value == pid }?.key }
    }

    @ObservationIgnored private var panel: NSPanel?
    @ObservationIgnored private var trackingTimer: Timer?
    @ObservationIgnored private weak var workspace: ADBWorkspaceState?

    private let panelWidth: CGFloat = 68

    private init() {
        let defaults = UserDefaults.standard
        usbOptions = Self.load(forKey: Self.usbOptionsKey) ?? .recommended(wireless: false)
        wifiOptions = Self.load(forKey: Self.wifiOptionsKey) ?? .recommended(wireless: true)
        isCollapsed = defaults.bool(forKey: Self.collapsedKey)
        // The headless clipboard scrcpy has no window to close, so it must not outlive the app.
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                ScrcpyCompanionOverlayManager.shared.stopClipboardSync()
                ScrcpyCompanionOverlayManager.shared.stopRecording()
            }
        }
    }

    private static func load(forKey key: String) -> ScrcpyLaunchOptions? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(ScrcpyLaunchOptions.self, from: $0) }
    }

    private static func save(_ options: ScrcpyLaunchOptions, forKey key: String) {
        UserDefaults.standard.set(try? JSONEncoder().encode(options), forKey: key)
    }

    // MARK: - Mirroring session

    /// Menu shortcut: stops every session if any is running, otherwise mirrors the active device.
    func toggleMirroring(workspace: ADBWorkspaceState) {
        isMirroring ? stopMirroring() : startMirroring(workspace: workspace)
    }

    func toggleMirroring(device: ADBDevice, workspace: ADBWorkspaceState) {
        isMirroring(device.id) ? stopMirroring(serial: device.id) : startMirroring(device: device, workspace: workspace)
    }

    func startMirroring(workspace: ADBWorkspaceState) {
        guard let device = Self.activeDevice(in: workspace) else {
            lastError = String(localized: "Connect and authorize an Android device to start mirroring.")
            return
        }
        startMirroring(device: device, workspace: workspace)
    }

    func startMirroring(device: ADBDevice, workspace: ADBWorkspaceState) {
        startMonitoring(workspace: workspace)
        guard !isMirroring(device.id) else { return }
        guard let adbPath = workspace.settings.resolvedADBPath else {
            lastError = String(localized: "adb not found. Set its path in Settings.")
            return
        }
        guard let scrcpyPath = workspace.settings.resolvedScrcpyPath else {
            // ponytail: fallback is the built-in screenshot mirror; scrcpy is the real thing.
            workspace.selectedPanel = .screencast
            lastError = String(localized: "For smooth mirroring, install scrcpy with 'brew install scrcpy'. The built-in mirror was opened in the meantime.")
            return
        }
        let options = device.isWireless ? wifiOptions : usbOptions
        Task {
            do {
                mirrorSessions[device.id] = try await workspace.client.launchScrcpy(
                    scrcpyPath: scrcpyPath,
                    adbPath: adbPath,
                    deviceSerial: device.id,
                    options: options
                )
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    func stopMirroring() {
        // Also covers a scrcpy window the user launched outside the app.
        if let mirrorPID, dockedSerial == nil { kill(mirrorPID, SIGTERM) }
        mirrorSessions.values.forEach { kill($0, SIGTERM) }
        mirrorSessions.removeAll()
    }

    func stopMirroring(serial: String) {
        if let pid = mirrorSessions.removeValue(forKey: serial) { kill(pid, SIGTERM) }
    }

    /// Relaunches every running session so changed options take effect.
    func restartMirroring() {
        guard let workspace else { return }
        let serials = Array(mirrorSessions.keys)
        stopMirroring()
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            for device in workspace.devices where serials.contains(device.id) {
                startMirroring(device: device, workspace: workspace)
            }
        }
    }

    /// Drops sessions whose scrcpy exited (window closed, phone unplugged).
    private func pruneEndedSessions() {
        // waitpid also reaps it; ECHILD means Foundation already did, so it is gone either way.
        let alive = mirrorSessions.filter { waitpid($0.value, nil, WNOHANG) == 0 }
        if alive.count != mirrorSessions.count { mirrorSessions = alive }
    }

    // MARK: - Background clipboard sync

    /// Windowless two-way clipboard sync with the active device; nil when off.
    private(set) var clipboardBridge: ClipboardBridge?
    var isClipboardSyncing: Bool { clipboardBridge != nil }

    func toggleClipboardSync(workspace: ADBWorkspaceState) {
        isClipboardSyncing ? stopClipboardSync() : startClipboardSync(workspace: workspace)
    }

    func startClipboardSync(workspace: ADBWorkspaceState) {
        guard let device = Self.activeDevice(in: workspace) else {
            lastError = String(localized: "Connect and authorize an Android device to sync the clipboard.")
            return
        }
        guard let adbPath = workspace.settings.resolvedADBPath,
              let scrcpyPath = workspace.settings.resolvedScrcpyPath else {
            lastError = String(localized: "Clipboard sync requires adb and scrcpy ('brew install scrcpy').")
            return
        }

        var bridge: ClipboardBridge?
        bridge = ClipboardBridge(adbPath: adbPath, serial: device.id) { [weak self] reason in
            guard let self, self.clipboardBridge === bridge else { return }
            self.clipboardBridge = nil
            if let reason { self.lastError = String(localized: "Clipboard sync stopped: \(reason)") }
        }
        clipboardBridge = bridge
        let client = workspace.client
        Task { await bridge?.start(scrcpyPath: scrcpyPath, client: client) }
    }

    func stopClipboardSync() {
        clipboardBridge?.stop()
        clipboardBridge = nil
    }

    // MARK: - Screen recording

    /// Windowless scrcpy writing an MP4 to the Desktop; nil when not recording.
    @ObservationIgnored private var recorder: Process?
    private(set) var isRecording = false

    func toggleRecording(workspace: ADBWorkspaceState) {
        isRecording ? stopRecording() : startRecording(workspace: workspace)
    }

    func startRecording(workspace: ADBWorkspaceState) {
        guard let device = Self.activeDevice(in: workspace) else {
            lastError = String(localized: "Connect and authorize an Android device first.")
            return
        }
        guard let adbPath = workspace.settings.resolvedADBPath,
              let scrcpyPath = workspace.settings.resolvedScrcpyPath else {
            lastError = String(localized: "Screen recording needs adb and scrcpy ('brew install scrcpy').")
            return
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let stamp = formatter.string(from: .now)
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
        let file = desktop.appendingPathComponent("Android \(stamp).mp4")

        let process = Process()
        process.executableURL = URL(fileURLWithPath: scrcpyPath)
        var env = ProcessInfo.processInfo.environment
        env["ADB"] = adbPath
        process.environment = env
        // ponytail: video only; scrcpy 5.0.1 never starts recording (and segfaults on stop) when Android 17 audio capture hangs. Add audio back behind a setting if a device needs it.
        process.arguments = ["-s", device.id, "--no-window", "--no-control", "--no-audio", "--record=\(file.path)"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { _ in
            Task { @MainActor in
                let manager = ScrcpyCompanionOverlayManager.shared
                manager.recorder = nil
                manager.isRecording = false
                if FileManager.default.fileExists(atPath: file.path) {
                    NSWorkspace.shared.activateFileViewerSelecting([file])
                } else {
                    manager.lastError = String(localized: "The recording could not be saved.")
                }
            }
        }
        do {
            try process.run()
            recorder = process
            isRecording = true
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// SIGINT lets scrcpy finalize the MP4; SIGKILL would leave it unplayable.
    func stopRecording() {
        recorder?.interrupt()
    }

    static func activeDevice(in workspace: ADBWorkspaceState) -> ADBDevice? {
        let ready = workspace.devices.filter { $0.state.isReady }
        guard let device = workspace.selectedDevice.flatMap({ $0.state.isReady ? $0 : nil }) ?? ready.first else { return nil }
        // Same phone connected over USB and Wi-Fi (mDNS serial embeds the USB serial): mirror over USB, far less latency.
        guard device.isWireless else { return device }
        return ready.first { !$0.isWireless && !$0.isEmulator && device.id.contains($0.id) } ?? device
    }

    // MARK: - Docked overlay

    /// Follows the scrcpy window closely while one exists.
    private static let trackingInterval: TimeInterval = 0.05
    /// Cheap poll while nothing is mirroring, so the window list is not scanned 20 times a second all day.
    private static let idleInterval: TimeInterval = 1.0
    @ObservationIgnored private var trackingInterval: TimeInterval = 0

    func startMonitoring(workspace: ADBWorkspaceState) {
        self.workspace = workspace
        guard trackingTimer == nil else { return }
        scheduleTracking(interval: Self.idleInterval)
        updateOverlayPositionAndVisibility()
    }

    private func scheduleTracking(interval: TimeInterval) {
        guard interval != trackingInterval else { return }
        trackingTimer?.invalidate()
        trackingInterval = interval
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.updateOverlayPositionAndVisibility()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        trackingTimer = timer
    }

    private func updateOverlayPositionAndVisibility() {
        pruneEndedSessions()
        let window = findScrcpyWindow()
        if mirrorPID != window?.pid { mirrorPID = window?.pid }
        scheduleTracking(interval: window != nil || !mirrorSessions.isEmpty ? Self.trackingInterval : Self.idleInterval)

        guard let workspace, let scrcpyQuartzBounds = window?.bounds else {
            hidePanel()
            return
        }

        let panel = ensurePanel(workspace: workspace)

        // Convert Quartz top-left screen coordinates to AppKit bottom-left coordinates
        let primaryScreenHeight = NSScreen.screens.first?.frame.height ?? 1080
        let scrcpyAppKitTop = primaryScreenHeight - scrcpyQuartzBounds.origin.y
        let targetHeight = panel.contentView?.fittingSize.height ?? 480

        // Prefer docking on the right side of the scrcpy window; if too close to screen edge, dock on the left
        let screenMaxX = NSScreen.screens.map(\.frame.maxX).max() ?? 1920
        let xPos: CGFloat
        if scrcpyQuartzBounds.maxX + panelWidth + 10 <= screenMaxX {
            xPos = scrcpyQuartzBounds.maxX + 6
        } else {
            xPos = max(8, scrcpyQuartzBounds.minX - panelWidth - 6)
        }

        let yPos = scrcpyAppKitTop - targetHeight - 28
        let targetFrame = NSRect(x: xPos, y: yPos, width: panelWidth, height: targetHeight)

        if panel.frame != targetFrame {
            panel.setFrame(targetFrame, display: true)
        }
        if !panel.isVisible {
            panel.orderFrontRegardless()
        }
    }

    private func findScrcpyWindow() -> (bounds: CGRect, pid: pid_t)? {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let windowList = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }

        for entry in windowList {
            guard let layer = entry[kCGWindowLayer as String] as? Int, layer <= NSWindow.Level.floating.rawValue,
                  let ownerPID = entry[kCGWindowOwnerPID as String] as? pid_t else { continue }
            let ownerName = (entry[kCGWindowOwnerName as String] as? String)?.lowercased() ?? ""
            guard mirrorSessions.values.contains(ownerPID) || ownerName.contains("scrcpy") else { continue }

            if let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
               let rect = CGRect(dictionaryRepresentation: boundsDict),
               rect.width > 120, rect.height > 180 {
                return (rect, ownerPID)
            }
        }
        return nil
    }

    private func ensurePanel(workspace: ADBWorkspaceState) -> NSPanel {
        if let panel { return panel }
        let newPanel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: panelWidth, height: 480),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.isFloatingPanel = true
        // Above scrcpy's own --always-on-top window (which uses the floating level).
        newPanel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        newPanel.backgroundColor = .clear
        newPanel.isOpaque = false
        newPanel.hasShadow = true
        newPanel.hidesOnDeactivate = false
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        newPanel.contentView = NSHostingView(rootView: ScrcpyDockedToolbarView(manager: self, workspace: workspace))
        panel = newPanel
        return newPanel
    }

    private func hidePanel() {
        if panel?.isVisible == true {
            panel?.orderOut(nil)
        }
    }
}

// MARK: - Shared mirroring options form

struct MirroringOptionsForm: View {
    @Binding var options: ScrcpyLaunchOptions

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Max Resolution", selection: $options.maxSize) {
                Text("Original").tag(0)
                Text("1920 px").tag(1920)
                Text("1280 px").tag(1280)
                Text("1024 px").tag(1024)
            }

            Picker("Bitrate", selection: $options.bitRateMbps) {
                Text("4 Mbps").tag(4)
                Text("8 Mbps").tag(8)
                Text("16 Mbps").tag(16)
                Text("24 Mbps").tag(24)
            }

            Picker("Max FPS", selection: $options.maxFPS) {
                Text("30 FPS").tag(30)
                Text("60 FPS").tag(60)
                Text("120 FPS").tag(120)
            }

            Picker("Anti-Stutter", selection: $options.videoBufferMs) {
                Text("Off (lowest latency)").tag(0)
                Text("50 ms").tag(50)
                Text("100 ms").tag(100)
                Text("200 ms").tag(200)
            }
            .help("Video buffer: adds a fixed delay but removes stutter caused by Wi-Fi spikes.")

            Divider()

            Toggle("Always on Top", isOn: $options.alwaysOnTop)
            Toggle("Forward Phone Audio", isOn: $options.forwardAudio)
            Toggle("Keep Screen Awake", isOn: $options.stayAwake)
            Toggle("Turn Off Physical Screen", isOn: $options.turnScreenOff)
            Toggle("Show Touches", isOn: $options.showTouches)
        }
    }
}

private struct MirroringSettingsPopover: View {
    @Bindable var manager: ScrcpyCompanionOverlayManager

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Mirroring Settings")
                    .font(.headline)
                Spacer()
                Label(manager.isWirelessTarget ? "Wi-Fi Profile" : "USB Profile",
                      systemImage: manager.isWirelessTarget ? "wifi" : "cable.connector")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.quaternary, in: Capsule())
            }

            MirroringOptionsForm(options: $manager.options)

            Text("Wi-Fi and USB keep separate settings. Changes apply when the session restarts.")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack {
                Button("Recommended") {
                    manager.options = .recommended(wireless: manager.isWirelessTarget)
                }
                .disabled(manager.options == .recommended(wireless: manager.isWirelessTarget))
                Spacer()
                Button("Apply and Restart") {
                    manager.restartMirroring()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
        .frame(width: 300)
    }
}

// MARK: - Docked Floating Toolbar SwiftUI View

private struct ScrcpyDockedToolbarView: View {
    @Bindable var manager: ScrcpyCompanionOverlayManager
    let workspace: ADBWorkspaceState
    @State private var isShowingSettings = false

    var body: some View {
        VStack(spacing: 6) {
            Button {
                manager.isCollapsed.toggle()
            } label: {
                Image(systemName: manager.isCollapsed ? "chevron.down.circle.fill" : "chevron.up.circle.fill")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(manager.isCollapsed ? "Show Controls" : "Hide Controls")
            .accessibilityLabel(manager.isCollapsed ? "Show Controls" : "Hide Controls")

            dockButton("Settings", symbol: "gearshape.fill") {
                isShowingSettings.toggle()
            }
            .popover(isPresented: $isShowingSettings, arrowEdge: .trailing) {
                MirroringSettingsPopover(manager: manager)
            }

            if !manager.isCollapsed {
                Divider()

                dockButton("Back", symbol: "chevron.backward", prominent: true) { sendKey(.back) }
                dockButton("Home", symbol: "circle.circle.fill", prominent: true) { sendKey(.home) }
                dockButton("Apps", symbol: "square.on.square", prominent: true) { sendKey(.appSwitch) }

                Divider()

                dockButton("Power", symbol: "power", tint: .red) { sendKey(.power) }
                dockButton("Vol +", symbol: "speaker.wave.3.fill") { sendKey(.volumeUp) }
                dockButton("Vol -", symbol: "speaker.wave.1.fill") { sendKey(.volumeDown) }
                dockButton("Mute", symbol: "speaker.slash.fill") { sendKey(.volumeMute) }

                Divider()

                dockButton("Notifs", symbol: "bell.badge.fill") {
                    runADB { client, adbPath, serial in
                        try await client.expandNotificationsPanel(adbPath: adbPath, deviceSerial: serial)
                    }
                }
                dockButton("Panel", symbol: "switch.2") {
                    runADB { client, adbPath, serial in
                        try await client.expandQuickSettingsPanel(adbPath: adbPath, deviceSerial: serial)
                    }
                }
                dockButton("Capture", symbol: "camera.viewfinder") { sendKey(.sysRq) }

                Divider()

                dockButton("Stop", symbol: "stop.fill", tint: .red) {
                    if let serial = manager.dockedSerial { manager.stopMirroring(serial: serial) } else { manager.stopMirroring() }
                }
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 6)
        .frame(width: 68)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
        .animation(.snappy, value: manager.isCollapsed)
    }

    private func dockButton(
        _ label: LocalizedStringKey,
        symbol: String,
        prominent: Bool = false,
        tint: Color? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .semibold))
                Text(label)
                    .font(.system(size: 9, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(tint ?? (prominent ? Color.accentColor : Color.primary))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(prominent ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.06))
            )
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    private func sendKey(_ key: AndroidKeyEvent) {
        runADB { client, adbPath, serial in
            try await client.sendKeyEvent(key, adbPath: adbPath, deviceSerial: serial)
        }
    }

    private func runADB(_ work: @escaping (ADBClient, String, String) async throws -> Void) {
        guard let adbPath = workspace.settings.resolvedADBPath,
              let serial = manager.dockedSerial ?? ScrcpyCompanionOverlayManager.activeDevice(in: workspace)?.id else { return }
        let client = workspace.client
        Task { try? await work(client, adbPath, serial) }
    }
}

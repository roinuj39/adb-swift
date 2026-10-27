import AppKit
import CoreGraphics
import SwiftUI

/// Automatically detects any running `scrcpy` window on macOS (e.g. "SM-S931B")
/// and docks a floating hardware & navigation control bar right onto its edge,
/// moving in lockstep with the `scrcpy` window.
@MainActor
final class ScrcpyCompanionOverlayManager {
    static let shared = ScrcpyCompanionOverlayManager()

    private var panel: NSPanel?
    private var trackingTimer: Timer?
    private weak var workspace: ADBWorkspaceState?
    private var trackedPIDs: Set<pid_t> = []
    private var isCollapsed: Bool = false

    private let panelWidth: CGFloat = 68
    private let expandedHeight: CGFloat = 540
    private let collapsedHeight: CGFloat = 48

    private init() {}

    func startMonitoring(workspace: ADBWorkspaceState) {
        self.workspace = workspace
        guard trackingTimer == nil else { return }

        let timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.updateOverlayPositionAndVisibility()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.trackingTimer = timer
        updateOverlayPositionAndVisibility()
    }

    func registerLaunchedPID(_ pid: pid_t, workspace: ADBWorkspaceState) {
        self.trackedPIDs.insert(pid)
        startMonitoring(workspace: workspace)
    }

    private func updateOverlayPositionAndVisibility() {
        guard let workspace,
              let device = workspace.selectedDevice ?? workspace.devices.first(where: { $0.state.isReady }) else {
            hidePanel()
            return
        }

        guard let scrcpyQuartzBounds = findScrcpyWindowQuartzBounds() else {
            hidePanel()
            return
        }

        ensurePanelExists(workspace: workspace, device: device)
        guard let panel else { return }

        // Convert Quartz top-left screen coordinates to AppKit bottom-left coordinates
        let primaryScreenHeight = NSScreen.screens.first?.frame.height ?? 1080
        let scrcpyAppKitTop = primaryScreenHeight - scrcpyQuartzBounds.origin.y
        let scrcpyAppKitRight = scrcpyQuartzBounds.maxX
        let scrcpyAppKitLeft = scrcpyQuartzBounds.origin.x

        let targetHeight = isCollapsed
            ? collapsedHeight
            : min(expandedHeight, max(360, scrcpyQuartzBounds.height - 28))

        // Prefer docking on the right side of the scrcpy window; if too close to screen edge, dock on the left
        let screenMaxX = NSScreen.screens.map(\.frame.maxX).max() ?? 1920
        let xPos: CGFloat
        if scrcpyAppKitRight + panelWidth + 10 <= screenMaxX {
            xPos = scrcpyAppKitRight + 6
        } else {
            xPos = max(8, scrcpyAppKitLeft - panelWidth - 6)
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

    private func findScrcpyWindowQuartzBounds() -> CGRect? {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let windowList = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }

        for entry in windowList {
            guard let layer = entry[kCGWindowLayer as String] as? Int, layer == 0 else { continue }
            let ownerName = (entry[kCGWindowOwnerName as String] as? String)?.lowercased() ?? ""
            let ownerPID = entry[kCGWindowOwnerPID as String] as? pid_t

            let isScrcpyProcess = (ownerPID != nil && trackedPIDs.contains(ownerPID!)) || ownerName.contains("scrcpy")
            guard isScrcpyProcess else { continue }

            if let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
               let rect = CGRect(dictionaryRepresentation: boundsDict),
               rect.width > 120, rect.height > 180 {
                return rect
            }
        }
        return nil
    }

    private func ensurePanelExists(workspace: ADBWorkspaceState, device: ADBDevice) {
        if panel == nil {
            let newPanel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: panelWidth, height: expandedHeight),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            newPanel.isFloatingPanel = true
            newPanel.level = .floating
            newPanel.backgroundColor = .clear
            newPanel.isOpaque = false
            newPanel.hasShadow = true
            newPanel.hidesOnDeactivate = false
            newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            self.panel = newPanel
        }

        let rootView = ScrcpyDockedToolbarView(
            workspace: workspace,
            device: device,
            isCollapsed: isCollapsed,
            onToggleCollapse: { [weak self] in
                guard let self else { return }
                self.isCollapsed.toggle()
                self.panel?.contentView = NSHostingView(
                    rootView: ScrcpyDockedToolbarView(
                        workspace: workspace,
                        device: device,
                        isCollapsed: self.isCollapsed,
                        onToggleCollapse: { [weak self] in
                            self?.isCollapsed.toggle()
                            self?.refreshPanelContent()
                        }
                    )
                )
                self.updateOverlayPositionAndVisibility()
            }
        )

        if panel?.contentView == nil {
            panel?.contentView = NSHostingView(rootView: rootView)
        }
    }

    private func refreshPanelContent() {
        guard let workspace,
              let device = workspace.selectedDevice ?? workspace.devices.first(where: { $0.state.isReady }) else { return }
        panel?.contentView = NSHostingView(
            rootView: ScrcpyDockedToolbarView(
                workspace: workspace,
                device: device,
                isCollapsed: isCollapsed,
                onToggleCollapse: { [weak self] in
                    self?.isCollapsed.toggle()
                    self?.refreshPanelContent()
                    self?.updateOverlayPositionAndVisibility()
                }
            )
        )
    }

    private func hidePanel() {
        if panel?.isVisible == true {
            panel?.orderOut(nil)
        }
    }
}

// MARK: - Docked Floating Toolbar SwiftUI View

private struct ScrcpyDockedToolbarView: View {
    @Bindable var workspace: ADBWorkspaceState
    let device: ADBDevice
    let isCollapsed: Bool
    let onToggleCollapse: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            // Collapse / Expand Header
            Button(action: onToggleCollapse) {
                Image(systemName: isCollapsed ? "chevron.down.circle.fill" : "GAMECONTROLLER.FILL".lowercased())
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.plain)
            .help(isCollapsed ? "Expandir controles" : "Minimizar barra de control")

            if !isCollapsed {
                Divider()

                // Primary Navigation (Back, Home, Recents)
                dockButton("Atrás", symbol: "chevron.backward", prominent: true) {
                    sendKey(.back)
                }
                dockButton("Home", symbol: "circle.circle.fill", prominent: true) {
                    sendKey(.home)
                }
                dockButton("Apps", symbol: "square.on.square", prominent: true) {
                    sendKey(.appSwitch)
                }

                Divider()

                // Hardware Buttons (Power, Volume, Notifications, Screenshot)
                dockButton("Power", symbol: "power", tint: .red) {
                    sendKey(.power)
                }
                dockButton("Vol +", symbol: "speaker.wave.3.fill") {
                    sendKey(.volumeUp)
                }
                dockButton("Vol -", symbol: "speaker.wave.1.fill") {
                    sendKey(.volumeDown)
                }
                dockButton("Mute", symbol: "speaker.slash.fill") {
                    sendKey(.volumeMute)
                }

                Divider()

                dockButton("Notif", symbol: "bell.badge.fill") {
                    Task {
                        guard let adbPath = workspace.settings.resolvedADBPath else { return }
                        try? await workspace.client.expandNotificationsPanel(adbPath: adbPath, deviceSerial: device.id)
                    }
                }
                dockButton("Panel", symbol: "switch.2") {
                    Task {
                        guard let adbPath = workspace.settings.resolvedADBPath else { return }
                        try? await workspace.client.expandQuickSettingsPanel(adbPath: adbPath, deviceSerial: device.id)
                    }
                }
                dockButton("Foto", symbol: "camera.viewfinder") {
                    sendKey(.sysRq)
                }
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 6)
        .frame(width: 68)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.16), lineWidth: 1)
        )
    }

    private func dockButton(
        _ label: String,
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
    }

    private func sendKey(_ key: AndroidKeyEvent) {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        Task {
            try? await workspace.client.sendKeyEvent(key, adbPath: adbPath, deviceSerial: device.id)
        }
    }
}

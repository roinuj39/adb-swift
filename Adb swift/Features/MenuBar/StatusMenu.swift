import AppKit
import SwiftUI

/// Menu bar icon; filled while mirroring or clipboard sync is running.
struct StatusMenuIcon: View {
    let workspace: ADBWorkspaceState
    private var manager: ScrcpyCompanionOverlayManager { .shared }

    var body: some View {
        Image(systemName: manager.isRecording ? "record.circle" : manager.isMirroring || manager.isClipboardSyncing ? "iphone.radiowaves.left.and.right" : "iphone")
            .task(id: ScrcpyCompanionOverlayManager.activeDevice(in: workspace)?.id) {
                await QuickActions.refreshPhoneApps(workspace: workspace)
            }
            .task {
                // Window may never open (or be closed); the menu still needs live devices.
                workspace.settings.applyAppearance()
                workspace.startMonitoring()
                manager.startMonitoring(workspace: workspace)
            }
    }
}

struct StatusMenu: View {
    @Bindable var workspace: ADBWorkspaceState
    @Environment(\.openWindow) private var openWindow
    private var manager: ScrcpyCompanionOverlayManager { .shared }

    var body: some View {
        let ready = workspace.devices.filter { $0.state.isReady }

        if ready.isEmpty {
            Text("No Devices Connected")
        } else {
            Picker("Device", selection: $workspace.selectedDeviceID) {
                ForEach(ready) { device in
                    Text("\(device.displayName) · \(device.connectionBadgeText)").tag(Optional(device.id))
                }
            }
        }

        Divider()

        if ready.count > 1 {
            Menu("Mirroring") {
                ForEach(ready) { device in
                    Toggle("\(device.displayName) · \(device.connectionBadgeText)", isOn: Binding(
                        get: { manager.isMirroring(device.id) },
                        set: { _ in manager.toggleMirroring(device: device, workspace: workspace) }
                    ))
                }
                Divider()
                Button("Stop All") { manager.stopMirroring() }
                    .disabled(!manager.isMirroring)
            }
        } else {
            Toggle("Mirroring", isOn: Binding(
                get: { manager.isMirroring },
                set: { _ in manager.toggleMirroring(workspace: workspace) }
            ))
        }

        Toggle("Sync Clipboard", isOn: Binding(
            get: { manager.isClipboardSyncing },
            set: { _ in manager.toggleClipboardSync(workspace: workspace) }
        ))

        Toggle("Record Screen", isOn: Binding(
            get: { manager.isRecording },
            set: { _ in manager.toggleRecording(workspace: workspace) }
        ))

        Divider()

        Button("Copy Screenshot", action: copyScreenshot)
            .disabled(ready.isEmpty)
        Button("Install APK…") { QuickActions.promptInstallAPK(workspace: workspace) }
            .disabled(ready.isEmpty)
        Button("Send File to Phone…") { QuickActions.promptSendFiles(workspace: workspace) }
            .disabled(ready.isEmpty)
        Button("Open Copied Link on Phone") { QuickActions.openCopiedLinkOnPhone(workspace: workspace) }
            .disabled(ready.isEmpty)
        Menu("Open App on Phone") {
            ForEach(manager.phoneApps) { app in
                Button(app.name) { QuickActions.openPhoneApp(app, workspace: workspace) }
            }
        }
        .disabled(manager.phoneApps.isEmpty)
        if QuickActions.wifiCandidate(workspace) != nil {
            Button("Connect over Wi-Fi") { QuickActions.connectOverWiFi(workspace: workspace) }
        }

        if let error = manager.lastError {
            Divider()
            Text(error)
            Button("Dismiss Warning") { manager.lastError = nil }
        }

        Divider()

        Button("Open Main Window") {
            openWindow(id: "main")
            NSApp.activate()
        }
        SettingsLink { Text("Settings…") }
        Button("Quit") { NSApp.terminate(nil) }
    }

    private func copyScreenshot() {
        guard let adbPath = workspace.settings.resolvedADBPath,
              let device = ScrcpyCompanionOverlayManager.activeDevice(in: workspace) else { return }
        let client = workspace.client
        Task {
            do {
                let png = try await client.captureScreenshotPNG(adbPath: adbPath, deviceSerial: device.id)
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setData(png, forType: .png)
            } catch {
                manager.lastError = String(localized: "Could not take screenshot: \(error.localizedDescription)")
            }
        }
    }
}

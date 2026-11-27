import AppKit
import ServiceManagement
import UniformTypeIdentifiers
import UserNotifications

/// Owns the shared workspace so Finder/Dock "Open With" can reach it before any window exists.
final class AppDelegate: NSObject, NSApplicationDelegate {
    let workspace = ADBWorkspaceState()

    func applicationDidFinishLaunching(_ notification: Notification) {
        workspace.onReadyDevicesChanged = { added, removed, isInitial in
            QuickActions.handleDeviceChanges(added: added, removed: removed, isInitial: isInitial, workspace: self.workspace)
        }
        if workspace.settings.notifyDeviceChanges {
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
    }

    /// APKs dropped on the Dock icon or opened from Finder.
    func application(_ application: NSApplication, open urls: [URL]) {
        QuickActions.installAPKs(urls, workspace: workspace)
    }
}

/// One-shot actions shared by the menu bar, the main window and the Dock.
enum QuickActions {
    private static var manager: ScrcpyCompanionOverlayManager { .shared }

    // MARK: - APK install

    nonisolated static func isAPK(_ url: URL) -> Bool { url.pathExtension.lowercased() == "apk" }

    static func promptInstallAPK(workspace: ADBWorkspaceState) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [UTType(filenameExtension: "apk") ?? .data]
        NSApp.activate()
        guard panel.runModal() == .OK else { return }
        installAPKs(panel.urls, workspace: workspace)
    }

    static func installAPKs(_ urls: [URL], workspace: ADBWorkspaceState) {
        let apks = urls.filter(isAPK)
        guard !apks.isEmpty else { return }
        Task {
            // Opened from Finder at launch: the device list may not be loaded yet.
            if workspace.devices.isEmpty { await workspace.refreshEnvironmentAndDevices() }
            guard let (adbPath, device) = target(workspace) else { return }
            for apk in apks {
                do {
                    _ = try await workspace.client.installAPK(localURL: apk, adbPath: adbPath, deviceSerial: device.id)
                    notify(String(localized: "APK installed"), String(localized: "\(apk.lastPathComponent) was installed on \(device.displayName)."))
                } catch {
                    manager.lastError = String(localized: "Could not install \(apk.lastPathComponent): \(error.localizedDescription)")
                }
            }
        }
    }

    // MARK: - Wi-Fi

    /// USB device that has no Wi-Fi connection yet; nil hides the menu item.
    static func wifiCandidate(_ workspace: ADBWorkspaceState) -> ADBDevice? {
        guard let device = ScrcpyCompanionOverlayManager.activeDevice(in: workspace),
              !device.isWireless, !device.isEmulator else { return nil }
        let alreadyWireless = workspace.devices.contains { $0.isWireless && $0.id.contains(device.id) }
        return alreadyWireless ? nil : device
    }

    /// Reads the phone's Wi-Fi IP over USB, switches adb to TCP/IP and connects, so the cable can be unplugged.
    static func connectOverWiFi(workspace: ADBWorkspaceState) {
        guard let adbPath = workspace.settings.resolvedADBPath, let device = wifiCandidate(workspace) else { return }
        let client = workspace.client
        Task {
            do {
                let raw = try await client.runADB(adbPath: adbPath, arguments: ["shell", "ip -o -4 addr show wlan0"], deviceSerial: device.id)
                guard let ip = parseIPv4(raw) else {
                    manager.lastError = String(localized: "The phone is not on Wi-Fi. Connect it to the same network as this Mac.")
                    return
                }
                _ = try await client.enableTCPIPMode(port: 5555, deviceSerial: device.id, adbPath: adbPath)
                // adbd restarts in TCP mode; give it a moment before connecting.
                var result = ""
                for _ in 0..<5 {
                    try await Task.sleep(for: .seconds(1.5))
                    result = try await client.connectWireless(hostPort: "\(ip):5555", adbPath: adbPath)
                    if result.contains("connected to") { break }
                }
                await workspace.refreshEnvironmentAndDevices()
                if result.contains("connected to") {
                    notify(String(localized: "Connected over Wi-Fi"), String(localized: "\(device.displayName) is reachable at \(ip). You can unplug the cable."))
                } else {
                    manager.lastError = String(localized: "Could not connect over Wi-Fi: \(result)")
                }
            } catch {
                manager.lastError = String(localized: "Could not connect over Wi-Fi: \(error.localizedDescription)")
            }
        }
    }

    static func parseIPv4(_ raw: String) -> String? {
        guard let match = raw.firstMatch(of: #/inet (\d{1,3}(?:\.\d{1,3}){3})/#) else { return nil }
        return String(match.1)
    }

    // MARK: - Open link

    static func openCopiedLinkOnPhone(workspace: ADBWorkspaceState) {
        let text = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.contains(where: \.isWhitespace), URL(string: text)?.scheme?.isEmpty == false else {
            manager.lastError = String(localized: "The clipboard does not contain a link.")
            return
        }
        guard let (adbPath, device) = target(workspace) else { return }
        // The command runs in the phone's shell: single-quote the URL so & ; $ stay literal.
        let quoted = "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let client = workspace.client
        Task {
            do {
                _ = try await client.runADB(adbPath: adbPath, arguments: ["shell", "am start -a android.intent.action.VIEW -d \(quoted)"], deviceSerial: device.id)
            } catch {
                manager.lastError = String(localized: "Could not open the link on the phone: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Launch at login

    static var launchesAtLogin: Bool { SMAppService.mainApp.status == .enabled }

    static func setLaunchesAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            manager.lastError = String(localized: "Could not change Open at Login: \(error.localizedDescription)")
        }
    }

    // MARK: - Device events

    static func handleDeviceChanges(added: [ADBDevice], removed: [ADBDevice], isInitial: Bool, workspace: ADBWorkspaceState) {
        let settings = workspace.settings
        if !added.isEmpty {
            if settings.autoStartClipboard, !manager.isClipboardSyncing { manager.startClipboardSync(workspace: workspace) }
            if settings.autoStartMirroring, !manager.isMirroring { manager.startMirroring(workspace: workspace) }
        }
        // Devices already plugged in at launch are not news.
        guard settings.notifyDeviceChanges, !isInitial else { return }
        for device in added {
            notify(String(localized: "Device connected"), "\(device.displayName) · \(device.connectionBadgeText)")
        }
        for device in removed {
            notify(String(localized: "Device disconnected"), "\(device.displayName) · \(device.connectionBadgeText)")
        }
    }

    // MARK: - Helpers

    static func notify(_ title: String, _ body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    private static func target(_ workspace: ADBWorkspaceState) -> (String, ADBDevice)? {
        guard let adbPath = workspace.settings.resolvedADBPath else {
            manager.lastError = String(localized: "adb was not found. Set its path in Settings.")
            return nil
        }
        guard let device = ScrcpyCompanionOverlayManager.activeDevice(in: workspace) else {
            manager.lastError = String(localized: "Connect and authorize an Android device first.")
            return nil
        }
        return (adbPath, device)
    }
}

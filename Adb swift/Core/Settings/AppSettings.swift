import AppKit
import Observation

@Observable
final class AppSettings {
    private static let customADBPathKey = "adbswift.settings.customADBPath"
    private static let customScrcpyPathKey = "adbswift.settings.customScrcpyPath"
    private static let customEmulatorPathKey = "adbswift.settings.customEmulatorPath"
    private static let autoRefreshDevicesKey = "adbswift.settings.autoRefreshDevices"
    private static let appearanceKey = "adbswift.settings.appearance"
    private static let notifyDeviceChangesKey = "adbswift.settings.notifyDeviceChanges"
    private static let autoStartMirroringKey = "adbswift.settings.autoStartMirroring"
    private static let autoStartClipboardKey = "adbswift.settings.autoStartClipboard"

    var notifyDeviceChanges: Bool {
        didSet { UserDefaults.standard.set(notifyDeviceChanges, forKey: Self.notifyDeviceChangesKey) }
    }

    var autoStartMirroring: Bool {
        didSet { UserDefaults.standard.set(autoStartMirroring, forKey: Self.autoStartMirroringKey) }
    }

    var autoStartClipboard: Bool {
        didSet { UserDefaults.standard.set(autoStartClipboard, forKey: Self.autoStartClipboardKey) }
    }

    enum Appearance: String, CaseIterable, Identifiable {
        case system, light, dark
        var id: Self { self }
    }

    var appearance: Appearance {
        didSet {
            UserDefaults.standard.set(appearance.rawValue, forKey: Self.appearanceKey)
            applyAppearance()
        }
    }

    /// nil follows the system; set on NSApp so the mirroring panel and menus follow too.
    @MainActor func applyAppearance() {
        switch appearance {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    var customADBPath: String {
        didSet {
            UserDefaults.standard.set(customADBPath, forKey: Self.customADBPathKey)
        }
    }

    var customScrcpyPath: String {
        didSet {
            UserDefaults.standard.set(customScrcpyPath, forKey: Self.customScrcpyPathKey)
        }
    }

    var customEmulatorPath: String {
        didSet {
            UserDefaults.standard.set(customEmulatorPath, forKey: Self.customEmulatorPathKey)
        }
    }

    var autoRefreshDevices: Bool {
        didSet {
            UserDefaults.standard.set(autoRefreshDevices, forKey: Self.autoRefreshDevicesKey)
        }
    }

    init() {
        let defaults = UserDefaults.standard
        self.customADBPath = defaults.string(forKey: Self.customADBPathKey) ?? ""
        self.customScrcpyPath = defaults.string(forKey: Self.customScrcpyPathKey) ?? ""
        self.customEmulatorPath = defaults.string(forKey: Self.customEmulatorPathKey) ?? ""
        self.appearance = defaults.string(forKey: Self.appearanceKey).flatMap(Appearance.init) ?? .system
        self.notifyDeviceChanges = defaults.object(forKey: Self.notifyDeviceChangesKey) as? Bool ?? true
        self.autoStartMirroring = defaults.bool(forKey: Self.autoStartMirroringKey)
        self.autoStartClipboard = defaults.bool(forKey: Self.autoStartClipboardKey)
        if defaults.object(forKey: Self.autoRefreshDevicesKey) == nil {
            self.autoRefreshDevices = true
        } else {
            self.autoRefreshDevices = defaults.bool(forKey: Self.autoRefreshDevicesKey)
        }
    }

    /// Candidate paths searched when locating `adb` on macOS.
    var candidateADBPaths: [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var paths: [String] = []

        let trimmedCustom = customADBPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedCustom.isEmpty {
            paths.append((trimmedCustom as NSString).expandingTildeInPath)
        }

        if let envHome = ProcessInfo.processInfo.environment["ANDROID_HOME"], !envHome.isEmpty {
            paths.append("\(envHome)/platform-tools/adb")
        }
        if let envSDK = ProcessInfo.processInfo.environment["ANDROID_SDK_ROOT"], !envSDK.isEmpty {
            paths.append("\(envSDK)/platform-tools/adb")
        }

        paths.append(contentsOf: [
            "\(home)/Library/Android/sdk/platform-tools/adb",
            "/opt/homebrew/bin/adb",
            "/usr/local/bin/adb",
            "/usr/bin/adb"
        ])

        return paths
    }

    /// Returns the first valid executable `adb` path found on the system.
    var resolvedADBPath: String? {
        for path in candidateADBPaths {
            if FileManager.default.isExecutableFile(atPath: path) {
                return path
            }
        }
        return nil
    }

    /// Candidate paths searched when locating `emulator` on macOS.
    var resolvedEmulatorPath: String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var paths: [String] = []

        let trimmedCustom = customEmulatorPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedCustom.isEmpty {
            paths.append((trimmedCustom as NSString).expandingTildeInPath)
        }

        if let envHome = ProcessInfo.processInfo.environment["ANDROID_HOME"], !envHome.isEmpty {
            paths.append("\(envHome)/emulator/emulator")
        }
        paths.append(contentsOf: [
            "\(home)/Library/Android/sdk/emulator/emulator",
            "/opt/homebrew/bin/emulator",
            "/usr/local/bin/emulator"
        ])

        for path in paths {
            if FileManager.default.isExecutableFile(atPath: path) {
                return path
            }
        }
        return nil
    }

    /// Candidate paths searched when locating `scrcpy` on macOS.
    var resolvedScrcpyPath: String? {
        var paths: [String] = []
        let trimmedCustom = customScrcpyPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedCustom.isEmpty {
            paths.append((trimmedCustom as NSString).expandingTildeInPath)
        }
        paths.append(contentsOf: [
            "/opt/homebrew/bin/scrcpy",
            "/usr/local/bin/scrcpy"
        ])

        for path in paths {
            if FileManager.default.isExecutableFile(atPath: path) {
                return path
            }
        }
        return nil
    }
}

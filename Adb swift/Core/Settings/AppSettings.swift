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

        var title: String {
            switch self {
            case .system: String(localized: "System")
            case .light: String(localized: "Light")
            case .dark: String(localized: "Dark")
            }
        }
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
            revalidateToolPaths()
        }
    }

    var customScrcpyPath: String {
        didSet {
            UserDefaults.standard.set(customScrcpyPath, forKey: Self.customScrcpyPathKey)
            revalidateToolPaths()
        }
    }

    var customEmulatorPath: String {
        didSet {
            UserDefaults.standard.set(customEmulatorPath, forKey: Self.customEmulatorPathKey)
            revalidateToolPaths()
        }
    }

    var autoRefreshDevices: Bool {
        didSet {
            UserDefaults.standard.set(autoRefreshDevices, forKey: Self.autoRefreshDevicesKey)
        }
    }

    /// First executable `adb` found; nil until one is installed or configured.
    private(set) var resolvedADBPath: String?
    /// First executable Android SDK `emulator` found (optional, only for AVDs).
    private(set) var resolvedEmulatorPath: String?
    /// First executable `scrcpy` found (optional, for mirroring and clipboard sync).
    private(set) var resolvedScrcpyPath: String?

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
        revalidateToolPaths()
    }

    /// Re-checks the file system for the external tools. Called when a custom path changes and
    /// whenever the environment is refreshed, so a freshly installed tool is picked up.
    func revalidateToolPaths() {
        let adb = Self.firstExecutable(in: candidateADBPaths)
        let emulator = Self.firstExecutable(in: candidateEmulatorPaths)
        let scrcpy = Self.firstExecutable(in: candidateScrcpyPaths)
        if resolvedADBPath != adb { resolvedADBPath = adb }
        if resolvedEmulatorPath != emulator { resolvedEmulatorPath = emulator }
        if resolvedScrcpyPath != scrcpy { resolvedScrcpyPath = scrcpy }
    }

    /// Candidate paths searched when locating `adb` on macOS.
    var candidateADBPaths: [String] {
        var paths = Self.customCandidates(customADBPath)
        for sdkRoot in Self.sdkRoots {
            paths.append("\(sdkRoot)/platform-tools/adb")
        }
        paths.append(contentsOf: Self.homebrewCandidates("adb"))
        paths.append("/usr/bin/adb")
        return paths
    }

    /// Candidate paths searched when locating `emulator` on macOS.
    var candidateEmulatorPaths: [String] {
        var paths = Self.customCandidates(customEmulatorPath)
        for sdkRoot in Self.sdkRoots {
            paths.append("\(sdkRoot)/emulator/emulator")
        }
        paths.append(contentsOf: Self.homebrewCandidates("emulator"))
        return paths
    }

    /// Candidate paths searched when locating `scrcpy` on macOS.
    var candidateScrcpyPaths: [String] {
        Self.customCandidates(customScrcpyPath) + Self.homebrewCandidates("scrcpy")
    }

    // MARK: - Path helpers

    private static var sdkRoots: [String] {
        let environment = ProcessInfo.processInfo.environment
        var roots: [String] = []
        for key in ["ANDROID_HOME", "ANDROID_SDK_ROOT"] {
            if let value = environment[key], !value.isEmpty {
                roots.append(value)
            }
        }
        roots.append("\(FileManager.default.homeDirectoryForCurrentUser.path)/Library/Android/sdk")
        return roots
    }

    private static func homebrewCandidates(_ tool: String) -> [String] {
        ["/opt/homebrew/bin/\(tool)", "/usr/local/bin/\(tool)"]
    }

    private static func customCandidates(_ raw: String) -> [String] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        return [(trimmed as NSString).expandingTildeInPath]
    }

    private static func firstExecutable(in paths: [String]) -> String? {
        paths.first { FileManager.default.isExecutableFile(atPath: $0) }
    }
}

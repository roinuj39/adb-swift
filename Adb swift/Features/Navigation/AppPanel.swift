import Foundation

enum AppPanel: String, CaseIterable, Identifiable, Hashable {
    case overview
    case files
    case applications
    case processes
    case performance
    case shell
    case layout
    case screenshot
    case screencast
    case logcat
    case webview
    case bugreport

    var id: String { rawValue }

    enum Category: String, CaseIterable, Identifiable {
        case deviceAndStorage
        case diagnostics
        case inspection

        var id: String { rawValue }

        var title: String {
            switch self {
            case .deviceAndStorage: return String(localized: "Device & Management")
            case .diagnostics: return String(localized: "Performance & Console")
            case .inspection: return String(localized: "Inspection & Capture")
            }
        }
    }

    var category: Category {
        switch self {
        case .overview, .files, .applications:
            return .deviceAndStorage
        case .processes, .performance, .logcat, .shell, .bugreport:
            return .diagnostics
        case .screenshot, .screencast, .layout, .webview:
            return .inspection
        }
    }

    var title: String {
        switch self {
        case .overview: return String(localized: "Overview")
        case .files: return String(localized: "Files")
        case .applications: return String(localized: "Applications")
        case .processes: return String(localized: "Processes")
        case .performance: return String(localized: "Performance")
        case .shell: return String(localized: "Shell")
        case .layout: return String(localized: "Layout Inspector")
        case .screenshot: return String(localized: "Screenshot")
        case .screencast: return String(localized: "Screencast")
        case .logcat: return String(localized: "Logcat")
        case .webview: return String(localized: "WebView")
        case .bugreport: return String(localized: "Bugreport")
        }
    }

    var subtitle: String {
        switch self {
        case .overview:
            return String(localized: "Hardware info, storage, memory, port mapping, and quick controls.")
        case .files:
            return String(localized: "Device file system browser with upload and download support.")
        case .applications:
            return String(localized: "Manage installed APK packages, permissions, data, export, and installation.")
        case .processes:
            return String(localized: "Real-time monitor of running processes (top/ps) with quick termination.")
        case .performance:
            return String(localized: "Real-time charts of CPU, RAM, and temperature.")
        case .shell:
            return String(localized: "Interactive terminal connected through adb shell.")
        case .layout:
            return String(localized: "Inspect the XML view hierarchy (UIAutomator) and interactive bounds.")
        case .screenshot:
            return String(localized: "Instant screenshots with zoom, rotation, copy, and export.")
        case .screencast:
            return String(localized: "Built-in interactive screen mirroring and high-speed scrcpy launcher.")
        case .logcat:
            return String(localized: "Real-time system log stream with filters by level, tag, and text.")
        case .webview:
            return String(localized: "Detect and inspect WebViews and active DevTools sockets on the device.")
        case .bugreport:
            return String(localized: "Instant system diagnostics and adb bugreport package generation.")
        }
    }

    var symbolName: String {
        switch self {
        case .overview: return "iphone.gen3"
        case .files: return "folder"
        case .applications: return "square.grid.2x2"
        case .processes: return "cpu"
        case .performance: return "chart.xyaxis.line"
        case .shell: return "terminal"
        case .layout: return "square.stack.3d.up"
        case .screenshot: return "camera.viewfinder"
        case .screencast: return "play.tv"
        case .logcat: return "doc.text.magnifyingglass"
        case .webview: return "globe"
        case .bugreport: return "ladybug"
        }
    }

    static func panels(in category: Category) -> [AppPanel] {
        allCases.filter { $0.category == category }
    }
}

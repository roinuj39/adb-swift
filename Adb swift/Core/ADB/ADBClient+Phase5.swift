import CoreGraphics
import Foundation

extension ADBClient {
    // MARK: - Layout Inspector Operations

    func dumpUIHierarchyXML(adbPath: String, deviceSerial: String) async throws -> [UILayoutNode] {
        let dumpCommand = "uiautomator dump /sdcard/adbswift_uidump.xml >/dev/null 2>&1 && cat /sdcard/adbswift_uidump.xml && rm -f /sdcard/adbswift_uidump.xml"
        let rawXML = try await runADB(
            adbPath: adbPath,
            arguments: ["shell", dumpCommand],
            deviceSerial: deviceSerial
        )
        return UILayoutNode.parseHierarchyXML(rawXML)
    }

    // MARK: - Screencast & Input Operations

    @discardableResult
    func launchScrcpy(
        scrcpyPath: String,
        adbPath: String,
        deviceSerial: String,
        options: ScrcpyLaunchOptions
    ) throws -> pid_t {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: scrcpyPath)

        var env = ProcessInfo.processInfo.environment
        env["ADB"] = adbPath
        process.environment = env

        var args = ["-s", deviceSerial]
        if options.maxSize > 0 {
            args.append(contentsOf: ["--max-size", "\(options.maxSize)"])
        }
        if options.bitRateMbps > 0 {
            args.append(contentsOf: ["--video-bit-rate", "\(options.bitRateMbps)M"])
        }
        if options.maxFPS > 0 {
            args.append(contentsOf: ["--max-fps", "\(options.maxFPS)"])
        }
        if options.stayAwake {
            args.append("--stay-awake")
        }
        if options.turnScreenOff {
            args.append("--turn-screen-off")
        }
        if options.alwaysOnTop {
            args.append("--always-on-top")
        }
        if options.showTouches {
            args.append("--show-touches")
        }
        if options.videoBufferMs > 0 {
            args.append("--video-buffer=\(options.videoBufferMs)")
        }
        if !options.forwardAudio {
            args.append("--no-audio")
        }

        process.arguments = args
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        return process.processIdentifier
    }

    func sendTap(x: Int, y: Int, adbPath: String, deviceSerial: String) async throws {
        _ = try await runADB(
            adbPath: adbPath,
            arguments: ["shell", "input", "tap", "\(x)", "\(y)"],
            deviceSerial: deviceSerial
        )
    }

    func sendSwipe(x1: Int, y1: Int, x2: Int, y2: Int, durationMs: Int = 250, adbPath: String, deviceSerial: String) async throws {
        _ = try await runADB(
            adbPath: adbPath,
            arguments: ["shell", "input", "swipe", "\(x1)", "\(y1)", "\(x2)", "\(y2)", "\(durationMs)"],
            deviceSerial: deviceSerial
        )
    }

    func expandNotificationsPanel(adbPath: String, deviceSerial: String) async throws {
        _ = try await runADB(
            adbPath: adbPath,
            arguments: ["shell", "cmd", "statusbar", "expand-notifications"],
            deviceSerial: deviceSerial
        )
    }

    func expandQuickSettingsPanel(adbPath: String, deviceSerial: String) async throws {
        _ = try await runADB(
            adbPath: adbPath,
            arguments: ["shell", "cmd", "statusbar", "expand-settings"],
            deviceSerial: deviceSerial
        )
    }

    func collapseStatusBar(adbPath: String, deviceSerial: String) async throws {
        _ = try await runADB(
            adbPath: adbPath,
            arguments: ["shell", "cmd", "statusbar", "collapse"],
            deviceSerial: deviceSerial
        )
    }

    // MARK: - Bugreport & Diagnostic Operations

    func fetchDiagnosticSections(adbPath: String, deviceSerial: String) async throws -> [BugreportSection] {
        async let crashesRaw = try? runADB(
            adbPath: adbPath,
            arguments: ["shell", "logcat -b crash -d -t 200 2>/dev/null"],
            deviceSerial: deviceSerial
        )
        async let activityRaw = try? runADB(
            adbPath: adbPath,
            arguments: ["shell", "dumpsys activity activities | head -n 120 2>/dev/null"],
            deviceSerial: deviceSerial
        )
        async let batteryRaw = try? runADB(
            adbPath: adbPath,
            arguments: ["shell", "dumpsys battery 2>/dev/null"],
            deviceSerial: deviceSerial
        )
        async let meminfoRaw = try? runADB(
            adbPath: adbPath,
            arguments: ["shell", "dumpsys meminfo | head -n 120 2>/dev/null"],
            deviceSerial: deviceSerial
        )
        async let networkRaw = try? runADB(
            adbPath: adbPath,
            arguments: ["shell", "ip addr 2>/dev/null; echo ''; ip route 2>/dev/null"],
            deviceSerial: deviceSerial
        )
        async let sysPropsRaw = try? runADB(
            adbPath: adbPath,
            arguments: ["shell", "getprop 2>/dev/null"],
            deviceSerial: deviceSerial
        )

        let (crashes, activity, battery, meminfo, network, sysProps) = await (
            crashesRaw ?? "",
            activityRaw ?? "",
            batteryRaw ?? "",
            meminfoRaw ?? "",
            networkRaw ?? "",
            sysPropsRaw ?? ""
        )

        return [
            BugreportSection(
                id: "crashes",
                title: String(localized: "Crashes & Fatal Logs"),
                symbol: "exclamationmark.octagon.fill",
                content: crashes.isEmpty ? String(localized: "No recent crashes were recorded in the crash buffer.") : crashes
            ),
            BugreportSection(
                id: "activities",
                title: String(localized: "Activity Stack (dumpsys activity)"),
                symbol: "square.stack.3d.up.fill",
                content: activity
            ),
            BugreportSection(
                id: "meminfo",
                title: String(localized: "Memory Summary (dumpsys meminfo)"),
                symbol: "memorychip.fill",
                content: meminfo
            ),
            BugreportSection(
                id: "battery",
                title: String(localized: "Battery and Power Status"),
                symbol: "battery.100percent",
                content: battery
            ),
            BugreportSection(
                id: "network",
                title: String(localized: "Network Interfaces and Routes"),
                symbol: "network",
                content: network
            ),
            BugreportSection(
                id: "getprop",
                title: String(localized: "System Properties (getprop)"),
                symbol: "list.bullet.rectangle",
                content: sysProps
            )
        ]
    }

    func generateFullBugreportZip(destinationURL: URL, adbPath: String, deviceSerial: String) async throws {
        _ = try await runADB(
            adbPath: adbPath,
            arguments: ["bugreport", destinationURL.path],
            deviceSerial: deviceSerial
        )
    }
}

import Foundation

nonisolated struct DeviceOverviewInfo: Equatable, Sendable {
    let deviceName: String
    let brand: String
    let manufacturer: String
    let marketName: String
    let model: String
    let serialNumber: String
    let androidVersion: String
    let sdkVersion: String
    let securityPatch: String
    let buildDisplayID: String
    let processorSoC: String
    let cpuABI: String
    let cpuCoresCount: Int
    let screenResolution: String
    let screenDensity: String
    let batteryLevel: Int?
    let batteryTemperatureCelsius: Double?
    let batteryStatus: String
    let wifiIPAddress: String?
    let isRootSession: Bool
    let storageUsedBytes: Int64
    let storageTotalBytes: Int64
    let memoryUsedBytes: Int64
    let memoryTotalBytes: Int64

    var storageUsageFraction: Double {
        guard storageTotalBytes > 0 else { return 0 }
        return min(max(Double(storageUsedBytes) / Double(storageTotalBytes), 0), 1)
    }

    var memoryUsageFraction: Double {
        guard memoryTotalBytes > 0 else { return 0 }
        return min(max(Double(memoryUsedBytes) / Double(memoryTotalBytes), 0), 1)
    }

    /// Shell script executed in a single `adb shell` call to gather all device overview data quickly.
    static let snapshotShellCommand: String = [
        "echo '===SECTION:META==='",
        "settings get global device_name 2>/dev/null",
        "id -u 2>/dev/null",
        "echo '===SECTION:PROPS==='",
        "getprop",
        "echo '===SECTION:DF==='",
        "df -k /data 2>/dev/null || df -k /sdcard 2>/dev/null",
        "echo '===SECTION:MEMINFO==='",
        "cat /proc/meminfo 2>/dev/null",
        "echo '===SECTION:WMSIZE==='",
        "wm size 2>/dev/null",
        "echo '===SECTION:WMDENSITY==='",
        "wm density 2>/dev/null",
        "echo '===SECTION:BATTERY==='",
        "dumpsys battery 2>/dev/null",
        "echo '===SECTION:IP==='",
        "ip -o -4 addr show wlan0 2>/dev/null",
        "echo '===SECTION:CPU==='",
        "grep -E '^(processor|Hardware|model name)' /proc/cpuinfo 2>/dev/null"
    ].joined(separator: "; ")

    static func parse(from rawOutput: String, fallbackSerial: String) -> DeviceOverviewInfo {
        let sections = splitSections(rawOutput)

        // 1. Parse getprop
        let props = parseProps(sections["PROPS"] ?? "")

        // 2. Parse META (device_name & uid)
        let metaLines = (sections["META"] ?? "")
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let settingsDeviceName: String? = {
            guard let first = metaLines.first, first != "null", !first.isEmpty else { return nil }
            return first
        }()
        let isRoot = metaLines.contains("0")

        let brand = firstNonEmpty(
            props["ro.product.brand"],
            props["ro.product.system.brand"],
            props["ro.product.vendor.brand"]
        )?.capitalized ?? "Android"

        let manufacturer = firstNonEmpty(
            props["ro.product.manufacturer"],
            props["ro.product.system.manufacturer"],
            brand
        ) ?? brand

        let model = firstNonEmpty(
            props["ro.product.model"],
            props["ro.product.system.model"],
            props["ro.product.vendor.model"]
        ) ?? fallbackSerial

        let marketName = firstNonEmpty(
            props["ro.product.marketname"],
            props["ro.config.marketing_name"],
            props["ro.vendor.product.display"],
            settingsDeviceName,
            model
        ) ?? model

        let deviceName = firstNonEmpty(
            settingsDeviceName,
            marketName,
            model
        ) ?? model

        let serialNumber = firstNonEmpty(
            props["ro.serialno"],
            props["ro.boot.serialno"],
            fallbackSerial
        ) ?? fallbackSerial

        let androidVersion = firstNonEmpty(
            props["ro.build.version.release"],
            props["ro.system.build.version.release"]
        ) ?? String(localized: "Unknown")

        let sdkVersion = firstNonEmpty(
            props["ro.build.version.sdk"],
            props["ro.system.build.version.sdk"]
        ) ?? "-"

        let securityPatch = firstNonEmpty(
            props["ro.build.version.security_patch"],
            props["ro.vendor.build.security_patch"]
        ) ?? "-"

        let buildDisplayID = firstNonEmpty(
            props["ro.build.display.id"],
            props["ro.system.build.id"]
        ) ?? "-"

        // 3. Parse CPU & SoC
        let (cpuHardware, cpuCores) = parseCPUInfo(sections["CPU"] ?? "")
        let socManufacturer = props["ro.soc.manufacturer"] ?? ""
        let socModel = firstNonEmpty(
            props["ro.soc.model"],
            cpuHardware,
            props["ro.board.platform"],
            props["ro.hardware"]
        ) ?? "ARM SoC"

        let processorSoC: String = {
            if !socManufacturer.isEmpty && !socModel.localizedCaseInsensitiveContains(socManufacturer) {
                return "\(socManufacturer) \(socModel)"
            }
            return socModel
        }()

        let cpuABI = firstNonEmpty(
            props["ro.product.cpu.abi"],
            props["ro.product.cpu.abilist"]?.components(separatedBy: ",").first
        ) ?? "-"

        // 4. Parse Screen Size & Density
        let screenResolution = parseWindowMetric(sections["WMSIZE"] ?? "") ?? "-"
        let screenDensity = parseWindowMetric(sections["WMDENSITY"] ?? "").map { "\($0) dpi" } ?? "-"

        // 5. Parse Storage (df -k)
        let (storageUsed, storageTotal) = parseDF(sections["DF"] ?? "")

        // 6. Parse Memory (/proc/meminfo)
        let (memUsed, memTotal) = parseMemInfo(sections["MEMINFO"] ?? "")

        // 7. Parse Battery
        let (batteryLevel, batteryTemp, batteryStatus) = parseBattery(sections["BATTERY"] ?? "")

        // 8. Parse Wi-Fi IP
        let wifiIP = parseIPv4(sections["IP"] ?? "")

        return DeviceOverviewInfo(
            deviceName: deviceName,
            brand: brand,
            manufacturer: manufacturer,
            marketName: marketName,
            model: model,
            serialNumber: serialNumber,
            androidVersion: androidVersion,
            sdkVersion: sdkVersion,
            securityPatch: securityPatch,
            buildDisplayID: buildDisplayID,
            processorSoC: processorSoC,
            cpuABI: cpuABI,
            cpuCoresCount: cpuCores,
            screenResolution: screenResolution,
            screenDensity: screenDensity,
            batteryLevel: batteryLevel,
            batteryTemperatureCelsius: batteryTemp,
            batteryStatus: batteryStatus,
            wifiIPAddress: wifiIP,
            isRootSession: isRoot,
            storageUsedBytes: storageUsed,
            storageTotalBytes: storageTotal,
            memoryUsedBytes: memUsed,
            memoryTotalBytes: memTotal
        )
    }

    // MARK: - Section Parsers

    private static func splitSections(_ raw: String) -> [String: String] {
        var result: [String: String] = [:]
        var currentKey: String?
        var currentLines: [String] = []

        for line in raw.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("===SECTION:") && trimmed.hasSuffix("===") {
                if let key = currentKey {
                    result[key] = currentLines.joined(separator: "\n")
                }
                let start = trimmed.index(trimmed.startIndex, offsetBy: "===SECTION:".count)
                let end = trimmed.index(trimmed.endIndex, offsetBy: -3)
                currentKey = String(trimmed[start..<end])
                currentLines = []
            } else if currentKey != nil {
                currentLines.append(line)
            }
        }
        if let key = currentKey {
            result[key] = currentLines.joined(separator: "\n")
        }
        return result
    }

    private static func parseProps(_ raw: String) -> [String: String] {
        var dict: [String: String] = [:]
        for line in raw.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("["),
                  let keyEnd = trimmed.firstIndex(of: "]"),
                  let valStart = trimmed[keyEnd...].firstIndex(of: "["),
                  let valEnd = trimmed.lastIndex(of: "]"),
                  valStart < valEnd else {
                continue
            }
            let key = String(trimmed[trimmed.index(after: trimmed.startIndex)..<keyEnd])
            let value = String(trimmed[trimmed.index(after: valStart)..<valEnd])
            if !value.isEmpty {
                dict[key] = value
            }
        }
        return dict
    }

    private static func parseCPUInfo(_ raw: String) -> (hardware: String?, cores: Int) {
        var cores = 0
        var hardware: String?
        for line in raw.components(separatedBy: .newlines) {
            let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard parts.count == 2 else { continue }
            if parts[0].lowercased() == "processor" {
                cores += 1
            } else if parts[0].lowercased() == "hardware" || parts[0].lowercased() == "model name" {
                if hardware == nil && !parts[1].isEmpty {
                    hardware = parts[1]
                }
            }
        }
        return (hardware, max(cores, 1))
    }

    private static func parseWindowMetric(_ raw: String) -> String? {
        var physical: String?
        var overrideVal: String?
        for line in raw.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if let range = trimmed.range(of: "Override ", options: .caseInsensitive) {
                let after = trimmed[range.upperBound...]
                if let colon = after.firstIndex(of: ":") {
                    overrideVal = after[after.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                }
            } else if let range = trimmed.range(of: "Physical ", options: .caseInsensitive) {
                let after = trimmed[range.upperBound...]
                if let colon = after.firstIndex(of: ":") {
                    physical = after[after.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                }
            }
        }
        return overrideVal ?? physical
    }

    private static func parseDF(_ raw: String) -> (used: Int64, total: Int64) {
        let lines = raw.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.lowercased().hasPrefix("filesystem") }

        guard let dataLine = lines.last else { return (0, 0) }
        let tokens = dataLine.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        // Standard `df -k`: Filesystem 1K-blocks Used Available Use% Mounted_on
        guard tokens.count >= 4,
              let totalKB = Int64(tokens[1]),
              let usedKB = Int64(tokens[2]) else {
            return (0, 0)
        }
        return (usedKB * 1024, totalKB * 1024)
    }

    private static func parseMemInfo(_ raw: String) -> (used: Int64, total: Int64) {
        var totalKB: Int64 = 0
        var availableKB: Int64 = 0
        var freeKB: Int64 = 0
        var cachedKB: Int64 = 0

        for line in raw.components(separatedBy: .newlines) {
            let parts = line.split(separator: ":").map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2 else { continue }
            let numberToken = parts[1].split(whereSeparator: { $0.isWhitespace }).first.flatMap { Int64($0) } ?? 0
            switch parts[0] {
            case "MemTotal": totalKB = numberToken
            case "MemAvailable": availableKB = numberToken
            case "MemFree": freeKB = numberToken
            case "Cached": cachedKB = numberToken
            default: break
            }
        }

        guard totalKB > 0 else { return (0, 0) }
        let effectiveAvail = availableKB > 0 ? availableKB : (freeKB + cachedKB)
        let usedKB = max(totalKB - effectiveAvail, 0)
        return (usedKB * 1024, totalKB * 1024)
    }

    private static func parseBattery(_ raw: String) -> (level: Int?, tempCelsius: Double?, status: String) {
        var level: Int?
        var scale: Int = 100
        var tempTenths: Int?
        var statusCode: Int?

        for line in raw.components(separatedBy: .newlines) {
            let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard parts.count == 2 else { continue }
            switch parts[0].lowercased() {
            case "level": level = Int(parts[1])
            case "scale": scale = Int(parts[1]) ?? 100
            case "temperature": tempTenths = Int(parts[1])
            case "status": statusCode = Int(parts[1])
            default: break
            }
        }

        let normalizedLevel: Int? = {
            guard let level, scale > 0 else { return nil }
            return Int((Double(level) / Double(scale)) * 100.0)
        }()

        let tempC: Double? = tempTenths.map { Double($0) / 10.0 }
        let statusText: String = {
            switch statusCode {
            case 2: return String(localized: "Charging")
            case 3: return String(localized: "Discharging")
            case 4: return String(localized: "Not Charging")
            case 5: return String(localized: "Full")
            default: return String(localized: "Normal")
            }
        }()

        return (normalizedLevel, tempC, statusText)
    }

    private static func parseIPv4(_ raw: String) -> String? {
        // Example: `30: wlan0    inet 192.168.1.45/24 brd ...`
        for token in raw.split(whereSeparator: { $0.isWhitespace }) {
            let str = String(token)
            if str.contains("."), let slashIndex = str.firstIndex(of: "/") {
                let candidate = String(str[..<slashIndex])
                let octets = candidate.split(separator: ".")
                if octets.count == 4 && octets.allSatisfy({ Int($0) != nil }) {
                    return candidate
                }
            }
        }
        return nil
    }

    private static func firstNonEmpty(_ candidates: String?...) -> String? {
        for item in candidates {
            if let trimmed = item?.trimmingCharacters(in: .whitespacesAndNewlines),
               !trimmed.isEmpty,
               trimmed.lowercased() != "unknown" {
                return trimmed
            }
        }
        return nil
    }
}

// MARK: - Port Mapping Model (adb forward / adb reverse)

nonisolated struct PortMappingRule: Identifiable, Hashable, Sendable {
    enum Direction: String, CaseIterable, Identifiable, Sendable {
        case forward = "forward"
        case reverse = "reverse"

        var id: String { rawValue }

        var title: String {
            switch self {
            case .forward: return "Forward (Mac → Android)"
            case .reverse: return "Reverse (Android → Mac)"
            }
        }

        var badgeTitle: String {
            switch self {
            case .forward: return "FORWARD"
            case .reverse: return "REVERSE"
            }
        }
    }

    var id: String { "\(direction.rawValue):\(localSpec)->\(remoteSpec)" }
    let serial: String
    let direction: Direction
    let localSpec: String
    let remoteSpec: String

    static func parseListOutput(_ output: String, direction: Direction, filterSerial: String) -> [PortMappingRule] {
        var rules: [PortMappingRule] = []
        for rawLine in output.components(separatedBy: .newlines) {
            let tokens = rawLine.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            guard tokens.count >= 3 else { continue }
            let lineSerial = tokens[0]
            let local = tokens[1]
            let remote = tokens[2]
            // `adb reverse --list` sometimes outputs `(reverse)` or transport name in tokens[0]
            if direction == .forward && lineSerial != filterSerial {
                continue
            }
            rules.append(
                PortMappingRule(
                    serial: filterSerial,
                    direction: direction,
                    localSpec: local,
                    remoteSpec: remote
                )
            )
        }
        return rules
    }
}

// MARK: - Remote Control Key Events

nonisolated enum AndroidKeyEvent: Int, CaseIterable, Sendable {
    case home = 3
    case back = 4
    case dpadUp = 19
    case dpadDown = 20
    case dpadLeft = 21
    case dpadRight = 22
    case dpadCenter = 23
    case volumeUp = 24
    case volumeDown = 25
    case power = 26
    case tab = 61
    case enter = 66
    case del = 67
    case menu = 82
    case mediaPlayPause = 85
    case mediaNext = 87
    case mediaPrevious = 88
    case escape = 111
    case sysRq = 120
    case volumeMute = 164
    case appSwitch = 187
    case brightnessDown = 220
    case brightnessUp = 221
    case sleep = 223
    case wakeup = 224

    var label: String {
        switch self {
        case .home: return String(localized: "Home")
        case .back: return String(localized: "Back")
        case .dpadUp: return String(localized: "Up")
        case .dpadDown: return String(localized: "Down")
        case .dpadLeft: return String(localized: "Left")
        case .dpadRight: return String(localized: "Right")
        case .dpadCenter: return "OK"
        case .volumeUp: return "Vol +"
        case .volumeDown: return "Vol -"
        case .power: return String(localized: "Power")
        case .tab: return "Tab"
        case .enter: return "Enter"
        case .del: return String(localized: "Delete")
        case .menu: return String(localized: "Menu")
        case .mediaPlayPause: return String(localized: "Play/Pause")
        case .mediaNext: return String(localized: "Next")
        case .mediaPrevious: return String(localized: "Previous")
        case .escape: return "Esc"
        case .sysRq: return String(localized: "Screenshot")
        case .volumeMute: return String(localized: "Mute")
        case .appSwitch: return String(localized: "Recents")
        case .brightnessDown: return String(localized: "Brightness -")
        case .brightnessUp: return String(localized: "Brightness +")
        case .sleep: return String(localized: "Sleep")
        case .wakeup: return String(localized: "Wake")
        }
    }

    var symbol: String {
        switch self {
        case .home: return "house.fill"
        case .back: return "chevron.backward"
        case .dpadUp: return "chevron.up"
        case .dpadDown: return "chevron.down"
        case .dpadLeft: return "chevron.left"
        case .dpadRight: return "chevron.right"
        case .dpadCenter: return "circle.fill"
        case .volumeUp: return "speaker.wave.3.fill"
        case .volumeDown: return "speaker.wave.1.fill"
        case .power: return "power"
        case .tab: return "arrow.right.to.line"
        case .enter: return "return"
        case .del: return "delete.left"
        case .menu: return "line.3.horizontal"
        case .mediaPlayPause: return "playpause.fill"
        case .mediaNext: return "forward.end.fill"
        case .mediaPrevious: return "backward.end.fill"
        case .escape: return "escape"
        case .sysRq: return "camera.viewfinder"
        case .volumeMute: return "speaker.slash.fill"
        case .appSwitch: return "square.on.square"
        case .brightnessDown: return "sun.min.fill"
        case .brightnessUp: return "sun.max.fill"
        case .sleep: return "moon.fill"
        case .wakeup: return "sun.horizon.fill"
        }
    }
}

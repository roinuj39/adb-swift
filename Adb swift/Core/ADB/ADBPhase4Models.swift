import Foundation

// MARK: - Logcat Models

nonisolated enum LogcatSeverity: String, CaseIterable, Identifiable, Sendable {
    case verbose = "V"
    case debug = "D"
    case info = "I"
    case warning = "W"
    case error = "E"
    case fatal = "F"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .verbose: String(localized: "Verbose")
        case .debug: String(localized: "Debug")
        case .info: String(localized: "Info")
        case .warning: String(localized: "Warn")
        case .error: String(localized: "Error")
        case .fatal: String(localized: "Fatal")
        }
    }

    var rank: Int {
        switch self {
        case .verbose: return 0
        case .debug: return 1
        case .info: return 2
        case .warning: return 3
        case .error: return 4
        case .fatal: return 5
        }
    }
}

nonisolated struct ADBLogcatEntry: Identifiable, Hashable, Sendable {
    let id: Int
    let timestamp: String
    let pid: String
    let tid: String
    let severity: LogcatSeverity
    let tag: String
    let message: String

    /// Parses a line from `adb logcat -v threadtime`
    /// Example: `10-27 17:04:12.345  1234  5678 I ActivityManager: Start proc ...`
    static func parse(line: String, sequenceID: Int) -> ADBLogcatEntry? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("--------- beginning of") else { return nil }

        let tokens = trimmed.split(whereSeparator: { $0.isWhitespace })
        guard tokens.count >= 6 else {
            return ADBLogcatEntry(
                id: sequenceID,
                timestamp: "--:--:--",
                pid: "-",
                tid: "-",
                severity: .info,
                tag: "System",
                message: trimmed
            )
        }

        let datePart = String(tokens[0])
        let timePart = String(tokens[1])
        let pid = String(tokens[2])
        let tid = String(tokens[3])
        let levelChar = String(tokens[4])

        guard let severity = LogcatSeverity(rawValue: levelChar) else {
            return ADBLogcatEntry(
                id: sequenceID,
                timestamp: "--:--:--",
                pid: "-",
                tid: "-",
                severity: .info,
                tag: "Log",
                message: trimmed
            )
        }

        // Find where the level token is in the raw line so we preserve message spacing
        let afterTidPattern = " \(levelChar) "
        if let range = trimmed.range(of: afterTidPattern) {
            let remainder = String(trimmed[range.upperBound...])
            if let colonRange = remainder.range(of: ":") {
                let rawTag = String(remainder[..<colonRange.lowerBound]).trimmingCharacters(in: .whitespaces)
                var msg = String(remainder[colonRange.upperBound...])
                if msg.hasPrefix(" ") { msg.removeFirst() }
                return ADBLogcatEntry(
                    id: sequenceID,
                    timestamp: "\(datePart) \(timePart)",
                    pid: pid,
                    tid: tid,
                    severity: severity,
                    tag: rawTag.isEmpty ? "-" : rawTag,
                    message: msg
                )
            }
        }

        let tagToken = String(tokens[5]).replacingOccurrences(of: ":", with: "")
        let msg = tokens.dropFirst(6).joined(separator: " ")
        return ADBLogcatEntry(
            id: sequenceID,
            timestamp: "\(datePart) \(timePart)",
            pid: pid,
            tid: tid,
            severity: severity,
            tag: tagToken,
            message: msg
        )
    }
}

// MARK: - Process Monitor Models

nonisolated struct ADBProcessItem: Identifiable, Hashable, Sendable {
    let pid: Int
    let user: String
    let cpuPercent: Double
    let memPercent: Double
    let rssKB: Int64
    let name: String

    var id: Int { pid }

    var rssBytes: Int64 { rssKB * 1024 }

    /// Parses output of `ps -A -o PID,USER,%CPU,%MEM,RSS,ARGS`
    static func parsePSOutput(_ output: String) -> [ADBProcessItem] {
        var results: [ADBProcessItem] = []
        let lines = output.components(separatedBy: .newlines)

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let tokens = trimmed.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            guard tokens.count >= 6, let pid = Int(tokens[0]) else { continue }

            let user = tokens[1]
            let cpu = Double(tokens[2].replacingOccurrences(of: ",", with: ".")) ?? 0
            let mem = Double(tokens[3].replacingOccurrences(of: ",", with: ".")) ?? 0
            let rss = Int64(tokens[4]) ?? 0
            let name = tokens.dropFirst(5).joined(separator: " ")

            results.append(
                ADBProcessItem(
                    pid: pid,
                    user: user,
                    cpuPercent: cpu,
                    memPercent: mem,
                    rssKB: rss,
                    name: name
                )
            )
        }

        return results.sorted { $0.cpuPercent > $1.cpuPercent }
    }
}

// MARK: - Performance Monitor Models

nonisolated struct CPUTickSnapshot: Sendable, Equatable {
    let activeTicks: Int64
    let totalTicks: Int64

    func usagePercent(since previous: CPUTickSnapshot) -> Double {
        let deltaTotal = totalTicks - previous.totalTicks
        let deltaActive = activeTicks - previous.activeTicks
        guard deltaTotal > 0 else { return 0 }
        let ratio = Double(deltaActive) / Double(deltaTotal)
        return min(max(ratio * 100.0, 0.0), 100.0)
    }
}

nonisolated struct RawPerformanceSnapshot: Sendable {
    let cpuTicks: CPUTickSnapshot?
    let memoryTotalBytes: Int64
    let memoryUsedBytes: Int64
    let batteryTempCelsius: Double?
    let loadAverage: String

    var memoryUsagePercent: Double {
        guard memoryTotalBytes > 0 else { return 0 }
        return min(max((Double(memoryUsedBytes) / Double(memoryTotalBytes)) * 100.0, 0), 100)
    }

    static let shellCommand: String = """
    head -n 1 /proc/stat 2>/dev/null; \
    echo "---SECTION:MEM---"; \
    cat /proc/meminfo 2>/dev/null | head -n 6; \
    echo "---SECTION:LOAD---"; \
    cat /proc/loadavg 2>/dev/null; \
    echo "---SECTION:BAT---"; \
    dumpsys battery 2>/dev/null | grep temperature
    """

    static func parse(_ output: String) -> RawPerformanceSnapshot {
        let memParts = output.components(separatedBy: "---SECTION:MEM---")
        let statSection = memParts.first ?? ""
        let rest1 = memParts.count > 1 ? memParts[1] : ""

        let loadParts = rest1.components(separatedBy: "---SECTION:LOAD---")
        let memSection = loadParts.first ?? ""
        let rest2 = loadParts.count > 1 ? loadParts[1] : ""

        let batParts = rest2.components(separatedBy: "---SECTION:BAT---")
        let loadSection = batParts.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "-"
        let batSection = batParts.count > 1 ? batParts[1] : ""

        // Parse /proc/stat: cpu  user nice system idle iowait irq softirq steal
        var ticks: CPUTickSnapshot?
        let statTokens = statSection
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace })
            .compactMap { Int64($0) }

        if statTokens.count >= 4 {
            let idle = statTokens[3] + (statTokens.count > 4 ? statTokens[4] : 0)
            let total = statTokens.reduce(0, +)
            let active = total - idle
            ticks = CPUTickSnapshot(activeTicks: active, totalTicks: total)
        }

        // Parse /proc/meminfo
        var memTotalKB: Int64 = 0
        var memAvailableKB: Int64 = 0
        for line in memSection.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("MemTotal:") {
                memTotalKB = extractKB(from: trimmed)
            } else if trimmed.hasPrefix("MemAvailable:") {
                memAvailableKB = extractKB(from: trimmed)
            }
        }
        let totalBytes = memTotalKB * 1024
        let usedBytes = max(0, (memTotalKB - memAvailableKB) * 1024)

        // Parse battery temp
        var tempCelsius: Double?
        for line in batSection.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("temperature:") {
                let rawVal = trimmed.replacingOccurrences(of: "temperature:", with: "").trimmingCharacters(in: .whitespaces)
                if let tenths = Double(rawVal) {
                    tempCelsius = tenths / 10.0
                }
            }
        }

        let loadShort = loadSection.split(whereSeparator: { $0.isWhitespace }).prefix(3).joined(separator: "  ")

        return RawPerformanceSnapshot(
            cpuTicks: ticks,
            memoryTotalBytes: totalBytes,
            memoryUsedBytes: usedBytes,
            batteryTempCelsius: tempCelsius,
            loadAverage: loadShort.isEmpty ? "-" : loadShort
        )
    }

    private static func extractKB(from line: String) -> Int64 {
        let tokens = line.split(whereSeparator: { $0.isWhitespace })
        guard tokens.count >= 2, let val = Int64(tokens[1]) else { return 0 }
        return val
    }
}

nonisolated struct PerformanceDataPoint: Identifiable, Sendable {
    let id = UUID()
    let timestamp: Date
    let cpuPercent: Double
    let memoryPercent: Double
    let memoryUsedBytes: Int64
    let memoryTotalBytes: Int64
    let batteryTempCelsius: Double?
    let loadAverage: String
}

// MARK: - Interactive Shell Models

nonisolated struct ShellCommandRecord: Identifiable, Sendable {
    let id = UUID()
    let timestamp: Date
    let command: String
    let output: String
    let isError: Bool
}

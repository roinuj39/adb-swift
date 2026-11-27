import Foundation

nonisolated struct ADBDevice: Identifiable, Hashable, Sendable {
    enum State: String, Hashable, Sendable {
        case device
        case unauthorized
        case offline
        case bootloader
        case recovery
        case sideload
        case authorizing
        case connecting
        case unknown

        init(rawString: String) {
            self = State(rawValue: rawString.lowercased()) ?? .unknown
        }

        var displayTitle: String {
            switch self {
            case .device: return String(localized: "Connected")
            case .unauthorized: return String(localized: "Unauthorized (Accept USB Debugging)")
            case .offline: return String(localized: "Disconnected (Offline)")
            case .bootloader: return "Bootloader"
            case .recovery: return "Recovery"
            case .sideload: return "Sideload"
            case .authorizing: return String(localized: "Authorizing…")
            case .connecting: return String(localized: "Connecting…")
            case .unknown: return String(localized: "Unknown")
            }
        }

        var isReady: Bool {
            self == .device
        }
    }

    /// Serial number or IP:Port identifier
    let id: String
    let state: State
    let product: String?
    let model: String?
    let deviceCode: String?
    let transportID: String?
    let usbPort: String?

    var displayName: String {
        if let model, !model.isEmpty {
            return model.replacingOccurrences(of: "_", with: " ")
        }
        if let deviceCode, !deviceCode.isEmpty {
            return deviceCode
        }
        return id
    }

    var isWireless: Bool {
        id.contains(":") || id.contains("_adb-tls-connect")
    }

    var isEmulator: Bool {
        id.hasPrefix("emulator-")
    }

    var connectionBadgeText: String {
        if isEmulator { return "AVD" }
        if isWireless { return "Wi-Fi" }
        return "USB"
    }

    var systemIconName: String {
        if isEmulator { return "desktopcomputer.and.iphone" }
        if isWireless { return "wifi" }
        return "cable.connector"
    }

    /// Parses the output of `adb devices -l` into an array of `ADBDevice`.
    static func parseDevicesOutput(_ output: String) -> [ADBDevice] {
        var result: [ADBDevice] = []
        let lines = output.components(separatedBy: .newlines)

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("List of devices attached") || line.hasPrefix("*") {
                continue
            }

            let tokens = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            guard tokens.count >= 2 else { continue }

            let serial = tokens[0]
            let rawState = tokens[1]
            let state = State(rawString: rawState)

            var attributes: [String: String] = [:]
            for token in tokens.dropFirst(2) {
                let parts = token.split(separator: ":", maxSplits: 1).map(String.init)
                if parts.count == 2 {
                    attributes[parts[0]] = parts[1]
                }
            }

            let device = ADBDevice(
                id: serial,
                state: state,
                product: attributes["product"],
                model: attributes["model"],
                deviceCode: attributes["device"],
                transportID: attributes["transport_id"],
                usbPort: attributes["usb"]
            )
            result.append(device)
        }

        return result
    }
}

import Foundation

extension ADBClient {
    func fetchDeviceOverview(adbPath: String, deviceSerial: String) async throws -> DeviceOverviewInfo {
        let raw = try await runADB(
            adbPath: adbPath,
            arguments: ["shell", DeviceOverviewInfo.snapshotShellCommand],
            deviceSerial: deviceSerial
        )
        return DeviceOverviewInfo.parse(from: raw, fallbackSerial: deviceSerial)
    }

    func setRootMode(enabled: Bool, adbPath: String, deviceSerial: String) async throws -> String {
        let command = enabled ? "root" : "unroot"
        let out = try await runADB(adbPath: adbPath, arguments: [command], deviceSerial: deviceSerial)
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func listPortMappings(adbPath: String, deviceSerial: String) async throws -> [PortMappingRule] {
        async let forwardOut = try? runADB(
            adbPath: adbPath,
            arguments: ["forward", "--list"],
            deviceSerial: deviceSerial
        )
        async let reverseOut = try? runADB(
            adbPath: adbPath,
            arguments: ["reverse", "--list"],
            deviceSerial: deviceSerial
        )

        let fText = await forwardOut ?? ""
        let rText = await reverseOut ?? ""

        let forwards = PortMappingRule.parseListOutput(fText, direction: .forward, filterSerial: deviceSerial)
        let reverses = PortMappingRule.parseListOutput(rText, direction: .reverse, filterSerial: deviceSerial)
        return forwards + reverses
    }

    func addPortMapping(
        direction: PortMappingRule.Direction,
        localSpec: String,
        remoteSpec: String,
        adbPath: String,
        deviceSerial: String
    ) async throws {
        _ = try await runADB(
            adbPath: adbPath,
            arguments: [direction.rawValue, localSpec, remoteSpec],
            deviceSerial: deviceSerial
        )
    }

    func removePortMapping(
        rule: PortMappingRule,
        adbPath: String,
        deviceSerial: String
    ) async throws {
        _ = try await runADB(
            adbPath: adbPath,
            arguments: [rule.direction.rawValue, "--remove", rule.localSpec],
            deviceSerial: deviceSerial
        )
    }

    func removeAllPortMappings(
        direction: PortMappingRule.Direction,
        adbPath: String,
        deviceSerial: String
    ) async throws {
        _ = try await runADB(
            adbPath: adbPath,
            arguments: [direction.rawValue, "--remove-all"],
            deviceSerial: deviceSerial
        )
    }

    func sendKeyEvent(_ key: AndroidKeyEvent, adbPath: String, deviceSerial: String) async throws {
        _ = try await runADB(
            adbPath: adbPath,
            arguments: ["shell", "input", "keyevent", "\(key.rawValue)"],
            deviceSerial: deviceSerial
        )
    }

    func sendInputText(_ text: String, adbPath: String, deviceSerial: String) async throws {
        let escaped = text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "'", with: "\\'")
            .replacingOccurrences(of: " ", with: "%s")
        _ = try await runADB(
            adbPath: adbPath,
            arguments: ["shell", "input", "text", "\"\(escaped)\""],
            deviceSerial: deviceSerial
        )
    }

    func setStatusBarExpanded(_ action: String, adbPath: String, deviceSerial: String) async throws {
        _ = try await runADB(
            adbPath: adbPath,
            arguments: ["shell", "cmd", "statusbar", action],
            deviceSerial: deviceSerial
        )
    }

    func rebootDevice(mode: String?, adbPath: String, deviceSerial: String) async throws {
        var args = ["reboot"]
        if let mode, !mode.isEmpty {
            args.append(mode)
        }
        _ = try await runADB(adbPath: adbPath, arguments: args, deviceSerial: deviceSerial)
    }

    func captureScreenshotPNG(adbPath: String, deviceSerial: String) async throws -> Data {
        try await runADBData(
            adbPath: adbPath,
            arguments: ["exec-out", "screencap", "-p"],
            deviceSerial: deviceSerial
        )
    }
}

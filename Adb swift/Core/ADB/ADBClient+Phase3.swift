import Foundation

extension ADBClient {
    // MARK: - File Explorer Operations

    func listFiles(at path: String, adbPath: String, deviceSerial: String) async throws -> [ADBFileItem] {
        // Ensure trailing slash so symlinked directories like `/sdcard` or `/etc` list their contents
        // instead of returning the symlink entry itself.
        let cleanPath = path.trimmingCharacters(in: .whitespacesAndNewlines)
        let dirPath = cleanPath.hasSuffix("/") ? cleanPath : "\(cleanPath)/"
        let raw = try await runADB(
            adbPath: adbPath,
            arguments: ["shell", "ls -la \(Self.shellQuoted(dirPath)) 2>/dev/null; true"],
            deviceSerial: deviceSerial
        )
        return ADBFileItem.parseListOutput(raw, parentDirectory: cleanPath.isEmpty ? "/" : cleanPath)
    }

    func createDirectory(at path: String, adbPath: String, deviceSerial: String) async throws {
        _ = try await runADB(
            adbPath: adbPath,
            arguments: ["shell", "mkdir -p \(Self.shellQuoted(path))"],
            deviceSerial: deviceSerial
        )
    }

    func deleteFileOrDirectory(at path: String, adbPath: String, deviceSerial: String) async throws {
        _ = try await runADB(
            adbPath: adbPath,
            arguments: ["shell", "rm -rf \(Self.shellQuoted(path))"],
            deviceSerial: deviceSerial
        )
    }

    func renameFileOrDirectory(from oldPath: String, to newPath: String, adbPath: String, deviceSerial: String) async throws {
        _ = try await runADB(
            adbPath: adbPath,
            arguments: ["shell", "mv \(Self.shellQuoted(oldPath)) \(Self.shellQuoted(newPath))"],
            deviceSerial: deviceSerial
        )
    }

    func pushFile(localURL: URL, remoteDestination: String, adbPath: String, deviceSerial: String) async throws {
        _ = try await runADB(
            adbPath: adbPath,
            arguments: ["push", localURL.path, remoteDestination],
            deviceSerial: deviceSerial
        )
    }

    func pullFile(remoteSource: String, localDestinationURL: URL, adbPath: String, deviceSerial: String) async throws {
        _ = try await runADB(
            adbPath: adbPath,
            arguments: ["pull", remoteSource, localDestinationURL.path],
            deviceSerial: deviceSerial
        )
    }

    func readFileSnippet(at remotePath: String, maxBytes: Int = 100_000, adbPath: String, deviceSerial: String) async throws -> String {
        let rawData = try await runADBData(
            adbPath: adbPath,
            arguments: ["shell", "head -c \(maxBytes) \(Self.shellQuoted(remotePath))"],
            deviceSerial: deviceSerial
        )
        return String(decoding: rawData, as: UTF8.self)
    }

    func readImageFile(at remotePath: String, adbPath: String, deviceSerial: String) async throws -> Data {
        try await runADBData(
            adbPath: adbPath,
            arguments: ["exec-out", "cat \(Self.shellQuoted(remotePath))"],
            deviceSerial: deviceSerial
        )
    }

    // MARK: - Application Manager Operations

    /// Lists packages; when `includeSystem` is true, user apps are still flagged correctly by
    /// diffing against the third-party list, so the UI can tell them apart.
    func listInstalledPackages(includeSystem: Bool, adbPath: String, deviceSerial: String) async throws -> [ADBAppPackage] {
        let thirdPartyRaw = try await runADB(
            adbPath: adbPath,
            arguments: ["shell", "pm", "list", "packages", "-f", "-u", "-3"],
            deviceSerial: deviceSerial
        )
        let userPackages = ADBAppPackage.parseListOutput(thirdPartyRaw, isSystem: false)
        guard includeSystem else { return userPackages }

        let allRaw = try await runADB(
            adbPath: adbPath,
            arguments: ["shell", "pm", "list", "packages", "-f", "-u"],
            deviceSerial: deviceSerial
        )
        let userNames = Set(userPackages.map(\.packageName))
        return ADBAppPackage.parseListOutput(allRaw, isSystem: true).map { package in
            guard userNames.contains(package.packageName) else { return package }
            return ADBAppPackage(packageName: package.packageName, isSystemApp: false, isEnabled: package.isEnabled, apkPath: package.apkPath)
        }
    }

    func fetchPackageDetails(packageName: String, apkPath: String?, adbPath: String, deviceSerial: String) async throws -> ADBPackageDetails {
        let raw = try await runADB(
            adbPath: adbPath,
            arguments: ["shell", "dumpsys", "package", packageName],
            deviceSerial: deviceSerial
        )
        return ADBPackageDetails.parse(from: raw, packageName: packageName, apkPath: apkPath)
    }

    func installAPK(localURL: URL, reinstall: Bool = true, adbPath: String, deviceSerial: String) async throws -> String {
        var args = ["install"]
        if reinstall {
            args.append("-r")
        }
        args.append(localURL.path)
        return try await runADB(adbPath: adbPath, arguments: args, deviceSerial: deviceSerial)
    }

    func uninstallPackage(packageName: String, keepData: Bool = false, adbPath: String, deviceSerial: String) async throws -> String {
        var args = ["uninstall"]
        if keepData {
            args.append("-k")
        }
        args.append(packageName)
        return try await runADB(adbPath: adbPath, arguments: args, deviceSerial: deviceSerial)
    }

    func launchApp(packageName: String, adbPath: String, deviceSerial: String) async throws {
        // Use monkey to launch the main activity reliably without needing exact activity class name
        _ = try await runADB(
            adbPath: adbPath,
            arguments: ["shell", "monkey", "-p", packageName, "-c", "android.intent.category.LAUNCHER", "1"],
            deviceSerial: deviceSerial
        )
    }

    func forceStopApp(packageName: String, adbPath: String, deviceSerial: String) async throws {
        _ = try await runADB(
            adbPath: adbPath,
            arguments: ["shell", "am", "force-stop", packageName],
            deviceSerial: deviceSerial
        )
    }

    func clearAppData(packageName: String, adbPath: String, deviceSerial: String) async throws -> String {
        try await runADB(
            adbPath: adbPath,
            arguments: ["shell", "pm", "clear", packageName],
            deviceSerial: deviceSerial
        )
    }

    func setPackageEnabled(packageName: String, enabled: Bool, adbPath: String, deviceSerial: String) async throws -> String {
        let action = enabled ? "enable" : "disable-user"
        return try await runADB(
            adbPath: adbPath,
            arguments: ["shell", "pm", action, packageName],
            deviceSerial: deviceSerial
        )
    }
}

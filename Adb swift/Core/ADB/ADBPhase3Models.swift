import Foundation

// MARK: - File Explorer Models

nonisolated struct ADBFileItem: Identifiable, Hashable, Sendable {
    let path: String
    let name: String
    let isDirectory: Bool
    let isSymlink: Bool
    let linkTarget: String?
    let sizeBytes: Int64
    let permissions: String
    let owner: String
    let group: String
    let modificationDate: String

    var id: String { path }

    var systemIconName: String {
        if isDirectory { return "folder.fill" }
        if isSymlink { return "arrow.uturn.right.square.fill" }
        let ext = (name as NSString).pathExtension.lowercased()
        switch ext {
        case "apk": return "cube.box.fill"
        case "png", "jpg", "jpeg", "webp", "gif", "svg": return "photo"
        case "mp4", "mkv", "webm", "avi", "mov": return "film"
        case "mp3", "aac", "wav", "flac", "ogg": return "waveform"
        case "txt", "log", "md", "json", "xml", "prop", "rc", "sh", "yaml", "yml": return "doc.text"
        case "zip", "tar", "gz", "tgz", "rar", "7z": return "doc.zipper"
        case "db", "sqlite": return "cylinder.split.1x2"
        default: return "doc"
        }
    }

    var isPreviewableText: Bool {
        guard !isDirectory else { return false }
        let ext = (name as NSString).pathExtension.lowercased()
        let previewableExtensions: Set<String> = [
            "txt", "log", "json", "xml", "prop", "rc", "sh", "md", "yaml", "yml", "conf", "cfg", "ini"
        ]
        return previewableExtensions.contains(ext) || ext.isEmpty
    }

    var isPreviewableImage: Bool {
        guard !isDirectory else { return false }
        let ext = (name as NSString).pathExtension.lowercased()
        return ["png", "jpg", "jpeg", "webp", "gif"].contains(ext)
    }

    /// Parses the output of `adb shell ls -la <path>`
    static func parseListOutput(_ output: String, parentDirectory: String) -> [ADBFileItem] {
        var items: [ADBFileItem] = []
        let lines = output.components(separatedBy: .newlines)

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("total ") else { continue }

            // Regex or token parse: permissions links? owner group size date time name (-> target)?
            // Typical toybox / toolbox `ls -la`:
            // drwxrwx--x  4 root   everybody 4096 2026-10-27 15:20 sdcard
            // lrwxrwxrwx  1 root   root        21 2026-10-27 15:20 etc -> /system/etc
            let tokens = trimmed.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            guard tokens.count >= 7 else { continue }

            let permissions = tokens[0]
            guard permissions.count >= 10 else { continue }

            let isDir = permissions.hasPrefix("d")
            let isLink = permissions.hasPrefix("l")

            // Identify date token (e.g. 2026-10-27)
            var dateIndex: Int?
            for i in 1..<tokens.count {
                if tokens[i].contains("-") && tokens[i].count == 10 {
                    dateIndex = i
                    break
                }
            }

            guard let dIndex = dateIndex, dIndex >= 3, dIndex + 1 < tokens.count else {
                continue
            }

            let size = Int64(tokens[dIndex - 1]) ?? 0
            let owner = tokens[dIndex - 3]
            let group = tokens[dIndex - 2]
            let modDate = "\(tokens[dIndex]) \(tokens[dIndex + 1])"

            let nameTokens = Array(tokens.dropFirst(dIndex + 2))
            let fullTargetString = nameTokens.joined(separator: " ")
            let parts = fullTargetString.components(separatedBy: " -> ")
            let name = parts[0]
            let target = parts.count > 1 ? parts[1] : nil

            // Ignore current and parent folder references
            guard name != "." && name != ".." else { continue }

            let normalizedParent = parentDirectory.hasSuffix("/") ? String(parentDirectory.dropLast()) : parentDirectory
            let fullPath = normalizedParent.isEmpty ? "/\(name)" : "\(normalizedParent)/\(name)"

            items.append(
                ADBFileItem(
                    path: fullPath,
                    name: name,
                    isDirectory: isDir,
                    isSymlink: isLink,
                    linkTarget: target,
                    sizeBytes: size,
                    permissions: permissions,
                    owner: owner,
                    group: group,
                    modificationDate: modDate
                )
            )
        }

        return items.sorted {
            if $0.isDirectory != $1.isDirectory {
                return $0.isDirectory && !$1.isDirectory
            }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
}

// MARK: - Application Manager Models

nonisolated struct ADBAppPackage: Identifiable, Hashable, Sendable {
    let packageName: String
    let isSystemApp: Bool
    let isEnabled: Bool
    let apkPath: String?

    var id: String { packageName }

    var displayName: String {
        // Fallback display name from package (e.g., com.android.settings -> Settings)
        let components = packageName.components(separatedBy: ".")
        if let last = components.last, last.count > 2 {
            return last.capitalized
        }
        return packageName
    }

    /// Parses output of `adb shell pm list packages -f -u` or `-3` (third party)
    static func parseListOutput(_ output: String, isSystem: Bool) -> [ADBAppPackage] {
        var result: [ADBAppPackage] = []
        let lines = output.components(separatedBy: .newlines)

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("package:") else { continue }

            let payload = String(trimmed.dropFirst("package:".count))
            // Format can be `/data/app/.../base.apk=com.example.app` or simply `com.example.app`
            let parts = payload.components(separatedBy: "=")
            let pkgName: String
            let apkPath: String?

            if parts.count >= 2 {
                apkPath = parts.dropLast().joined(separator: "=")
                pkgName = parts.last?.trimmingCharacters(in: .whitespaces) ?? ""
            } else {
                apkPath = nil
                pkgName = payload.trimmingCharacters(in: .whitespaces)
            }

            guard !pkgName.isEmpty else { continue }

            result.append(
                ADBAppPackage(
                    packageName: pkgName,
                    isSystemApp: isSystem,
                    isEnabled: true,
                    apkPath: apkPath
                )
            )
        }

        return result
    }
}

nonisolated struct ADBPackageDetails: Sendable {
    let packageName: String
    let versionName: String?
    let versionCode: String?
    let minSdk: String?
    let targetSdk: String?
    let firstInstallTime: String?
    let lastUpdateTime: String?
    let dataDir: String?
    let apkPath: String?
    let isEnabled: Bool
    let requestedPermissionsCount: Int

    static func parse(from rawDumpsys: String, packageName: String, apkPath: String?) -> ADBPackageDetails {
        var vName: String?
        var vCode: String?
        var minSdk: String?
        var targetSdk: String?
        var firstInstall: String?
        var lastUpdate: String?
        var dataDir: String?
        var enabled = true
        var permCount = 0

        for line in rawDumpsys.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("versionName=") {
                vName = String(trimmed.dropFirst("versionName=".count))
            } else if trimmed.hasPrefix("versionCode=") {
                let codePart = String(trimmed.dropFirst("versionCode=".count))
                vCode = codePart.components(separatedBy: " ").first
            } else if trimmed.hasPrefix("minSdk=") {
                minSdk = String(trimmed.dropFirst("minSdk=".count))
            } else if trimmed.hasPrefix("targetSdk=") {
                targetSdk = String(trimmed.dropFirst("targetSdk=".count))
            } else if trimmed.hasPrefix("firstInstallTime=") {
                firstInstall = String(trimmed.dropFirst("firstInstallTime=".count))
            } else if trimmed.hasPrefix("lastUpdateTime=") {
                lastUpdate = String(trimmed.dropFirst("lastUpdateTime=".count))
            } else if trimmed.hasPrefix("dataDir=") {
                dataDir = String(trimmed.dropFirst("dataDir=".count))
            } else if trimmed.contains("enabled=") {
                if trimmed.contains("enabled=2") || trimmed.contains("enabled=3") {
                    enabled = false
                }
            } else if trimmed.hasPrefix("android.permission.") {
                permCount += 1
            }
        }

        return ADBPackageDetails(
            packageName: packageName,
            versionName: vName,
            versionCode: vCode,
            minSdk: minSdk,
            targetSdk: targetSdk,
            firstInstallTime: firstInstall,
            lastUpdateTime: lastUpdate,
            dataDir: dataDir,
            apkPath: apkPath,
            isEnabled: enabled,
            requestedPermissionsCount: permCount
        )
    }
}

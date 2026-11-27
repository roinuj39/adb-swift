import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ApplicationsPanelView: View {
    @Bindable var workspace: ADBWorkspaceState
    let device: ADBDevice

    enum DisplayMode: String, CaseIterable, Identifiable {
        case list
        case grid
        var id: String { rawValue }
    }

    enum FilterScope: String, CaseIterable, Identifiable {
        case user
        case all
        var id: String { rawValue }

        var title: String {
            switch self {
            case .user: String(localized: "User")
            case .all: String(localized: "All (System)")
            }
        }
    }

    /// Destructive actions wait for confirmation; the dialog is driven by this value.
    private enum PendingAction: Identifiable {
        case uninstall(ADBAppPackage)
        case clearData(ADBAppPackage)

        var id: String {
            switch self {
            case .uninstall(let package): "uninstall:\(package.id)"
            case .clearData(let package): "clear:\(package.id)"
            }
        }

        var package: ADBAppPackage {
            switch self {
            case .uninstall(let package), .clearData(let package): package
            }
        }
    }

    @State private var displayMode: DisplayMode = .list
    @State private var filterScope: FilterScope = .user
    @State private var searchText: String = ""
    @State private var packages: [ADBAppPackage] = []
    @State private var selectedPackageID: ADBAppPackage.ID?
    @State private var selectedDetails: ADBPackageDetails?

    @State private var isLoading: Bool = false
    @State private var isPerformingAction: Bool = false
    @State private var actionBanner: String?
    @State private var errorMessage: String?
    @State private var isTargetedForAPKDrop: Bool = false
    @State private var pendingAction: PendingAction?

    private var selectedPackage: ADBAppPackage? {
        packages.first(where: { $0.id == selectedPackageID })
    }

    private var filteredPackages: [ADBAppPackage] {
        if searchText.isEmpty {
            return packages
        }
        return packages.filter {
            $0.packageName.localizedCaseInsensitiveContains(searchText) ||
            $0.displayName.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            topControlBar
            Divider()

            if let actionBanner {
                InlineBanner(kind: isPerformingAction ? .progress : .success, text: actionBanner, onDismiss: { self.actionBanner = nil })
            }
            if let errorMessage {
                InlineBanner(kind: .error, text: errorMessage, onDismiss: { self.errorMessage = nil })
            }

            HSplitView {
                contentArea
                    .frame(minWidth: 440)

                if let pkg = selectedPackage {
                    packageInspector(pkg: pkg)
                        .frame(minWidth: 280, maxWidth: 380)
                }
            }
        }
        .animation(.default, value: actionBanner == nil)
        .animation(.default, value: errorMessage == nil)
        .task(id: "\(device.id):\(filterScope.rawValue)") {
            await loadPackages()
        }
        .onChange(of: selectedPackageID) { _, newID in
            guard let newID, let pkg = packages.first(where: { $0.id == newID }) else {
                selectedDetails = nil
                return
            }
            selectedDetails = nil
            Task { await loadPackageDetails(pkg: pkg) }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let apks = urls.filter(QuickActions.isAPK)
            guard !apks.isEmpty else { return false }
            Task {
                for apk in apks { await installAPK(url: apk) }
            }
            return true
        } isTargeted: { isTargetedForAPKDrop = $0 }
        .confirmationDialog(confirmationTitle, item: $pendingAction, titleVisibility: .visible) { action in
            switch action {
            case .uninstall(let package):
                Button("Uninstall \(package.displayName)", role: .destructive) {
                    Task { await uninstall(package) }
                }
            case .clearData(let package):
                Button("Clear Data of \(package.displayName)", role: .destructive) {
                    Task { await clearData(package) }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { action in
            switch action {
            case .uninstall(let package):
                Text("\(package.packageName) and all of its data will be removed from \(device.displayName).")
            case .clearData(let package):
                Text("All settings, accounts and files stored by \(package.packageName) will be erased. The app stays installed.")
            }
        }
    }

    private var confirmationTitle: LocalizedStringKey {
        switch pendingAction {
        case .uninstall: "Uninstall App?"
        case .clearData: "Clear App Data?"
        case nil: ""
        }
    }

    // MARK: - Top Control Bar

    private var topControlBar: some View {
        HStack(spacing: 12) {
            Picker("Filter", selection: $filterScope) {
                ForEach(FilterScope.allCases) { scope in
                    Text(scope.title).tag(scope)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            Picker("View", selection: $displayMode) {
                Label("List", systemImage: "list.bullet").tag(DisplayMode.list)
                Label("Grid", systemImage: "square.grid.2x2").tag(DisplayMode.grid)
            }
            .pickerStyle(.segmented)
            .labelStyle(.iconOnly)
            .labelsHidden()
            .fixedSize()

            Divider()
                .frame(height: 18)

            Button {
                promptInstallAPK()
            } label: {
                Label("Install APK…", systemImage: "plus.app")
            }
            .buttonStyle(.borderedProminent)
            .help("Install an .apk file from your Mac (or drag it into the window)")
            .disabled(isPerformingAction)

            Spacer()

            Text("\(filteredPackages.count) apps")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)

            TextField("Search apps or packages", text: $searchText)
                .textFieldStyle(.roundedBorder)
                .frame(width: 190)

            Button {
                Task { await loadPackages() }
            } label: {
                Label("Refresh app list", systemImage: "arrow.clockwise")
                    .labelStyle(.iconOnly)
            }
            .help("Refresh app list")
            .disabled(isLoading || isPerformingAction)
        }
        .panelBar()
    }

    // MARK: - Content Area (List vs Grid)

    @ViewBuilder
    private var contentArea: some View {
        if isLoading {
            VStack(spacing: 10) {
                ProgressView()
                Text("Fetching package list…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if filteredPackages.isEmpty {
            ContentUnavailableView(
                "No Apps",
                systemImage: "square.grid.2x2",
                description: Text(searchText.isEmpty ? String(localized: "No installed packages found.") : String(localized: "No packages match '\(searchText)'."))
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if displayMode == .list {
            listView
        } else {
            gridView
        }
    }

    private var listView: some View {
        Table(filteredPackages, selection: $selectedPackageID) {
            TableColumn("Application") { pkg in
                HStack(spacing: 10) {
                    Image(systemName: pkg.isSystemApp ? "gearshape.2.fill" : "app.fill")
                        .foregroundStyle(pkg.isSystemApp ? Color.secondary : Color.accentColor)
                        .frame(width: 18)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(pkg.displayName)
                            .font(.body.weight(.medium))
                        Text(pkg.packageName)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
            }

            TableColumn("Type") { pkg in
                Text(pkg.isSystemApp ? String(localized: "System") : String(localized: "User"))
                    .font(.caption)
                    .foregroundStyle(pkg.isSystemApp ? .secondary : .primary)
            }
            .width(min: 70, ideal: 85, max: 100)

            TableColumn("APK Path") { pkg in
                Text(pkg.apkPath ?? "--")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .contextMenu(forSelectionType: ADBAppPackage.ID.self) { selectedIDs in
            if let firstID = selectedIDs.first, let pkg = packages.first(where: { $0.id == firstID }) {
                Button("Launch App") { Task { await launch(pkg) } }
                Button("Force Stop") { Task { await forceStop(pkg) } }
                Divider()
                Button("Export APK to Mac…") { promptExportAPK(pkg) }
                Button("Clear App Data…") { pendingAction = .clearData(pkg) }
                Divider()
                Button("Copy Package Name") { Pasteboard.copy(pkg.packageName) }
                Button("Uninstall…", role: .destructive) { pendingAction = .uninstall(pkg) }
            }
        } primaryAction: { selectedIDs in
            if let firstID = selectedIDs.first, let pkg = packages.first(where: { $0.id == firstID }) {
                Task { await launch(pkg) }
            }
        }
        .overlay { dropZoneOverlay }
    }

    private var gridView: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140, maximum: 180), spacing: 14)], spacing: 14) {
                ForEach(filteredPackages) { pkg in
                    packageGridItem(pkg: pkg)
                }
            }
            .padding(16)
        }
        .overlay { dropZoneOverlay }
    }

    private func packageGridItem(pkg: ADBAppPackage) -> some View {
        let isSelected = selectedPackageID == pkg.id

        return Button {
            selectedPackageID = pkg.id
        } label: {
            VStack(spacing: 8) {
                Image(systemName: pkg.isSystemApp ? "gearshape.2.fill" : "app.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(pkg.isSystemApp ? Color.secondary : Color.accentColor)

                Text(pkg.displayName)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)

                Text(pkg.packageName)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 120)
            .background(
                isSelected ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.06),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: 2)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .contextMenu {
            Button("Launch App") { Task { await launch(pkg) } }
            Button("Force Stop") { Task { await forceStop(pkg) } }
            Divider()
            Button("Copy Package Name") { Pasteboard.copy(pkg.packageName) }
            Button("Uninstall…", role: .destructive) { pendingAction = .uninstall(pkg) }
        }
    }

    private var dropZoneOverlay: some View {
        Group {
            if isTargetedForAPKDrop {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color.accentColor, lineWidth: 3)
                    .background(Color.accentColor.opacity(0.08))
                    .overlay {
                        Label("Drop an .apk file to install it on the device", systemImage: "arrow.down.app.fill")
                            .font(.title2.bold())
                            .padding()
                            .glassEffect(.regular, in: .rect(cornerRadius: 12))
                    }
                    .allowsHitTesting(false)
            }
        }
    }

    // MARK: - Package Inspector Sidebar

    private func packageInspector(pkg: ADBAppPackage) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: pkg.isSystemApp ? "gearshape.2.fill" : "app.fill")
                    .font(.system(size: 36))
                    .foregroundStyle(pkg.isSystemApp ? Color.secondary : Color.accentColor)

                VStack(alignment: .leading, spacing: 2) {
                    Text(pkg.displayName)
                        .font(.headline)
                        .lineLimit(2)
                    HStack(spacing: 6) {
                        Text(pkg.isSystemApp ? String(localized: "System App") : String(localized: "User App"))
                        if let details = selectedDetails, !details.isEnabled {
                            Text("Disabled")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(.orange.opacity(0.2), in: Capsule())
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                LabeledContent("Package", value: pkg.packageName)
                    .contextMenu { Button("Copy") { Pasteboard.copy(pkg.packageName) } }

                if let details = selectedDetails {
                    if let vName = details.versionName {
                        LabeledContent("Version", value: "\(vName) (\(details.versionCode ?? "-"))")
                    }
                    if let targetSdk = details.targetSdk {
                        LabeledContent("Target SDK", value: "API \(targetSdk)")
                    }
                    if let minSdk = details.minSdk {
                        LabeledContent("Min SDK", value: "API \(minSdk)")
                    }
                    if let install = details.firstInstallTime {
                        LabeledContent("Installed", value: install)
                    }
                    if let update = details.lastUpdateTime {
                        LabeledContent("Updated", value: update)
                    }
                    LabeledContent("Permissions", value: String(localized: "\(details.requestedPermissionsCount) requested"))
                    if let dataDir = details.dataDir {
                        LabeledContent("Data Path", value: dataDir)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                } else {
                    ProgressView()
                        .controlSize(.small)
                        .padding(.vertical, 4)
                }
            }
            .font(.caption)
            .textSelection(.enabled)

            Divider()

            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Button {
                        Task { await launch(pkg) }
                    } label: {
                        Label("Start", systemImage: "play.fill")
                            .frame(maxWidth: .infinity)
                    }

                    Button {
                        Task { await forceStop(pkg) }
                    } label: {
                        Label("Stop", systemImage: "stop.fill")
                            .frame(maxWidth: .infinity)
                    }
                }

                Button {
                    promptExportAPK(pkg)
                } label: {
                    Label("Export APK to Mac…", systemImage: "square.and.arrow.down")
                        .frame(maxWidth: .infinity)
                }

                Button {
                    pendingAction = .clearData(pkg)
                } label: {
                    Label("Clear App Data…", systemImage: "eraser")
                        .frame(maxWidth: .infinity)
                }

                if let details = selectedDetails {
                    Button {
                        Task { await toggleEnable(pkg: pkg, currentlyEnabled: details.isEnabled) }
                    } label: {
                        Label(details.isEnabled ? String(localized: "Disable App") : String(localized: "Enable App"), systemImage: details.isEnabled ? "eye.slash" : "eye")
                            .frame(maxWidth: .infinity)
                    }
                }

                Button(role: .destructive) {
                    pendingAction = .uninstall(pkg)
                } label: {
                    Label("Uninstall App…", systemImage: "trash")
                        .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(isPerformingAction)

            Spacer()
        }
        .padding(14)
        .background(.background)
    }

    // MARK: - Actions

    private func loadPackages() async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            packages = try await workspace.client.listInstalledPackages(
                includeSystem: filterScope == .all,
                adbPath: adbPath,
                deviceSerial: device.id
            )
        } catch is CancellationError {
            // Superseded by a newer load; not an error.
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadPackageDetails(pkg: ADBAppPackage) async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        do {
            let details = try await workspace.client.fetchPackageDetails(
                packageName: pkg.packageName,
                apkPath: pkg.apkPath,
                adbPath: adbPath,
                deviceSerial: device.id
            )
            // The selection may have moved on while dumpsys was running.
            guard selectedPackageID == pkg.id else { return }
            selectedDetails = details
        } catch {
            // Keep existing or nil on dumpsys failure
        }
    }

    private func perform(_ work: () async throws -> String) async {
        isPerformingAction = true
        defer { isPerformingAction = false }
        do {
            actionBanner = try await work()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func launch(_ pkg: ADBAppPackage) async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        await perform {
            try await workspace.client.launchApp(packageName: pkg.packageName, adbPath: adbPath, deviceSerial: device.id)
            return String(localized: "\(pkg.displayName) launched.")
        }
    }

    private func forceStop(_ pkg: ADBAppPackage) async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        await perform {
            try await workspace.client.forceStopApp(packageName: pkg.packageName, adbPath: adbPath, deviceSerial: device.id)
            return String(localized: "\(pkg.displayName) was stopped.")
        }
    }

    private func clearData(_ pkg: ADBAppPackage) async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        await perform {
            let out = try await workspace.client.clearAppData(packageName: pkg.packageName, adbPath: adbPath, deviceSerial: device.id)
            return String(localized: "Data cleared: \(out.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
    }

    private func toggleEnable(pkg: ADBAppPackage, currentlyEnabled: Bool) async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        await perform {
            _ = try await workspace.client.setPackageEnabled(
                packageName: pkg.packageName,
                enabled: !currentlyEnabled,
                adbPath: adbPath,
                deviceSerial: device.id
            )
            await loadPackageDetails(pkg: pkg)
            return currentlyEnabled ? String(localized: "App disabled.") : String(localized: "App enabled.")
        }
    }

    private func uninstall(_ pkg: ADBAppPackage) async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        await perform {
            let out = try await workspace.client.uninstallPackage(packageName: pkg.packageName, keepData: false, adbPath: adbPath, deviceSerial: device.id)
            selectedPackageID = nil
            selectedDetails = nil
            await loadPackages()
            return String(localized: "Uninstall result: \(out.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
    }

    private func promptInstallAPK() {
        let openPanel = NSOpenPanel()
        openPanel.allowedContentTypes = [UTType(filenameExtension: "apk") ?? .data]
        openPanel.allowsMultipleSelection = true
        openPanel.canChooseDirectories = false

        openPanel.begin { response in
            guard response == .OK, !openPanel.urls.isEmpty else { return }
            Task {
                for url in openPanel.urls { await installAPK(url: url) }
            }
        }
    }

    private func installAPK(url: URL) async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        actionBanner = String(localized: "Installing \(url.lastPathComponent)…")
        await perform {
            let result = try await workspace.client.installAPK(
                localURL: url,
                reinstall: true,
                adbPath: adbPath,
                deviceSerial: device.id
            )
            await loadPackages()
            return String(localized: "Installation complete: \(result.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
    }

    private func promptExportAPK(_ pkg: ADBAppPackage) {
        guard let remoteAPK = pkg.apkPath else {
            errorMessage = String(localized: "Could not locate the APK file path on the device.")
            return
        }

        let savePanel = NSSavePanel()
        savePanel.nameFieldStringValue = "\(pkg.packageName).apk"

        savePanel.begin { response in
            guard response == .OK, let localDestinationURL = savePanel.url else { return }
            Task { await exportAPK(remotePath: remoteAPK, to: localDestinationURL) }
        }
    }

    private func exportAPK(remotePath: String, to localURL: URL) async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        actionBanner = String(localized: "Downloading APK to Mac…")
        await perform {
            try await workspace.client.pullFile(
                remoteSource: remotePath,
                localDestinationURL: localURL,
                adbPath: adbPath,
                deviceSerial: device.id
            )
            NSWorkspace.shared.activateFileViewerSelecting([localURL])
            return String(localized: "APK saved to \(localURL.lastPathComponent)")
        }
    }
}

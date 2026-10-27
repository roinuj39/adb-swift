import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ApplicationsPanelView: View {
    @Bindable var workspace: ADBWorkspaceState
    let device: ADBDevice

    enum DisplayMode: String, CaseIterable, Identifiable {
        case list = "Lista"
        case grid = "Cuadrícula"
        var id: String { rawValue }
    }

    enum FilterScope: String, CaseIterable, Identifiable {
        case user = "Usuario"
        case all = "Todas (Sistema)"
        var id: String { rawValue }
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

    var selectedPackage: ADBAppPackage? {
        packages.first(where: { $0.id == selectedPackageID })
    }

    var filteredPackages: [ADBAppPackage] {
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
                bannerView(text: actionBanner, isError: false)
                Divider()
            }
            if let errorMessage {
                bannerView(text: errorMessage, isError: true)
                Divider()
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
        .task(id: "\(device.id):\(filterScope.rawValue)") {
            await loadPackages()
        }
        .onChange(of: selectedPackageID) { _, newID in
            guard let newID, let pkg = packages.first(where: { $0.id == newID }) else {
                selectedDetails = nil
                return
            }
            Task { await loadPackageDetails(pkg: pkg) }
        }
        .onDrop(of: [.fileURL], isTargeted: $isTargetedForAPKDrop) { providers in
            handleDropAPKs(providers)
            return true
        }
    }

    // MARK: - Top Control Bar

    private var topControlBar: some View {
        HStack(spacing: 12) {
            Picker("Filtro", selection: $filterScope) {
                ForEach(FilterScope.allCases) { scope in
                    Text(scope.rawValue).tag(scope)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            Picker("Vista", selection: $displayMode) {
                Image(systemName: "list.bullet").tag(DisplayMode.list)
                Image(systemName: "square.grid.2x2").tag(DisplayMode.grid)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            Divider()
                .frame(height: 18)

            Button {
                promptInstallAPK()
            } label: {
                Label("Instalar APK…", systemImage: "plus.app")
            }
            .buttonStyle(.borderedProminent)
            .help("Instalar archivo .apk desde tu Mac (o arrástralo a la ventana)")
            .disabled(isPerformingAction)

            Spacer()

            TextField("Buscar app o paquete", text: $searchText)
                .textFieldStyle(.roundedBorder)
                .frame(width: 190)

            Button {
                Task { await loadPackages() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .help("Actualizar lista de apps")
            .disabled(isLoading || isPerformingAction)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.bar)
    }

    // MARK: - Content Area (List vs Grid)

    @ViewBuilder
    private var contentArea: some View {
        if isLoading {
            VStack(spacing: 10) {
                ProgressView()
                Text("Obteniendo lista de paquetes…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if filteredPackages.isEmpty {
            ContentUnavailableView(
                "Sin aplicaciones",
                systemImage: "square.grid.2x2",
                description: Text(searchText.isEmpty ? "No se encontraron paquetes instalados." : "Ningún paquete coincide con '\(searchText)'.")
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
            TableColumn("Aplicación") { pkg in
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

            TableColumn("Tipo") { pkg in
                Text(pkg.isSystemApp ? "Sistema" : "Usuario")
                    .font(.caption)
                    .foregroundStyle(pkg.isSystemApp ? .secondary : .primary)
            }
            .width(min: 70, ideal: 85, max: 100)

            TableColumn("Ruta APK") { pkg in
                Text(pkg.apkPath ?? "--")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .contextMenu(forSelectionType: ADBAppPackage.ID.self) { selectedIDs in
            if let firstID = selectedIDs.first, let pkg = packages.first(where: { $0.id == firstID }) {
                Button("Iniciar app") { Task { await launch(pkg) } }
                Button("Forzar detención") { Task { await forceStop(pkg) } }
                Divider()
                Button("Exportar APK al Mac…") { promptExportAPK(pkg) }
                Button("Limpiar datos de app") { Task { await clearData(pkg) } }
                Divider()
                Button("Copiar nombre de paquete") { copyText(pkg.packageName) }
                Button("Desinstalar", role: .destructive) { Task { await uninstall(pkg) } }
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
        let itemBgColor = isSelected ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.06)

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
            .background(itemBgColor, in: RoundedRectangle(cornerRadius: 10))
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(Color.accentColor, lineWidth: 2)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var dropZoneOverlay: some View {
        Group {
            if isTargetedForAPKDrop {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color.accentColor, lineWidth: 3)
                    .background(Color.accentColor.opacity(0.08))
                    .overlay {
                        Label("Soltar archivo .apk para instalar en el dispositivo", systemImage: "arrow.down.app.fill")
                            .font(.title2.bold())
                            .padding()
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                    }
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
                    Text(pkg.isSystemApp ? "App del Sistema" : "App de Usuario")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                LabeledContent("Paquete", value: pkg.packageName)
                    .contextMenu { Button("Copiar") { copyText(pkg.packageName) } }

                if let details = selectedDetails {
                    if let vName = details.versionName {
                        LabeledContent("Versión", value: "\(vName) (\(details.versionCode ?? "-"))")
                    }
                    if let targetSdk = details.targetSdk {
                        LabeledContent("Target SDK", value: "API \(targetSdk)")
                    }
                    if let minSdk = details.minSdk {
                        LabeledContent("Min SDK", value: "API \(minSdk)")
                    }
                    if let install = details.firstInstallTime {
                        LabeledContent("Instalado", value: install)
                    }
                    if let update = details.lastUpdateTime {
                        LabeledContent("Actualizado", value: update)
                    }
                    LabeledContent("Permisos", value: "\(details.requestedPermissionsCount) solicitados")
                    if let dataDir = details.dataDir {
                        LabeledContent("Ruta Datos", value: dataDir)
                            .lineLimit(1)
                    }
                } else {
                    ProgressView()
                        .controlSize(.small)
                        .padding(.vertical, 4)
                }
            }
            .font(.caption)

            Divider()

            // Actions Buttons
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Button {
                        Task { await launch(pkg) }
                    } label: {
                        Label("Iniciar", systemImage: "play.fill")
                            .frame(maxWidth: .infinity)
                    }

                    Button {
                        Task { await forceStop(pkg) }
                    } label: {
                        Label("Detener", systemImage: "stop.fill")
                            .frame(maxWidth: .infinity)
                    }
                }

                Button {
                    promptExportAPK(pkg)
                } label: {
                    Label("Exportar APK al Mac…", systemImage: "square.and.arrow.down")
                        .frame(maxWidth: .infinity)
                }

                Button {
                    Task { await clearData(pkg) }
                } label: {
                    Label("Limpiar Datos de App", systemImage: "eraser")
                        .frame(maxWidth: .infinity)
                }

                if let details = selectedDetails {
                    Button {
                        Task { await toggleEnable(pkg: pkg, currentlyEnabled: details.isEnabled) }
                    } label: {
                        Label(details.isEnabled ? "Inhabilitar App" : "Habilitar App", systemImage: details.isEnabled ? "eye.slash" : "eye")
                            .frame(maxWidth: .infinity)
                    }
                }

                Button(role: .destructive) {
                    Task { await uninstall(pkg) }
                } label: {
                    Label("Desinstalar App", systemImage: "trash")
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

    // MARK: - Banner Helpers

    private func bannerView(text: String, isError: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isError ? .red : .green)
            Text(text)
                .font(.caption)
            Spacer()
            Button {
                if isError { errorMessage = nil } else { actionBanner = nil }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(isError ? Color.red.opacity(0.12) : Color.green.opacity(0.12))
    }

    // MARK: - Actions

    private func loadPackages() async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let includeSystem = (filterScope == .all)
            let fetched = try await workspace.client.listInstalledPackages(
                includeSystem: includeSystem,
                adbPath: adbPath,
                deviceSerial: device.id
            )
            packages = fetched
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
            self.selectedDetails = details
        } catch {
            // Keep existing or nil on dumpsys failure
        }
    }

    private func launch(_ pkg: ADBAppPackage) async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        isPerformingAction = true
        defer { isPerformingAction = false }
        do {
            try await workspace.client.launchApp(packageName: pkg.packageName, adbPath: adbPath, deviceSerial: device.id)
            actionBanner = "App \(pkg.displayName) iniciada."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func forceStop(_ pkg: ADBAppPackage) async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        isPerformingAction = true
        defer { isPerformingAction = false }
        do {
            try await workspace.client.forceStopApp(packageName: pkg.packageName, adbPath: adbPath, deviceSerial: device.id)
            actionBanner = "Proceso de \(pkg.displayName) detenido."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func clearData(_ pkg: ADBAppPackage) async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        isPerformingAction = true
        defer { isPerformingAction = false }
        do {
            let out = try await workspace.client.clearAppData(packageName: pkg.packageName, adbPath: adbPath, deviceSerial: device.id)
            actionBanner = "Datos limpiados: \(out.trimmingCharacters(in: .whitespacesAndNewlines))"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func toggleEnable(pkg: ADBAppPackage, currentlyEnabled: Bool) async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        isPerformingAction = true
        defer { isPerformingAction = false }
        do {
            _ = try await workspace.client.setPackageEnabled(
                packageName: pkg.packageName,
                enabled: !currentlyEnabled,
                adbPath: adbPath,
                deviceSerial: device.id
            )
            await loadPackageDetails(pkg: pkg)
            actionBanner = currentlyEnabled ? "App inhabilitada." : "App habilitada."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func uninstall(_ pkg: ADBAppPackage) async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        isPerformingAction = true
        defer { isPerformingAction = false }
        do {
            let out = try await workspace.client.uninstallPackage(packageName: pkg.packageName, keepData: false, adbPath: adbPath, deviceSerial: device.id)
            actionBanner = "Desinstalación: \(out.trimmingCharacters(in: .whitespacesAndNewlines))"
            selectedPackageID = nil
            selectedDetails = nil
            await loadPackages()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func promptInstallAPK() {
        let openPanel = NSOpenPanel()
        openPanel.allowedContentTypes = [UTType(filenameExtension: "apk")].compactMap { $0 }
        openPanel.allowsMultipleSelection = false
        openPanel.canChooseDirectories = false

        openPanel.begin { response in
            guard response == .OK, let url = openPanel.url else { return }
            Task {
                await installAPK(url: url)
            }
        }
    }

    private func handleDropAPKs(_ providers: [NSItemProvider]) {
        for provider in providers {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url, url.pathExtension.lowercased() == "apk" else { return }
                Task { @MainActor in
                    await self.installAPK(url: url)
                }
            }
        }
    }

    private func installAPK(url: URL) async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        isPerformingAction = true
        actionBanner = "Instalando \(url.lastPathComponent)…"
        defer { isPerformingAction = false }

        do {
            let result = try await workspace.client.installAPK(
                localURL: url,
                reinstall: true,
                adbPath: adbPath,
                deviceSerial: device.id
            )
            actionBanner = "Instalación completada: \(result.trimmingCharacters(in: .whitespacesAndNewlines))"
            await loadPackages()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func promptExportAPK(_ pkg: ADBAppPackage) {
        guard let remoteAPK = pkg.apkPath else {
            errorMessage = "No se localizó la ruta física del archivo APK en el dispositivo."
            return
        }

        let savePanel = NSSavePanel()
        savePanel.nameFieldStringValue = "\(pkg.packageName).apk"

        savePanel.begin { response in
            guard response == .OK, let localDestinationURL = savePanel.url else { return }
            Task {
                await exportAPK(remotePath: remoteAPK, to: localDestinationURL)
            }
        }
    }

    private func exportAPK(remotePath: String, to localURL: URL) async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        isPerformingAction = true
        actionBanner = "Descargando APK al Mac…"
        defer { isPerformingAction = false }

        do {
            try await workspace.client.pullFile(
                remoteSource: remotePath,
                localDestinationURL: localURL,
                adbPath: adbPath,
                deviceSerial: device.id
            )
            actionBanner = "APK guardado en \(localURL.lastPathComponent)"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func copyText(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

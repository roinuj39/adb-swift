import SwiftUI

struct MainWorkspaceView: View {
    @Bindable var workspace: ADBWorkspaceState
    @State private var isShowingDeviceManager = false
    @State private var isShowingSettingsSheet = false
    @Bindable private var mirroring = ScrcpyCompanionOverlayManager.shared

    var body: some View {
        NavigationSplitView {
            sidebarContent
                .navigationSplitViewColumnWidth(min: 220, ideal: 245, max: 300)
        } detail: {
            detailContent
        }
        .navigationTitle(workspace.selectedPanel.title)
        .navigationSubtitle(navigationSubtitleText)
        .toolbar {
            toolbarContent
        }
        .sheet(isPresented: $isShowingDeviceManager) {
            DeviceManagerSheet(workspace: workspace)
        }
        .sheet(isPresented: $isShowingSettingsSheet) {
            NavigationStack {
                SettingsView(workspace: workspace)
                    .navigationTitle("Ajustes de Adb Swift")
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Listo") {
                                isShowingSettingsSheet = false
                                Task {
                                    await workspace.refreshEnvironmentAndDevices()
                                }
                            }
                        }
                    }
            }
        }
        .alert(
            "Mirroring",
            isPresented: Binding(get: { mirroring.lastError != nil }, set: { if !$0 { mirroring.lastError = nil } })
        ) {
            Button("OK") {}
        } message: {
            Text(mirroring.lastError ?? "")
        }
        .task {
            workspace.startMonitoring()
            ScrcpyCompanionOverlayManager.shared.startMonitoring(workspace: workspace)
        }
    }

    private var navigationSubtitleText: String {
        if let device = workspace.selectedDevice {
            return "\(device.displayName) (\(device.id)) — \(device.state.displayTitle)"
        }
        return "Sin dispositivo seleccionado"
    }

    // MARK: - Sidebar

    private var sidebarContent: some View {
        List(selection: $workspace.selectedPanel) {
            Section {
                activeDeviceSummaryCard
            }

            ForEach(AppPanel.Category.allCases) { category in
                Section(category.rawValue) {
                    ForEach(AppPanel.panels(in: category)) { panel in
                        Label(panel.title, systemImage: panel.symbolName)
                            .tag(panel)
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }

    private var activeDeviceSummaryCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let device = workspace.selectedDevice {
                HStack(spacing: 8) {
                    Image(systemName: device.systemIconName)
                        .foregroundStyle(device.state.isReady ? .green : .orange)
                    Text(device.displayName)
                        .font(.headline)
                        .lineLimit(1)
                    Spacer()
                    Text(device.connectionBadgeText)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.quaternary, in: Capsule())
                }
                Text(device.id)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    Circle()
                        .fill(device.state.isReady ? Color.green : Color.orange)
                        .frame(width: 7, height: 7)
                    Text(device.state.displayTitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                if device.state.isReady {
                    mirroringButton
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 4)
                }
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "iphone.slash")
                        .foregroundStyle(.secondary)
                    Text("Ningún dispositivo")
                        .font(.subheadline.weight(.medium))
                }
                Text("Conecta un Android por USB o Wi-Fi")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            mirroringButton
                .disabled(!mirroring.isMirroring && ScrcpyCompanionOverlayManager.activeDevice(in: workspace) == nil)

            Button {
                mirroring.toggleClipboardSync(workspace: workspace)
            } label: {
                Label(
                    mirroring.isClipboardSyncing ? "Detener clipboard" : "Sincronizar clipboard",
                    systemImage: mirroring.isClipboardSyncing ? "doc.on.clipboard.fill" : "doc.on.clipboard"
                )
            }
            .foregroundStyle(mirroring.isClipboardSyncing ? Color.accentColor : Color.primary)
            .help("Copia automáticamente al Mac lo que copies en el teléfono, sin abrir el mirroring. (Mac → teléfono: ⌘V dentro del mirroring.)")
            .disabled(!mirroring.isClipboardSyncing && ScrcpyCompanionOverlayManager.activeDevice(in: workspace) == nil)

            devicePickerMenu

            Button {
                isShowingDeviceManager = true
            } label: {
                Label("Dispositivos / Wi-Fi", systemImage: "antenna.radiowaves.left.and.right")
            }
            .help("Emparejar por Wi-Fi, conectar por IP o lanzar emulador AVD")

            Button {
                Task {
                    await workspace.refreshEnvironmentAndDevices()
                }
            } label: {
                Label("Actualizar", systemImage: "arrow.clockwise")
            }
            .help("Actualizar lista de dispositivos conectados")
            .disabled(workspace.isRefreshing)

            Button {
                Task {
                    await workspace.restartADBServer()
                }
            } label: {
                Label("Reiniciar ADB", systemImage: "bolt.horizontal.circle")
            }
            .help("Reiniciar el servidor ADB (adb kill-server && adb start-server)")
            .disabled(!workspace.isADBConfigured || workspace.isRefreshing)

            Button {
                isShowingSettingsSheet = true
            } label: {
                Label("Ajustes", systemImage: "gearshape")
            }
            .help("Configurar rutas de ADB, Emulator y Scrcpy")
        }
    }

    private var mirroringButton: some View {
        Button {
            mirroring.toggleMirroring(workspace: workspace)
        } label: {
            Label(
                mirroring.isMirroring ? "Detener Mirroring" : "Mirroring",
                systemImage: mirroring.isMirroring ? "stop.circle.fill" : "iphone.gen3.radiowaves.left.and.right"
            )
            .frame(maxWidth: .infinity)
        }
        .help("Ver y controlar la pantalla del teléfono (⇧⌘M)")
    }

    private var devicePickerMenu: some View {
        Picker("Dispositivo", selection: $workspace.selectedDeviceID) {
            if workspace.devices.isEmpty {
                Text("Sin dispositivos").tag(Optional<String>.none)
            } else {
                ForEach(workspace.devices) { device in
                    Text("\(device.displayName) (\(device.connectionBadgeText))")
                        .tag(Optional(device.id))
                }
            }
        }
        .pickerStyle(.menu)
        .frame(minWidth: 190)
    }

    // MARK: - Detail Content

    @ViewBuilder
    private var detailContent: some View {
        if !workspace.isADBConfigured {
            adbMissingStateView
        } else if workspace.devices.isEmpty {
            noDevicesConnectedView
        } else if let device = workspace.selectedDevice {
            if !device.state.isReady {
                deviceNotReadyView(device: device)
            } else {
                activePanelView(for: workspace.selectedPanel, device: device)
            }
        } else {
            noDevicesConnectedView
        }
    }

    private var adbMissingStateView: some View {
        ContentUnavailableView {
            Label("No se encontró el binario ADB", systemImage: "wrench.and.screwdriver")
        } description: {
            Text("Instala Android SDK Platform-Tools (`brew install android-platform-tools` o desde Android Studio) o selecciona la ruta de `adb` en Ajustes.")
        } actions: {
            Button("Configurar ruta de ADB…") {
                isShowingSettingsSheet = true
            }
            .buttonStyle(.borderedProminent)

            Button("Reintentar detección") {
                Task {
                    await workspace.refreshEnvironmentAndDevices()
                }
            }
        }
        .padding()
    }

    private var noDevicesConnectedView: some View {
        ContentUnavailableView {
            Label("Conecta un dispositivo Android", systemImage: "cable.connector")
        } description: {
            Text("Habilita la Depuración por USB en las Opciones de Desarrollador de tu Android, conéctalo por cable o vincúlalo de forma inalámbrica.")
        } actions: {
            HStack(spacing: 12) {
                Button("Conectar por Wi-Fi o abrir AVD…") {
                    isShowingDeviceManager = true
                }
                .buttonStyle(.borderedProminent)

                Button("Actualizar") {
                    Task {
                        await workspace.refreshEnvironmentAndDevices()
                    }
                }
            }
        }
        .padding()
    }

    private func deviceNotReadyView(device: ADBDevice) -> some View {
        ContentUnavailableView {
            Label(device.state.displayTitle, systemImage: "lock.shield")
        } description: {
            if device.state == .unauthorized {
                Text("Revisa la pantalla de tu dispositivo **\(device.displayName)** (\(device.id)) y acepta el diálogo **\"¿Permitir depuración por USB?\"**.")
            } else {
                Text("El dispositivo **\(device.displayName)** (\(device.id)) se encuentra en estado `\(device.state.rawValue)`.")
            }
        } actions: {
            HStack(spacing: 12) {
                Button("Volver a comprobar") {
                    Task {
                        await workspace.refreshEnvironmentAndDevices()
                    }
                }
                .buttonStyle(.borderedProminent)

                Button("Reiniciar servidor ADB") {
                    Task {
                        await workspace.restartADBServer()
                    }
                }
            }
        }
        .padding()
    }

    @ViewBuilder
    private func activePanelView(for panel: AppPanel, device: ADBDevice) -> some View {
        switch panel {
        case .overview:
            OverviewPanelView(workspace: workspace, device: device)
        case .files:
            FileExplorerPanelView(workspace: workspace, device: device)
        case .applications:
            ApplicationsPanelView(workspace: workspace, device: device)
        case .logcat:
            LogcatPanelView(workspace: workspace, device: device)
        case .processes:
            ProcessesPanelView(workspace: workspace, device: device)
        case .performance:
            PerformancePanelView(workspace: workspace, device: device)
        case .shell:
            ShellPanelView(workspace: workspace, device: device)
        case .screenshot:
            ScreenshotPanelView(workspace: workspace, device: device)
        case .layout:
            LayoutPanelView(workspace: workspace, device: device)
        case .screencast:
            ScreencastPanelView(workspace: workspace, device: device)
        case .webview:
            WebviewPanelView(workspace: workspace, device: device)
        case .bugreport:
            BugreportPanelView(workspace: workspace, device: device)
        }
    }
}

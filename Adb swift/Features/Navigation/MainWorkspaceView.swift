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
        .dropDestination(for: URL.self) { urls, _ in
            guard urls.contains(where: QuickActions.isAPK) else { return false }
            QuickActions.installAPKs(urls, workspace: workspace)
            return true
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
                    .navigationTitle("Adb Swift Settings")
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") {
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
        return String(localized: "No device selected")
    }

    // MARK: - Sidebar

    private var sidebarContent: some View {
        List(selection: $workspace.selectedPanel) {
            Section {
                activeDeviceSummaryCard
            }

            ForEach(AppPanel.Category.allCases) { category in
                Section(category.title) {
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
                    Text("No Device")
                        .font(.subheadline.weight(.medium))
                }
                Text("Connect an Android device via USB or Wi-Fi")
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
                    mirroring.isClipboardSyncing ? "Stop Clipboard Sync" : "Sync Clipboard",
                    systemImage: mirroring.isClipboardSyncing ? "doc.on.clipboard.fill" : "doc.on.clipboard"
                )
            }
            .foregroundStyle(mirroring.isClipboardSyncing ? Color.accentColor : Color.primary)
            .help("Automatically copies to your Mac whatever you copy on the phone, without opening mirroring. (Mac → phone: ⌘V inside mirroring.)")
            .disabled(!mirroring.isClipboardSyncing && ScrcpyCompanionOverlayManager.activeDevice(in: workspace) == nil)

            devicePickerMenu

            Button {
                isShowingDeviceManager = true
            } label: {
                Label("Devices / Wi-Fi", systemImage: "antenna.radiowaves.left.and.right")
            }
            .help("Pair over Wi-Fi, connect by IP, or launch an AVD emulator")

            Button {
                Task {
                    await workspace.refreshEnvironmentAndDevices()
                }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .help("Refresh the list of connected devices")
            .disabled(workspace.isRefreshing)

            Button {
                Task {
                    await workspace.restartADBServer()
                }
            } label: {
                Label("Restart ADB", systemImage: "bolt.horizontal.circle")
            }
            .help("Restart the ADB server (adb kill-server && adb start-server)")
            .disabled(!workspace.isADBConfigured || workspace.isRefreshing)

            Button {
                isShowingSettingsSheet = true
            } label: {
                Label("Settings", systemImage: "gearshape")
            }
            .help("Configure ADB, Emulator, and Scrcpy paths")
        }
    }

    private var mirroringButton: some View {
        Button {
            mirroring.toggleMirroring(workspace: workspace)
        } label: {
            Label(
                mirroring.isMirroring ? "Stop Mirroring" : "Mirroring",
                systemImage: mirroring.isMirroring ? "stop.circle.fill" : "iphone.gen3.radiowaves.left.and.right"
            )
            .frame(maxWidth: .infinity)
        }
        .help("View and control the phone screen (⇧⌘M)")
    }

    private var devicePickerMenu: some View {
        Picker("Device", selection: $workspace.selectedDeviceID) {
            if workspace.devices.isEmpty {
                Text("No Devices").tag(Optional<String>.none)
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
            Label("ADB Binary Not Found", systemImage: "wrench.and.screwdriver")
        } description: {
            Text("Install Android SDK Platform-Tools (`brew install android-platform-tools` or via Android Studio) or select the `adb` path in Settings.")
        } actions: {
            Button("Set ADB Path…") {
                isShowingSettingsSheet = true
            }
            .buttonStyle(.borderedProminent)

            Button("Retry Detection") {
                Task {
                    await workspace.refreshEnvironmentAndDevices()
                }
            }
        }
        .padding()
    }

    private var noDevicesConnectedView: some View {
        ContentUnavailableView {
            Label("Connect an Android Device", systemImage: "cable.connector")
        } description: {
            Text("Enable USB debugging in your Android's Developer Options, then connect it with a cable or pair it wirelessly.")
        } actions: {
            HStack(spacing: 12) {
                Button("Connect via Wi-Fi or Open AVD…") {
                    isShowingDeviceManager = true
                }
                .buttonStyle(.borderedProminent)

                Button("Refresh") {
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
                Text("Check the screen of your device **\(device.displayName)** (\(device.id)) and accept the **“Allow USB debugging?”** dialog.")
            } else {
                Text("The device **\(device.displayName)** (\(device.id)) is in state `\(device.state.rawValue)`.")
            }
        } actions: {
            HStack(spacing: 12) {
                Button("Check Again") {
                    Task {
                        await workspace.refreshEnvironmentAndDevices()
                    }
                }
                .buttonStyle(.borderedProminent)

                Button("Restart ADB Server") {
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

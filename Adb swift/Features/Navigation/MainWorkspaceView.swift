import SwiftUI

struct MainWorkspaceView: View {
    @Bindable var workspace: ADBWorkspaceState
    @Bindable private var mirroring = ScrcpyCompanionOverlayManager.shared

    var body: some View {
        NavigationSplitView {
            sidebarContent
                .navigationSplitViewColumnWidth(min: 220, ideal: 245, max: 300)
        } detail: {
            detailContent
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    workspaceStatusStrip
                }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !urls.isEmpty else { return false }
            QuickActions.handleDroppedFiles(urls, workspace: workspace)
            return true
        }
        .navigationTitle(workspace.selectedPanel.title)
        .navigationSubtitle(navigationSubtitleText)
        .toolbar {
            toolbarContent
        }
        .sheet(isPresented: $workspace.isShowingDeviceManager) {
            DeviceManagerSheet(workspace: workspace)
        }
        .alert("Mirroring", item: $mirroring.lastError) { _ in
            Button("OK") {}
        } message: { error in
            Text(error)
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
        .safeAreaInset(edge: .bottom, spacing: 0) {
            activeDeviceSummaryCard
        }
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
                    DeviceConnectionBadge(device: device)
                }
                Text(device.id)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .textSelection(.enabled)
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
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
        .animation(.default, value: workspace.selectedDeviceID)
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
                .labelStyle(.titleAndIcon)
            }
            .tint(mirroring.isClipboardSyncing ? Color.accentColor : nil)
            .help("Automatically copies to your Mac whatever you copy on the phone, without opening mirroring. (Mac → phone: ⌘V inside mirroring.)")
            .disabled(!mirroring.isClipboardSyncing && ScrcpyCompanionOverlayManager.activeDevice(in: workspace) == nil)
        }
        .visibilityPriority(.high)

        ToolbarSpacer(.fixed, placement: .primaryAction)

        ToolbarItemGroup(placement: .primaryAction) {
            devicePickerMenu
            devicesActionsMenu
        }
        .visibilityPriority(.high)

        ToolbarSpacer(.fixed, placement: .primaryAction)

        ToolbarItem(placement: .primaryAction) {
            SettingsLink {
                Label("Settings", systemImage: "gearshape")
            }
            .help("Configure ADB, Emulator, and Scrcpy paths (⌘,)")
        }
    }

    /// Every device-level action with its full name, instead of a row of ambiguous icons.
    private var devicesActionsMenu: some View {
        Menu {
            Button {
                workspace.isShowingDeviceManager = true
            } label: {
                Label("Pair or Connect over Wi-Fi…", systemImage: "wifi")
            }

            if let candidate = QuickActions.wifiCandidate(workspace) {
                Button {
                    QuickActions.connectOverWiFi(workspace: workspace)
                } label: {
                    Label("Switch \(candidate.displayName) from USB to Wi-Fi", systemImage: "cable.connector.slash")
                }
            }

            Button {
                workspace.isShowingDeviceManager = true
            } label: {
                Label("Start an Android Emulator…", systemImage: "desktopcomputer.and.iphone")
            }

            Divider()

            Button {
                Task { await workspace.refreshEnvironmentAndDevices() }
            } label: {
                Label("Refresh Device List", systemImage: "arrow.clockwise")
            }
            .disabled(workspace.isRefreshing)

            Button {
                Task { await workspace.restartADBServer() }
            } label: {
                Label("Restart ADB Server", systemImage: "bolt.horizontal.circle")
            }
            .disabled(!workspace.isADBConfigured || workspace.isRefreshing)
        } label: {
            Label("Devices", systemImage: "antenna.radiowaves.left.and.right")
                .labelStyle(.titleAndIcon)
        }
        .help("Pair, connect, start emulators, refresh or restart ADB")
    }

    private var mirroringButton: some View {
        Button {
            mirroring.toggleMirroring(workspace: workspace)
        } label: {
            Label(
                mirroring.isMirroring ? "Stop Mirroring" : "Mirroring",
                systemImage: mirroring.isMirroring ? "stop.circle.fill" : "iphone.gen3.radiowaves.left.and.right"
            )
            .labelStyle(.titleAndIcon)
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
                    // A Label here collapses to its icon in the toolbar; plain text keeps the name visible.
                    Text("\(device.displayName) (\(device.connectionBadgeText))")
                        .tag(Optional(device.id))
                }
            }
        }
        .pickerStyle(.menu)
        .frame(minWidth: 190)
        .help("Active device")
    }

    // MARK: - Status strip

    @ViewBuilder
    private var workspaceStatusStrip: some View {
        if let error = workspace.lastErrorMessage {
            InlineBanner(kind: .error, text: error, actionTitle: "Retry", action: {
                Task { await workspace.refreshEnvironmentAndDevices() }
            }, onDismiss: {
                workspace.lastErrorMessage = nil
            })
            .overlay(alignment: .top) { Divider() }
        } else if let status = workspace.statusBannerMessage {
            InlineBanner(kind: workspace.isRefreshing ? .progress : .info, text: status, onDismiss: {
                workspace.statusBannerMessage = nil
            })
            .overlay(alignment: .top) { Divider() }
        }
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
                    .animation(.default, value: workspace.lastErrorMessage == nil)
            }
        } else {
            noDevicesConnectedView
        }
    }

    private var adbMissingStateView: some View {
        ContentUnavailableView {
            Label("ADB Binary Not Found", systemImage: "wrench.and.screwdriver")
        } description: {
            Text("Install Android SDK Platform-Tools (`brew install --cask android-platform-tools` or via Android Studio) or select the `adb` path in Settings.")
        } actions: {
            SettingsLink {
                Text("Set ADB Path…")
            }
            .buttonStyle(.borderedProminent)

            Button("Retry Detection") {
                Task { await workspace.refreshEnvironmentAndDevices() }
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
                    workspace.isShowingDeviceManager = true
                }
                .buttonStyle(.borderedProminent)

                Button("Refresh") {
                    Task { await workspace.refreshEnvironmentAndDevices() }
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
                    Task { await workspace.refreshEnvironmentAndDevices() }
                }
                .buttonStyle(.borderedProminent)

                Button("Restart ADB Server") {
                    Task { await workspace.restartADBServer() }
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

/// Small capsule showing USB / Wi-Fi / AVD.
struct DeviceConnectionBadge: View {
    let device: ADBDevice

    var body: some View {
        Text(device.connectionBadgeText)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.quaternary, in: Capsule())
            .accessibilityLabel(device.connectionBadgeText)
    }
}

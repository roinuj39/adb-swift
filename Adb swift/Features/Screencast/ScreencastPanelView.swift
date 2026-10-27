import AppKit
import SwiftUI

struct ScreencastPanelView: View {
    @Bindable var workspace: ADBWorkspaceState
    let device: ADBDevice

    @State private var options = ScrcpyLaunchOptions()
    @State private var isLiveMirrorActive: Bool = false
    @State private var liveFrameImage: NSImage?
    @State private var quickTextInput: String = ""
    @State private var isShowingScrcpyConfig: Bool = false
    @State private var statusMessage: String?
    @State private var errorMessage: String?

    var body: some View {
        HSplitView {
            interactiveMirrorCanvas
                .frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)

            remoteAndScrcpySidebar
                .frame(minWidth: 330, idealWidth: 360, maxWidth: 410)
        }
        .task(id: "\(device.id):\(isLiveMirrorActive)") {
            if !isLiveMirrorActive {
                await captureSingleFrame()
                return
            }
            while !Task.isCancelled && isLiveMirrorActive {
                await captureSingleFrame()
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    // MARK: - Interactive Live Mirror Canvas

    private var interactiveMirrorCanvas: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Toggle(isOn: $isLiveMirrorActive) {
                    Label(
                        isLiveMirrorActive ? "Espejo en Vivo Activo" : "Activar Espejo Integrado",
                        systemImage: isLiveMirrorActive ? "dot.radiowaves.left.and.right" : "play.tv"
                    )
                }
                .toggleStyle(.button)
                .tint(isLiveMirrorActive ? .green : .accentColor)

                Button {
                    Task { await captureSingleFrame() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .help("Refrescar fotograma")

                Spacer()

                Text("Haz clic sobre la pantalla para enviar Toques (Tap) en tiempo real")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.bar)

            Divider()

            GeometryReader { geo in
                if let image = liveFrameImage, image.size.width > 0, image.size.height > 0 {
                    let imgSize = image.size
                    let scale = min(
                        (geo.size.width - 32) / imgSize.width,
                        (geo.size.height - 32) / imgSize.height
                    )
                    let displayWidth = max(1, imgSize.width * scale)
                    let displayHeight = max(1, imgSize.height * scale)

                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: displayWidth, height: displayHeight)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .shadow(color: .black.opacity(0.3), radius: 12, y: 4)
                        .gesture(
                            SpatialTapGesture()
                                .onEnded { event in
                                    let x = Int((event.location.x / scale).rounded())
                                    let y = Int((event.location.y / scale).rounded())
                                    Task { await sendTapAndRefresh(x: x, y: y) }
                                }
                        )
                        .frame(width: geo.size.width, height: geo.size.height)
                } else {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("Obteniendo imagen de pantalla…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(Color(nsColor: .underPageBackgroundColor))

            Divider()

            // Quick Bottom Dock (Android Navigation Bar)
            HStack(spacing: 14) {
                Button {
                    triggerKey(.back)
                } label: {
                    Label("Atrás", systemImage: "chevron.backward")
                        .frame(minWidth: 70)
                }
                .buttonStyle(.borderedProminent)
                .tint(.secondary)

                Button {
                    triggerKey(.home)
                } label: {
                    Label("Home", systemImage: "circle.circle.fill")
                        .frame(minWidth: 75)
                }
                .buttonStyle(.borderedProminent)

                Button {
                    triggerKey(.appSwitch)
                } label: {
                    Label("Recientes", systemImage: "square.on.square")
                        .frame(minWidth: 85)
                }
                .buttonStyle(.borderedProminent)
                .tint(.secondary)

                Divider().frame(height: 18)

                Button {
                    triggerKey(.volumeDown)
                } label: {
                    Image(systemName: "speaker.wave.1.fill")
                }
                .help("Bajar Volumen")

                Button {
                    triggerKey(.volumeUp)
                } label: {
                    Image(systemName: "speaker.wave.3.fill")
                }
                .help("Subir Volumen")

                Button {
                    triggerKey(.power)
                } label: {
                    Image(systemName: "power")
                }
                .tint(.red)
                .help("Botón Power / Bloquear")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.bar)
        }
    }

    // MARK: - Right Sidebar: Remote Controls + Scrcpy Launcher

    private var remoteAndScrcpySidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                scrcpyHeaderCard

                Divider()

                navigationAndStatusBarSection

                Divider()

                dpadAndSwipesSection

                Divider()

                volumePowerAndMediaSection

                Divider()

                quickTextInputSection

                Divider()

                DisclosureGroup("Ajustes Avanzados de scrcpy", isExpanded: $isShowingScrcpyConfig) {
                    scrcpyParametersForm
                        .padding(.top, 10)
                }
                .font(.subheadline.weight(.semibold))

                if let statusMessage {
                    Text(statusMessage)
                        .font(.caption)
                        .foregroundStyle(.green)
                }

                if let errorMessage {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
            .padding(16)
        }
        .background(.background)
    }

    // MARK: - 1. Scrcpy Header Card

    private var scrcpyHeaderCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Ventana Externa scrcpy", systemImage: "tv.and.mediabox")
                    .font(.headline)
                Spacer()
                Text("\(options.maxFPS) FPS")
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.accentColor.opacity(0.15), in: Capsule())
            }

            if let scrcpyPath = workspace.settings.resolvedScrcpyPath {
                Button {
                    launchExternalScrcpy(path: scrcpyPath)
                } label: {
                    Label("Abrir scrcpy (60/120 FPS)", systemImage: "play.rectangle.on.rectangle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            } else {
                Text("Instala scrcpy ('brew install scrcpy') para abrir la ventana externa de baja latencia.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - 2. Navigation & System Bars

    private var navigationAndStatusBarSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Navegación y Sistema", systemImage: "hand.tap.fill")
                .font(.subheadline.weight(.semibold))

            HStack(spacing: 8) {
                remoteActionTile("Atrás", symbol: "chevron.backward", prominent: true) {
                    triggerKey(.back)
                }
                remoteActionTile("Inicio", symbol: "house.fill", prominent: true) {
                    triggerKey(.home)
                }
                remoteActionTile("Recientes", symbol: "square.stack.3d.Forward.dottedline", prominent: true) {
                    triggerKey(.appSwitch)
                }
            }

            HStack(spacing: 8) {
                remoteActionTile("Notificaciones", symbol: "bell.badge.fill") {
                    Task {
                        guard let adbPath = workspace.settings.resolvedADBPath else { return }
                        try? await workspace.client.expandNotificationsPanel(adbPath: adbPath, deviceSerial: device.id)
                        await delayedRefreshFrame()
                    }
                }
                remoteActionTile("Quick Settings", symbol: "switch.2") {
                    Task {
                        guard let adbPath = workspace.settings.resolvedADBPath else { return }
                        try? await workspace.client.expandQuickSettingsPanel(adbPath: adbPath, deviceSerial: device.id)
                        await delayedRefreshFrame()
                    }
                }
                remoteActionTile("Cerrar Barra", symbol: "chevron.up.2") {
                    Task {
                        guard let adbPath = workspace.settings.resolvedADBPath else { return }
                        try? await workspace.client.collapseStatusBar(adbPath: adbPath, deviceSerial: device.id)
                        await delayedRefreshFrame()
                    }
                }
            }
        }
    }

    // MARK: - 3. D-Pad & Quick Swipes

    private var dpadAndSwipesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("D-Pad y Gestos Swipe", systemImage: "dpad.fill")
                .font(.subheadline.weight(.semibold))

            HStack(spacing: 16) {
                // D-Pad Cross
                VStack(spacing: 6) {
                    dpadButton(symbol: "chevron.up", key: .dpadUp)
                    HStack(spacing: 6) {
                        dpadButton(symbol: "chevron.left", key: .dpadLeft)
                        dpadButton(symbol: "circle.fill", key: .dpadCenter, prominent: true)
                        dpadButton(symbol: "chevron.right", key: .dpadRight)
                    }
                    dpadButton(symbol: "chevron.down", key: .dpadDown)
                }

                // Quick Swipes on Screen
                VStack(spacing: 6) {
                    remoteActionTile("Swipe Arriba (Scroll)", symbol: "arrow.up.circle") {
                        performQuickSwipe(dx: 0, dy: -650)
                    }
                    remoteActionTile("Swipe Abajo", symbol: "arrow.down.circle") {
                        performQuickSwipe(dx: 0, dy: 650)
                    }
                    HStack(spacing: 6) {
                        remoteActionTile("Swipe Izq", symbol: "arrow.left.circle") {
                            performQuickSwipe(dx: -500, dy: 0)
                        }
                        remoteActionTile("Swipe Der", symbol: "arrow.right.circle") {
                            performQuickSwipe(dx: 500, dy: 0)
                        }
                    }
                }
            }
        }
    }

    // MARK: - 4. Volume, Power, Brightness & Media

    private var volumePowerAndMediaSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Energía, Volumen y Multimedia", systemImage: "speaker.wave.2.bubble.fill")
                .font(.subheadline.weight(.semibold))

            LazyVGrid(
                columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())],
                spacing: 8
            ) {
                remoteKeyGridButton(.power)
                remoteKeyGridButton(.wakeup)
                remoteKeyGridButton(.sleep)

                remoteKeyGridButton(.volumeDown)
                remoteKeyGridButton(.volumeUp)
                remoteKeyGridButton(.volumeMute)

                remoteKeyGridButton(.mediaPrevious)
                remoteKeyGridButton(.mediaPlayPause)
                remoteKeyGridButton(.mediaNext)

                remoteKeyGridButton(.brightnessDown)
                remoteKeyGridButton(.brightnessUp)
                remoteKeyGridButton(.sysRq)
            }
        }
    }

    // MARK: - 5. Quick Text & Keyboard Keys

    private var quickTextInputSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Entrada de Texto y Teclas", systemImage: "keyboard.fill")
                .font(.subheadline.weight(.semibold))

            HStack(spacing: 6) {
                TextField("Escribir en el teléfono…", text: $quickTextInput)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        sendTextToDevice()
                    }

                Button("Enviar") {
                    sendTextToDevice()
                }
                .buttonStyle(.borderedProminent)
                .disabled(quickTextInput.isEmpty)
            }

            HStack(spacing: 6) {
                remoteKeyGridButton(.enter)
                remoteKeyGridButton(.del)
                remoteKeyGridButton(.tab)
                remoteKeyGridButton(.escape)
            }
        }
    }

    // MARK: - 6. Scrcpy Parameters Form

    private var scrcpyParametersForm: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Resolución Máx.", selection: $options.maxSize) {
                Text("Original").tag(0)
                Text("1920 px").tag(1920)
                Text("1280 px").tag(1280)
                Text("1024 px").tag(1024)
            }

            Picker("Bitrate de Video", selection: $options.bitRateMbps) {
                Text("4 Mbps").tag(4)
                Text("8 Mbps").tag(8)
                Text("16 Mbps").tag(16)
                Text("24 Mbps").tag(24)
            }

            Picker("Límite de FPS", selection: $options.maxFPS) {
                Text("30 FPS").tag(30)
                Text("60 FPS").tag(60)
                Text("120 FPS").tag(120)
            }

            Divider()

            Toggle("Mantener pantalla activa (--stay-awake)", isOn: $options.stayAwake)
            Toggle("Apagar pantalla física (--turn-screen-off)", isOn: $options.turnScreenOff)
            Toggle("Siempre visible (--always-on-top)", isOn: $options.alwaysOnTop)
            Toggle("Mostrar toques (--show-touches)", isOn: $options.showTouches)
        }
        .font(.caption)
    }

    // MARK: - UI Component Builders

    private func remoteActionTile(
        _ title: String,
        symbol: String,
        prominent: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .semibold))
                Text(title)
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 42)
        }
        .buttonStyle(.bordered)
        .tint(prominent ? .accentColor : .primary)
    }

    private func remoteKeyGridButton(_ key: AndroidKeyEvent) -> some View {
        remoteActionTile(key.label, symbol: key.symbol) {
            triggerKey(key)
        }
    }

    private func dpadButton(symbol: String, key: AndroidKeyEvent, prominent: Bool = false) -> some View {
        Button {
            triggerKey(key)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .bold))
                .frame(width: 34, height: 34)
        }
        .buttonStyle(.bordered)
        .tint(prominent ? .accentColor : .secondary)
    }

    // MARK: - Actions & ADB Calls

    private func triggerKey(_ key: AndroidKeyEvent) {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        Task {
            try? await workspace.client.sendKeyEvent(key, adbPath: adbPath, deviceSerial: device.id)
            await delayedRefreshFrame()
        }
    }

    private func performQuickSwipe(dx: Int, dy: Int) {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        let width = Int(liveFrameImage?.size.width ?? 1080)
        let height = Int(liveFrameImage?.size.height ?? 2400)
        let centerX = width / 2
        let centerY = height / 2
        let targetX = max(50, min(width - 50, centerX + dx))
        let targetY = max(100, min(height - 100, centerY + dy))

        Task {
            try? await workspace.client.sendSwipe(
                x1: centerX,
                y1: centerY,
                x2: targetX,
                y2: targetY,
                durationMs: 260,
                adbPath: adbPath,
                deviceSerial: device.id
            )
            await delayedRefreshFrame()
        }
    }

    private func sendTextToDevice() {
        let text = quickTextInput
        guard !text.isEmpty, let adbPath = workspace.settings.resolvedADBPath else { return }
        quickTextInput = ""
        Task {
            try? await workspace.client.sendInputText(text, adbPath: adbPath, deviceSerial: device.id)
            await delayedRefreshFrame()
        }
    }

    private func delayedRefreshFrame() async {
        guard !isLiveMirrorActive else { return }
        try? await Task.sleep(for: .milliseconds(350))
        await captureSingleFrame()
    }

    private func captureSingleFrame() async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        if let data = try? await workspace.client.captureScreenshotPNG(adbPath: adbPath, deviceSerial: device.id),
           let image = NSImage(data: data) {
            self.liveFrameImage = image
        }
    }

    private func sendTapAndRefresh(x: Int, y: Int) async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        try? await workspace.client.sendTap(x: x, y: y, adbPath: adbPath, deviceSerial: device.id)
        await delayedRefreshFrame()
    }

    private func launchExternalScrcpy(path: String) {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        Task {
            do {
                let pid = try await workspace.client.launchScrcpy(
                    scrcpyPath: path,
                    adbPath: adbPath,
                    deviceSerial: device.id,
                    options: options
                )
                ScrcpyCompanionOverlayManager.shared.registerLaunchedPID(pid, workspace: workspace)
                statusMessage = "Sesión de scrcpy iniciada con barra lateral acoplada."
                errorMessage = nil
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

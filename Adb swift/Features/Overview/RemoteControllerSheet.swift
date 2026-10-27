import SwiftUI

struct RemoteControllerSheet: View {
    @Bindable var workspace: ADBWorkspaceState
    let device: ADBDevice

    @Environment(\.dismiss) private var dismiss

    @State private var inputText: String = ""
    @State private var statusMessage: String?
    @State private var isError = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    navigationAndPowerSection
                    dpadSection
                    volumeAndBrightnessSection
                    statusBarAndInputSection
                    rebootSection

                    if let statusMessage {
                        Label(
                            statusMessage,
                            systemImage: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
                        )
                        .font(.caption)
                        .foregroundStyle(isError ? .red : .secondary)
                    }
                }
                .padding(20)
            }
            .navigationTitle("Control Remoto — \(device.displayName)")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Cerrar") {
                        dismiss()
                    }
                }
            }
        }
        .frame(minWidth: 460, minHeight: 540)
    }

    private var navigationAndPowerSection: some View {
        GroupBox("Navegación y Encendido") {
            VStack(spacing: 10) {
                HStack(spacing: 12) {
                    remoteButton("Atrás", symbol: "chevron.backward", key: .back)
                    remoteButton("Inicio", symbol: "circle.circle", key: .home)
                    remoteButton("Recientes", symbol: "square.on.square", key: .appSwitch)
                    remoteButton("Menú", symbol: "line.3.horizontal", key: .menu)
                }

                HStack(spacing: 12) {
                    remoteButton("Power", symbol: "power", key: .power, tint: .red)
                    remoteButton("Despertar", symbol: "sun.max.fill", key: .wakeup)
                    remoteButton("Suspender", symbol: "moon.fill", key: .sleep)
                }
            }
            .padding(6)
        }
    }

    private var dpadSection: some View {
        GroupBox("D-Pad Direccional") {
            VStack(spacing: 8) {
                remoteButton("Arriba", symbol: "chevron.up", key: .dpadUp)
                    .frame(width: 110)

                HStack(spacing: 12) {
                    remoteButton("Izquierda", symbol: "chevron.left", key: .dpadLeft)
                        .frame(width: 110)
                    remoteButton("OK", symbol: "circle.inset.filled", key: .dpadCenter, tint: .accentColor)
                        .frame(width: 90)
                    remoteButton("Derecha", symbol: "chevron.right", key: .dpadRight)
                        .frame(width: 110)
                }

                remoteButton("Abajo", symbol: "chevron.down", key: .dpadDown)
                    .frame(width: 110)
            }
            .frame(maxWidth: .infinity)
            .padding(6)
        }
    }

    private var volumeAndBrightnessSection: some View {
        GroupBox("Audio, Multimedia y Brillo") {
            VStack(spacing: 10) {
                HStack(spacing: 12) {
                    remoteButton("Vol -", symbol: "speaker.wave.1.fill", key: .volumeDown)
                    remoteButton("Silenciar", symbol: "speaker.slash.fill", key: .volumeMute)
                    remoteButton("Vol +", symbol: "speaker.wave.3.fill", key: .volumeUp)
                }

                HStack(spacing: 12) {
                    remoteButton("Anterior", symbol: "backward.fill", key: .mediaPrevious)
                    remoteButton("Play/Pausa", symbol: "playpause.fill", key: .mediaPlayPause)
                    remoteButton("Siguiente", symbol: "forward.fill", key: .mediaNext)
                }

                HStack(spacing: 12) {
                    remoteButton("Brillo -", symbol: "sun.min", key: .brightnessDown)
                    remoteButton("Brillo +", symbol: "sun.max", key: .brightnessUp)
                }
            }
            .padding(6)
        }
    }

    private var statusBarAndInputSection: some View {
        GroupBox("Barra de Estado y Envío de Texto") {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    Button {
                        Task { await runStatusBar("expand-notifications", label: "Notificaciones desplegadas") }
                    } label: {
                        Label("Notificaciones", systemImage: "bell.badge")
                            .frame(maxWidth: .infinity)
                    }

                    Button {
                        Task { await runStatusBar("expand-settings", label: "Ajustes rápidos desplegados") }
                    } label: {
                        Label("Ajustes Rápidos", systemImage: "switch.2")
                            .frame(maxWidth: .infinity)
                    }

                    Button {
                        Task { await runStatusBar("collapse", label: "Barra contraída") }
                    } label: {
                        Label("Contraer", systemImage: "chevron.up.2")
                            .frame(maxWidth: .infinity)
                    }
                }

                Divider()

                HStack(spacing: 8) {
                    TextField("Escribir texto en el dispositivo…", text: $inputText)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit {
                            Task { await sendText() }
                        }

                    Button("Enviar") {
                        Task { await sendText() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(inputText.isEmpty)
                }
            }
            .padding(6)
        }
    }

    private var rebootSection: some View {
        GroupBox("Opciones de Reinicio (adb reboot)") {
            HStack(spacing: 10) {
                Button("Reiniciar Sistema") {
                    Task { await reboot(mode: nil) }
                }
                .frame(maxWidth: .infinity)

                Button("Modo Recovery") {
                    Task { await reboot(mode: "recovery") }
                }
                .frame(maxWidth: .infinity)

                Button("Modo Bootloader") {
                    Task { await reboot(mode: "bootloader") }
                }
                .frame(maxWidth: .infinity)
            }
            .padding(6)
        }
    }

    // MARK: - Helpers

    private func remoteButton(
        _ title: String,
        symbol: String,
        key: AndroidKeyEvent,
        tint: Color? = nil
    ) -> some View {
        Button {
            Task { await sendKey(key, label: title) }
        } label: {
            VStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.headline)
                Text(title)
                    .font(.caption2)
            }
            .frame(maxWidth: .infinity, minHeight: 42)
        }
        .buttonStyle(.bordered)
        .tint(tint)
    }

    private func sendKey(_ key: AndroidKeyEvent, label: String) async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        do {
            try await workspace.client.sendKeyEvent(key, adbPath: adbPath, deviceSerial: device.id)
            statusMessage = "Enviado: \(label) (keycode \(key.rawValue))"
            isError = false
        } catch {
            statusMessage = error.localizedDescription
            isError = true
        }
    }

    private func runStatusBar(_ action: String, label: String) async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        do {
            try await workspace.client.setStatusBarExpanded(action, adbPath: adbPath, deviceSerial: device.id)
            statusMessage = label
            isError = false
        } catch {
            statusMessage = error.localizedDescription
            isError = true
        }
    }

    private func sendText() async {
        guard let adbPath = workspace.settings.resolvedADBPath, !inputText.isEmpty else { return }
        let textToSend = inputText
        do {
            try await workspace.client.sendInputText(textToSend, adbPath: adbPath, deviceSerial: device.id)
            statusMessage = "Texto enviado al dispositivo."
            isError = false
            inputText = ""
        } catch {
            statusMessage = error.localizedDescription
            isError = true
        }
    }

    private func reboot(mode: String?) async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        do {
            try await workspace.client.rebootDevice(mode: mode, adbPath: adbPath, deviceSerial: device.id)
            statusMessage = "Comando de reinicio enviado."
            isError = false
        } catch {
            statusMessage = error.localizedDescription
            isError = true
        }
    }
}

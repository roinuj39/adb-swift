import SwiftUI

struct DeviceManagerSheet: View {
    @Bindable var workspace: ADBWorkspaceState
    @Environment(\.dismiss) private var dismiss

    @State private var connectAddress: String = ""
    @State private var pairAddress: String = ""
    @State private var pairCode: String = ""
    @State private var tcpipPort: String = "5555"
    @State private var operationFeedback: String?
    @State private var isErrorFeedback: Bool = false
    @State private var isRunningAction: Bool = false

    var body: some View {
        NavigationStack {
            Form {
                connectedDevicesSection
                wirelessConnectSection
                wirelessPairSection
                avdManagerSection

                if let operationFeedback {
                    Section {
                        Label(
                            operationFeedback,
                            systemImage: isErrorFeedback ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
                        )
                        .foregroundStyle(isErrorFeedback ? .red : .green)
                        .font(.callout)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Gestor de Dispositivos y AVD")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cerrar") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task {
                            await workspace.refreshEnvironmentAndDevices()
                        }
                    } label: {
                        Label("Actualizar", systemImage: "arrow.clockwise")
                    }
                    .disabled(workspace.isRefreshing || isRunningAction)
                }
            }
        }
        .frame(minWidth: 560, minHeight: 520)
    }

    private var connectedDevicesSection: some View {
        Section("Dispositivos Detectados (\(workspace.devices.count))") {
            if workspace.devices.isEmpty {
                ContentUnavailableView(
                    "Sin dispositivos conectados",
                    systemImage: "cable.connector.slash",
                    description: Text("Conecta un teléfono Android por USB con Depuración USB activa o usa la conexión inalámbrica abajo.")
                )
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            } else {
                ForEach(workspace.devices) { device in
                    HStack(spacing: 12) {
                        Image(systemName: device.systemIconName)
                            .font(.title3)
                            .foregroundStyle(device.state.isReady ? .green : .orange)
                            .frame(width: 24)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(device.displayName)
                                    .font(.headline)
                                Text(device.connectionBadgeText)
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(.quaternary, in: Capsule())
                            }
                            Text("\(device.id) • \(device.state.displayTitle)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        if !device.isWireless && !device.isEmulator && device.state.isReady {
                            Button("Activar TCP/IP") {
                                Task {
                                    await enableTCPIP(for: device)
                                }
                            }
                            .controlSize(.small)
                            .disabled(isRunningAction)
                        }

                        if device.isWireless {
                            Button("Desconectar", role: .destructive) {
                                Task {
                                    await disconnect(hostPort: device.id)
                                }
                            }
                            .controlSize(.small)
                            .disabled(isRunningAction)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private var wirelessConnectSection: some View {
        Section("Conexión Inalámbrica (adb connect)") {
            HStack {
                TextField("Dirección IP:Puerto (ej. 192.168.1.45:5555)", text: $connectAddress)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        Task { await connectWireless() }
                    }

                Button("Conectar") {
                    Task { await connectWireless() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(connectAddress.trimmingCharacters(in: .whitespaces).isEmpty || isRunningAction)
            }
        }
    }

    private var wirelessPairSection: some View {
        Section("Emparejamiento Android 11+ (adb pair)") {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    TextField("IP:Puerto de emparejamiento (ej. 192.168.1.45:39123)", text: $pairAddress)
                        .textFieldStyle(.roundedBorder)

                    TextField("Código (6 dígitos)", text: $pairCode)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 140)

                    Button("Emparejar") {
                        Task { await pairWireless() }
                    }
                    .disabled(
                        pairAddress.trimmingCharacters(in: .whitespaces).isEmpty ||
                        pairCode.trimmingCharacters(in: .whitespaces).isEmpty ||
                        isRunningAction
                    )
                }
                Text("En tu Android ve a Opciones de desarrollador → Depuración inalámbrica → Vincular dispositivo con código de vinculación.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var avdManagerSection: some View {
        Section("Emuladores Android (AVD Manager)") {
            if workspace.settings.resolvedEmulatorPath == nil {
                Text("No se detectó el binario 'emulator' del SDK de Android. Puedes configurarlo en Ajustes.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if workspace.availableAVDs.isEmpty {
                Text("No se encontraron imágenes AVD creadas en este Mac.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(workspace.availableAVDs, id: \.self) { avdName in
                    HStack {
                        Label(avdName, systemImage: "desktopcomputer.and.iphone")
                        Spacer()
                        Button("Iniciar") {
                            launchAVD(name: avdName, wipeData: false)
                        }
                        .controlSize(.small)

                        Button("Wipe & Iniciar") {
                            launchAVD(name: avdName, wipeData: true)
                        }
                        .controlSize(.small)
                    }
                }
            }
        }
    }

    // MARK: - Actions

    private func connectWireless() async {
        let target = connectAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return }
        isRunningAction = true
        defer { isRunningAction = false }

        do {
            let output = try await workspace.connectWireless(hostPort: target)
            operationFeedback = output
            isErrorFeedback = output.localizedCaseInsensitiveContains("failed") || output.localizedCaseInsensitiveContains("cannot")
            if !isErrorFeedback {
                connectAddress = ""
            }
        } catch {
            operationFeedback = error.localizedDescription
            isErrorFeedback = true
        }
    }

    private func disconnect(hostPort: String) async {
        isRunningAction = true
        defer { isRunningAction = false }
        do {
            let output = try await workspace.disconnectWireless(hostPort: hostPort)
            operationFeedback = output
            isErrorFeedback = false
        } catch {
            operationFeedback = error.localizedDescription
            isErrorFeedback = true
        }
    }

    private func pairWireless() async {
        let target = pairAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        let code = pairCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty, !code.isEmpty else { return }
        isRunningAction = true
        defer { isRunningAction = false }

        do {
            let output = try await workspace.pairWireless(hostPort: target, code: code)
            operationFeedback = output
            isErrorFeedback = output.localizedCaseInsensitiveContains("failed") || output.localizedCaseInsensitiveContains("error")
            if !isErrorFeedback {
                pairCode = ""
            }
        } catch {
            operationFeedback = error.localizedDescription
            isErrorFeedback = true
        }
    }

    private func enableTCPIP(for device: ADBDevice) async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        isRunningAction = true
        defer { isRunningAction = false }

        do {
            let msg = try await workspace.client.enableTCPIPMode(port: 5555, deviceSerial: device.id, adbPath: adbPath)
            operationFeedback = "Modo TCP/IP activado en puerto 5555 (\(msg)). Ahora puedes conectar por IP."
            isErrorFeedback = false
            await workspace.refreshEnvironmentAndDevices()
        } catch {
            operationFeedback = error.localizedDescription
            isErrorFeedback = true
        }
    }

    private func launchAVD(name: String, wipeData: Bool) {
        do {
            try workspace.launchEmulator(name: name, wipeData: wipeData)
            operationFeedback = "Lanzando emulador '\(name)'…"
            isErrorFeedback = false
        } catch {
            operationFeedback = error.localizedDescription
            isErrorFeedback = true
        }
    }
}

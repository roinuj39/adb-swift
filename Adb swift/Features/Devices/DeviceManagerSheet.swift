import SwiftUI
import CoreImage.CIFilterBuiltins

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
    @State private var qrImage: NSImage?
    @State private var qrStatus: String?
    @State private var qrTask: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            Form {
                connectedDevicesSection
                wirelessConnectSection
                qrPairSection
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
            .onDisappear { qrTask?.cancel() }
            .navigationTitle("Device & AVD Manager")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task {
                            await workspace.refreshEnvironmentAndDevices()
                        }
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .disabled(workspace.isRefreshing || isRunningAction)
                }
            }
        }
        .frame(minWidth: 560, minHeight: 520)
    }

    private var connectedDevicesSection: some View {
        Section("Detected Devices (\(workspace.devices.count))") {
            if workspace.devices.isEmpty {
                ContentUnavailableView(
                    "No Devices Connected",
                    systemImage: "cable.connector.slash",
                    description: Text("Connect an Android phone via USB with USB debugging enabled, or use the wireless connection below.")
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
                            Button("Enable TCP/IP") {
                                Task {
                                    await enableTCPIP(for: device)
                                }
                            }
                            .controlSize(.small)
                            .disabled(isRunningAction)
                        }

                        if device.isWireless {
                            Button("Disconnect", role: .destructive) {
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
        Section("Wireless Connection (adb connect)") {
            HStack {
                TextField("IP Address:Port (e.g. 192.168.1.45:5555)", text: $connectAddress)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        Task { await connectWireless() }
                    }

                Button("Connect") {
                    Task { await connectWireless() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(connectAddress.trimmingCharacters(in: .whitespaces).isEmpty || isRunningAction)
            }
        }
    }

    private var qrPairSection: some View {
        Section("Pair with QR Code (Android 11+)") {
            HStack(alignment: .top, spacing: 16) {
                if let qrImage {
                    Image(nsImage: qrImage)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 180, height: 180)
                        .padding(8)
                        .background(.white, in: RoundedRectangle(cornerRadius: 8))
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text("On your Android, go to Developer options → Wireless debugging → Pair device with QR code, and scan this code. The phone must be on the same network as this Mac.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button(qrImage == nil ? "Show QR Code" : "New QR Code") { startQRPairing() }
                        .disabled(workspace.settings.resolvedADBPath == nil)
                    if let qrStatus {
                        Text(qrStatus).font(.callout)
                    }
                }
            }
        }
    }

    private var wirelessPairSection: some View {
        Section("Android 11+ Pairing (adb pair)") {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    TextField("Pairing IP:Port (e.g. 192.168.1.45:39123)", text: $pairAddress)
                        .textFieldStyle(.roundedBorder)

                    TextField("Code (6 digits)", text: $pairCode)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 140)

                    Button("Pair") {
                        Task { await pairWireless() }
                    }
                    .disabled(
                        pairAddress.trimmingCharacters(in: .whitespaces).isEmpty ||
                        pairCode.trimmingCharacters(in: .whitespaces).isEmpty ||
                        isRunningAction
                    )
                }
                Text("On your Android, go to Developer options → Wireless debugging → Pair device with pairing code.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var avdManagerSection: some View {
        Section("Android Emulators (AVD Manager)") {
            if workspace.settings.resolvedEmulatorPath == nil {
                Text("The Android SDK 'emulator' binary was not detected. You can set it in Settings.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if workspace.availableAVDs.isEmpty {
                Text("No AVD images were found on this Mac.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(workspace.availableAVDs, id: \.self) { avdName in
                    HStack {
                        Label(avdName, systemImage: "desktopcomputer.and.iphone")
                        Spacer()
                        Button("Start") {
                            launchAVD(name: avdName, wipeData: false)
                        }
                        .controlSize(.small)

                        Button("Wipe & Start") {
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

    /// Same flow as Android Studio: show `WIFI:T:ADB;S:<name>;P:<password>;;`, wait for the phone to
    /// advertise `<name>` as `_adb-tls-pairing._tcp` over mDNS, then `adb pair` with the password.
    private func startQRPairing() {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        qrTask?.cancel()
        let name = "adbswift-" + Self.randomToken(8)
        let password = Self.randomToken(10)
        qrImage = Self.qrCode("WIFI:T:ADB;S:\(name);P:\(password);;")
        qrStatus = String(localized: "Waiting for the phone to scan the code…")

        qrTask = Task {
            // ponytail: polls adb's own mDNS browser once a second instead of running a Bonjour browser in-app.
            let deadline = Date().addingTimeInterval(120)
            while !Task.isCancelled, Date() < deadline {
                let out = (try? await workspace.client.runADB(adbPath: adbPath, arguments: ["mdns", "services"])) ?? ""
                if let hostPort = Self.pairingHostPort(in: out, serviceName: name) {
                    qrStatus = String(localized: "Pairing with \(hostPort)…")
                    do {
                        let result = try await workspace.pairWireless(hostPort: hostPort, code: password)
                        guard result.localizedCaseInsensitiveContains("success") else {
                            qrStatus = String(localized: "Pairing failed: \(result)")
                            return
                        }
                        qrImage = nil
                        qrStatus = String(localized: "Paired. The phone will connect in a few seconds.")
                        // adb auto-connects paired devices once they advertise _adb-tls-connect.
                        try? await Task.sleep(for: .seconds(3))
                        await workspace.refreshEnvironmentAndDevices()
                    } catch {
                        qrStatus = error.localizedDescription
                    }
                    return
                }
                try? await Task.sleep(for: .seconds(1))
            }
            if !Task.isCancelled {
                qrImage = nil
                qrStatus = String(localized: "The QR code expired. Generate a new one.")
            }
        }
    }

    /// Finds `<serviceName>  _adb-tls-pairing._tcp  ip:port` in `adb mdns services` output.
    static func pairingHostPort(in output: String, serviceName: String) -> String? {
        for line in output.split(whereSeparator: \.isNewline) {
            let parts = line.split(whereSeparator: \.isWhitespace).map(String.init)
            if parts.count >= 3, parts[0] == serviceName, parts[1].hasPrefix("_adb-tls-pairing") {
                return parts.last
            }
        }
        return nil
    }

    private static func randomToken(_ length: Int) -> String {
        String((0..<length).map { _ in "abcdefghijklmnopqrstuvwxyz0123456789".randomElement()! })
    }

    private static func qrCode(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        guard let output = filter.outputImage else { return nil }
        let rep = NSCIImageRep(ciImage: output.transformed(by: CGAffineTransform(scaleX: 10, y: 10)))
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }

    private func enableTCPIP(for device: ADBDevice) async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        isRunningAction = true
        defer { isRunningAction = false }

        do {
            let msg = try await workspace.client.enableTCPIPMode(port: 5555, deviceSerial: device.id, adbPath: adbPath)
            operationFeedback = String(localized: "TCP/IP mode enabled on port 5555 (\(msg)). You can now connect by IP.")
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
            operationFeedback = String(localized: "Launching emulator '\(name)'…")
            isErrorFeedback = false
        } catch {
            operationFeedback = error.localizedDescription
            isErrorFeedback = true
        }
    }
}

import Foundation
import Observation

@Observable
final class ADBWorkspaceState {
    var settings = AppSettings()
    let client = ADBClient.shared

    var devices: [ADBDevice] = []
    var selectedDeviceID: String?
    var selectedPanel: AppPanel = .overview

    var adbVersion: String?
    var availableAVDs: [String] = []
    var isRefreshing: Bool = false

    /// Short-lived confirmation shown at the bottom of the window (restart, emulator launch…).
    var statusBannerMessage: String?
    /// Last ADB failure; stays visible until the next successful refresh or the user dismisses it.
    var lastErrorMessage: String?

    /// Driven from the toolbar and the Devices menu command.
    var isShowingDeviceManager = false

    /// Live logcat and shell state per device, kept while the user visits other panels.
    /// Not observed: panels create their session lazily while building their body, and the
    /// sessions are observable themselves, so inserting one must not invalidate the view.
    @ObservationIgnored private(set) var logcatSessions: [String: LogcatSession] = [:]
    @ObservationIgnored private(set) var shellSessions: [String: ShellSession] = [:]

    private var monitorTask: Task<Void, Never>?
    @ObservationIgnored private var statusDismissTask: Task<Void, Never>?

    /// Called with ready devices that appeared/disappeared; isInitial is true for the first device list.
    @ObservationIgnored var onReadyDevicesChanged: ((_ added: [ADBDevice], _ removed: [ADBDevice], _ isInitial: Bool) -> Void)?
    @ObservationIgnored private var hasLoadedDevices = false

    var selectedDevice: ADBDevice? {
        guard let selectedDeviceID else { return nil }
        return devices.first(where: { $0.id == selectedDeviceID })
    }

    var readyDevices: [ADBDevice] {
        devices.filter { $0.state.isReady }
    }

    var isADBConfigured: Bool {
        settings.resolvedADBPath != nil
    }

    // MARK: - Per-device sessions

    func logcatSession(for device: ADBDevice) -> LogcatSession {
        if let session = logcatSessions[device.id] { return session }
        let session = LogcatSession(serial: device.id)
        logcatSessions[device.id] = session
        return session
    }

    func shellSession(for device: ADBDevice) -> ShellSession {
        if let session = shellSessions[device.id] { return session }
        let session = ShellSession(serial: device.id)
        shellSessions[device.id] = session
        return session
    }

    private func dropSessions(notIn serials: Set<String>) {
        for (serial, session) in logcatSessions where !serials.contains(serial) {
            session.stop()
            logcatSessions[serial] = nil
        }
        for serial in shellSessions.keys where !serials.contains(serial) {
            shellSessions[serial] = nil
        }
    }

    // MARK: - Monitoring

    func startMonitoring() {
        guard monitorTask == nil else { return }
        monitorTask = Task { [weak self] in
            guard let self else { return }
            await self.refreshEnvironmentAndDevices()

            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2.5))
                guard !Task.isCancelled else { break }
                if self.settings.autoRefreshDevices {
                    await self.refreshDevicesSilently()
                }
            }
        }
    }

    func stopMonitoring() {
        monitorTask?.cancel()
        monitorTask = nil
    }

    func refreshEnvironmentAndDevices() async {
        settings.revalidateToolPaths()
        guard let adbPath = settings.resolvedADBPath else {
            adbVersion = nil
            devices = []
            selectedDeviceID = nil
            lastErrorMessage = ADBError.binaryNotFound(searchedPaths: settings.candidateADBPaths).localizedDescription
            return
        }

        isRefreshing = true
        defer { isRefreshing = false }

        do {
            async let versionResult = client.fetchVersion(adbPath: adbPath)
            async let devicesResult = client.listDevices(adbPath: adbPath)

            let (ver, listedDevices) = try await (versionResult, devicesResult)
            self.adbVersion = ver
            self.lastErrorMessage = nil
            updateDevicesList(listedDevices)
        } catch {
            self.lastErrorMessage = error.localizedDescription
        }

        if let emulatorPath = settings.resolvedEmulatorPath {
            if let avds = try? await client.listAVDs(emulatorPath: emulatorPath) {
                self.availableAVDs = avds
            }
        } else {
            availableAVDs = []
        }
    }

    func refreshDevicesSilently() async {
        guard let adbPath = settings.resolvedADBPath else { return }
        do {
            let listedDevices = try await client.listDevices(adbPath: adbPath)
            if lastErrorMessage != nil {
                lastErrorMessage = nil
            }
            updateDevicesList(listedDevices)
        } catch {
            // Keep existing state on transient background poll error
        }
    }

    private func updateDevicesList(_ newDevices: [ADBDevice]) {
        let oldReady = devices.filter { $0.state.isReady }
        let newReady = newDevices.filter { $0.state.isReady }
        if devices != newDevices {
            devices = newDevices
        }
        dropSessions(notIn: Set(newDevices.map(\.id)))

        let added = newReady.filter { device in !oldReady.contains { $0.id == device.id } }
        let removed = oldReady.filter { device in !newReady.contains { $0.id == device.id } }
        if !added.isEmpty || !removed.isEmpty {
            onReadyDevicesChanged?(added, removed, !hasLoadedDevices)
        }
        hasLoadedDevices = true

        // Preserve current selection if still connected; otherwise auto-select the first ready device (or first attached device)
        if let currentID = selectedDeviceID, newDevices.contains(where: { $0.id == currentID }) {
            return
        }

        if let firstReady = newDevices.first(where: { $0.state.isReady }) {
            selectedDeviceID = firstReady.id
        } else {
            selectedDeviceID = newDevices.first?.id
        }
    }

    // MARK: - Status

    /// Shows a confirmation at the bottom of the window that goes away on its own.
    func showStatus(_ message: String, autoDismissAfter seconds: Double = 4) {
        statusBannerMessage = message
        statusDismissTask?.cancel()
        statusDismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self, self.statusBannerMessage == message else { return }
            self.statusBannerMessage = nil
        }
    }

    // MARK: - Actions

    func restartADBServer() async {
        guard let adbPath = settings.resolvedADBPath else { return }
        isRefreshing = true
        statusBannerMessage = String(localized: "Restarting ADB server…")
        defer { isRefreshing = false }

        do {
            try await client.restartServer(adbPath: adbPath)
            showStatus(String(localized: "ADB server restarted successfully."))
            await refreshEnvironmentAndDevices()
        } catch {
            lastErrorMessage = error.localizedDescription
            statusBannerMessage = nil
        }
    }

    func connectWireless(hostPort: String) async throws -> String {
        guard let adbPath = settings.resolvedADBPath else {
            throw ADBError.binaryNotFound(searchedPaths: settings.candidateADBPaths)
        }
        let message = try await client.connectWireless(hostPort: hostPort, adbPath: adbPath)
        await refreshEnvironmentAndDevices()
        return message
    }

    func disconnectWireless(hostPort: String) async throws -> String {
        guard let adbPath = settings.resolvedADBPath else {
            throw ADBError.binaryNotFound(searchedPaths: settings.candidateADBPaths)
        }
        let message = try await client.disconnectWireless(hostPort: hostPort, adbPath: adbPath)
        await refreshEnvironmentAndDevices()
        return message
    }

    func pairWireless(hostPort: String, code: String) async throws -> String {
        guard let adbPath = settings.resolvedADBPath else {
            throw ADBError.binaryNotFound(searchedPaths: settings.candidateADBPaths)
        }
        let message = try await client.pairWireless(hostPort: hostPort, code: code, adbPath: adbPath)
        await refreshEnvironmentAndDevices()
        return message
    }

    func enableTCPIPOnSelectedDevice(port: Int = 5555) async throws -> String {
        guard let adbPath = settings.resolvedADBPath else {
            throw ADBError.binaryNotFound(searchedPaths: settings.candidateADBPaths)
        }
        guard let device = selectedDevice else {
            throw ADBError.noDeviceSelected
        }
        let message = try await client.enableTCPIPMode(port: port, deviceSerial: device.id, adbPath: adbPath)
        await refreshEnvironmentAndDevices()
        return message
    }

    func launchEmulator(name: String, wipeData: Bool = false) throws {
        guard let emulatorPath = settings.resolvedEmulatorPath else {
            throw ADBError.processLaunchFailed(reason: String(localized: "The 'emulator' binary from the Android SDK was not found."))
        }
        try client.launchAVD(name: name, wipeData: wipeData, emulatorPath: emulatorPath)
        showStatus(String(localized: "Starting emulator '\(name)'…"), autoDismissAfter: 8)
    }
}

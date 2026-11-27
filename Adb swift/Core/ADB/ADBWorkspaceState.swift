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
    var statusBannerMessage: String?
    var lastErrorMessage: String?

    private var monitorTask: Task<Void, Never>?

    /// Called with ready devices that appeared/disappeared; isInitial is true for the first device list.
    @ObservationIgnored var onReadyDevicesChanged: ((_ added: [ADBDevice], _ removed: [ADBDevice], _ isInitial: Bool) -> Void)?
    @ObservationIgnored private var hasLoadedDevices = false

    var selectedDevice: ADBDevice? {
        guard let selectedDeviceID else { return nil }
        return devices.first(where: { $0.id == selectedDeviceID })
    }

    var isADBConfigured: Bool {
        settings.resolvedADBPath != nil
    }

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

    func restartADBServer() async {
        guard let adbPath = settings.resolvedADBPath else { return }
        isRefreshing = true
        statusBannerMessage = String(localized: "Restarting ADB server…")
        defer { isRefreshing = false }

        do {
            try await client.restartServer(adbPath: adbPath)
            statusBannerMessage = String(localized: "ADB server restarted successfully.")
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
        statusBannerMessage = String(localized: "Starting emulator '\(name)'…")
    }
}

import AppKit
import SwiftUI

struct OverviewPanelView: View {
    @Bindable var workspace: ADBWorkspaceState
    let device: ADBDevice

    @State private var overview: DeviceOverviewInfo?
    @State private var portRulesCount: Int = 0
    @State private var isLoading: Bool = false
    @State private var isTogglingRoot: Bool = false
    @State private var errorMessage: String?
    @State private var bannerMessage: String?
    @State private var copiedFieldTitle: String?

    @State private var isShowingPortMapping = false
    @State private var isShowingRemoteController = false

    private let gridColumns = [
        GridItem(.adaptive(minimum: 230, maximum: 360), spacing: 14)
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                quickActionsHeader

                if let bannerMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "info.circle.fill")
                            .foregroundStyle(.blue)
                        Text(bannerMessage)
                            .font(.callout)
                        Spacer()
                        Button {
                            self.bannerMessage = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(10)
                    .background(.blue.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                }

                if let errorMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                        Text(errorMessage)
                            .font(.callout)
                        Spacer()
                        Button("Retry") {
                            Task { await loadOverview() }
                        }
                        .controlSize(.small)
                    }
                    .padding(10)
                    .background(.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                }

                if let info = overview {
                    resourceGaugesSection(info: info)
                    specificationsGridSection(info: info)
                } else if isLoading {
                    VStack(spacing: 12) {
                        ProgressView()
                            .controlSize(.large)
                        Text("Reading properties of \(device.displayName)…")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 280)
                }
            }
            .padding(24)
        }
        .sheet(isPresented: $isShowingPortMapping) {
            PortMappingSheet(workspace: workspace, device: device) { updatedRules in
                portRulesCount = updatedRules.count
            }
        }
        .sheet(isPresented: $isShowingRemoteController) {
            RemoteControllerSheet(workspace: workspace, device: device)
        }
        .task(id: device.id) {
            await loadOverview()
        }
    }

    // MARK: - Top Quick Actions Bar

    private var quickActionsHeader: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(overview?.marketName ?? device.displayName)
                        .font(.title2.bold())

                    if let info = overview {
                        Text(info.isRootSession ? "ROOT" : "SHELL")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(info.isRootSession ? .orange : .secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(
                                (info.isRootSession ? Color.orange : Color.secondary).opacity(0.15),
                                in: Capsule()
                            )
                    }
                }
                Text("Click any card to copy its value to the clipboard.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                isShowingRemoteController = true
            } label: {
                Label("Remote Control", systemImage: "dpad")
            }

            Button {
                isShowingPortMapping = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.left.arrow.right")
                    Text("Ports")
                    if portRulesCount > 0 {
                        Text("\(portRulesCount)")
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(.tint.opacity(0.2), in: Capsule())
                    }
                }
            }

            Button {
                Task { await toggleRootMode() }
            } label: {
                Label(
                    (overview?.isRootSession == true) ? "Exit Root" : "Root Mode",
                    systemImage: (overview?.isRootSession == true) ? "lock.open.fill" : "lock.fill"
                )
            }
            .disabled(isTogglingRoot || isLoading)

            Button {
                workspace.selectedPanel = .screenshot
            } label: {
                Label("Screenshot", systemImage: "camera.viewfinder")
            }

            Button {
                workspace.selectedPanel = .shell
            } label: {
                Label("Terminal", systemImage: "terminal")
            }

            Button {
                Task { await loadOverview() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .help("Refresh device information")
            .disabled(isLoading)
        }
    }

    // MARK: - Storage, Memory & Battery Gauges

    private func resourceGaugesSection(info: DeviceOverviewInfo) -> some View {
        HStack(spacing: 14) {
            usageGaugeCard(
                title: String(localized: "Storage (/data)"),
                symbol: "internaldrive.fill",
                tint: .blue,
                usedText: formatBytes(info.storageUsedBytes),
                totalText: formatBytes(info.storageTotalBytes),
                fraction: info.storageUsageFraction,
                copyValue: "\(formatBytes(info.storageUsedBytes)) / \(formatBytes(info.storageTotalBytes))"
            )

            usageGaugeCard(
                title: String(localized: "RAM"),
                symbol: "memorychip.fill",
                tint: .purple,
                usedText: formatBytes(info.memoryUsedBytes),
                totalText: formatBytes(info.memoryTotalBytes),
                fraction: info.memoryUsageFraction,
                copyValue: "\(formatBytes(info.memoryUsedBytes)) / \(formatBytes(info.memoryTotalBytes))"
            )

            batteryCard(info: info)
        }
    }

    private func usageGaugeCard(
        title: String,
        symbol: String,
        tint: Color,
        usedText: String,
        totalText: String,
        fraction: Double,
        copyValue: String
    ) -> some View {
        let percentage = Int((fraction * 100).rounded())
        return Button {
            copyToPasteboard(title: title, value: copyValue)
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(title, systemImage: symbol)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                    if copiedFieldTitle == title {
                        Text("Copied")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.green)
                    } else {
                        Text("\(percentage)%")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(tint)
                    }
                }

                ProgressView(value: fraction)
                    .tint(tint)

                HStack {
                    Text("Used: \(usedText)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("Total: \(totalText)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }

    private func batteryCard(info: DeviceOverviewInfo) -> some View {
        let level = info.batteryLevel ?? 0
        let fraction = Double(level) / 100.0
        let tempString = info.batteryTemperatureCelsius.map { String(format: "%.1f °C", $0) } ?? "-"
        let copyVal = "\(level)% (\(info.batteryStatus), \(tempString))"
        let batteryTitle = String(localized: "Battery")

        return Button {
            copyToPasteboard(title: batteryTitle, value: copyVal)
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Battery", systemImage: "battery.100percent")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                    if copiedFieldTitle == batteryTitle {
                        Text("Copied")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.green)
                    } else {
                        Text(info.batteryLevel != nil ? "\(level)%" : "-")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.green)
                    }
                }

                ProgressView(value: fraction)
                    .tint(level < 20 ? .red : .green)

                HStack {
                    Text(info.batteryStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("Temp: \(tempString)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Specifications Cards Grid

    private func specificationsGridSection(info: DeviceOverviewInfo) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Device Specifications")
                .font(.headline)

            LazyVGrid(columns: gridColumns, spacing: 12) {
                specCard(title: String(localized: "Device Name"), value: info.deviceName, symbol: "iphone")
                specCard(title: String(localized: "Brand / Manufacturer"), value: "\(info.brand) (\(info.manufacturer))", symbol: "building.2")
                specCard(title: String(localized: "Marketing Name"), value: info.marketName, symbol: "tag")
                specCard(title: String(localized: "Model"), value: info.model, symbol: "cpu")
                specCard(title: String(localized: "Serial Number"), value: info.serialNumber, symbol: "barcode")
                specCard(title: String(localized: "Android Version"), value: "Android \(info.androidVersion) (API \(info.sdkVersion))", symbol: "gear.badge")
                specCard(title: String(localized: "Security Patch"), value: info.securityPatch, symbol: "checkmark.shield")
                specCard(title: String(localized: "Processor / SoC"), value: info.processorSoC, symbol: "memorychip")
                specCard(title: String(localized: "CPU Architecture"), value: String(localized: "\(info.cpuABI) • \(info.cpuCoresCount) cores"), symbol: "square.grid.3x3.topleft.filled")
                specCard(title: String(localized: "Screen Resolution"), value: info.screenResolution, symbol: "rectangle.arrowtriangle.2.outward")
                specCard(title: String(localized: "Density (DPI)"), value: info.screenDensity, symbol: "viewfinder")
                specCard(title: String(localized: "Wi-Fi IP Address"), value: info.wifiIPAddress ?? String(localized: "Not connected"), symbol: "wifi")
            }
        }
    }

    private func specCard(title: String, value: String, symbol: String) -> some View {
        Button {
            copyToPasteboard(title: title, value: value)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label(title, systemImage: symbol)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    if copiedFieldTitle == title {
                        Text("Copied")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.green)
                    } else {
                        Image(systemName: "doc.on.doc")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }

                Text(value)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Actions

    private func loadOverview() async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            async let overviewTask = workspace.client.fetchDeviceOverview(adbPath: adbPath, deviceSerial: device.id)
            async let rulesTask = try? workspace.client.listPortMappings(adbPath: adbPath, deviceSerial: device.id)

            let (fetchedOverview, rules) = try await (overviewTask, rulesTask)
            self.overview = fetchedOverview
            self.portRulesCount = rules?.count ?? 0
        } catch {
            self.errorMessage = error.localizedDescription
        }
    }

    private func toggleRootMode() async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        let targetRoot = !(overview?.isRootSession ?? false)
        isTogglingRoot = true
        defer { isTogglingRoot = false }

        do {
            let output = try await workspace.client.setRootMode(
                enabled: targetRoot,
                adbPath: adbPath,
                deviceSerial: device.id
            )
            bannerMessage = output.isEmpty
                ? (targetRoot ? String(localized: "Requesting root mode…") : String(localized: "Switching back to non-root mode…"))
                : output
            try? await Task.sleep(for: .seconds(1.2))
            await loadOverview()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func copyToPasteboard(title: String, value: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        copiedFieldTitle = title
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            if copiedFieldTitle == title {
                copiedFieldTitle = nil
            }
        }
    }

    private func formatBytes(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "0 GB" }
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useGB, .useMB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
}

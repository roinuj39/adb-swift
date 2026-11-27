import Charts
import SwiftUI

struct PerformancePanelView: View {
    @Bindable var workspace: ADBWorkspaceState
    let device: ADBDevice

    @State private var samples: [PerformanceDataPoint] = []
    @State private var previousTicks: CPUTickSnapshot?
    @State private var isMonitoring: Bool = true
    @State private var errorMessage: String?

    private let maxSamples = 60

    var latestSample: PerformanceDataPoint? {
        samples.last
    }

    var body: some View {
        VStack(spacing: 0) {
            topControlBar
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let errorMessage {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.red)
                            Text(errorMessage)
                                .font(.caption)
                            Spacer()
                        }
                        .padding(10)
                        .background(.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                    }

                    summaryCardsRow
                    cpuChartSection
                    memoryChartSection
                }
                .padding(24)
            }
        }
        .task(id: "\(device.id):\(isMonitoring)") {
            guard isMonitoring else { return }
            while !Task.isCancelled && isMonitoring {
                await sampleOnce()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private var topControlBar: some View {
        HStack(spacing: 12) {
            Button {
                isMonitoring.toggle()
            } label: {
                Label(
                    isMonitoring ? "Pause Telemetry" : "Resume Telemetry",
                    systemImage: isMonitoring ? "pause.fill" : "play.fill"
                )
            }
            .buttonStyle(.borderedProminent)
            .tint(isMonitoring ? .accentColor : .orange)

            Button {
                samples.removeAll()
                previousTicks = nil
            } label: {
                Label("Reset Charts", systemImage: "trash")
            }

            Spacer()

            if isMonitoring {
                HStack(spacing: 6) {
                    Circle()
                        .fill(.green)
                        .frame(width: 8, height: 8)
                    Text("Live sampling (1 Hz)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }

    // MARK: - Summary Cards

    private var summaryCardsRow: some View {
        HStack(spacing: 14) {
            metricCard(
                title: "CPU Usage",
                value: latestSample.map { String(format: "%.1f%%", $0.cpuPercent) } ?? "--",
                subtitle: String(localized: "Load avg: \(latestSample?.loadAverage ?? "-")"),
                symbol: "cpu",
                tint: .blue
            )

            metricCard(
                title: "Active RAM",
                value: latestSample.map { String(format: "%.1f%%", $0.memoryPercent) } ?? "--",
                subtitle: latestSample.map {
                    "\(ByteCountFormatter.string(fromByteCount: $0.memoryUsedBytes, countStyle: .memory)) / \(ByteCountFormatter.string(fromByteCount: $0.memoryTotalBytes, countStyle: .memory))"
                } ?? "--",
                symbol: "memorychip",
                tint: .purple
            )

            metricCard(
                title: "Battery Temperature",
                value: latestSample?.batteryTempCelsius.map { String(format: "%.1f °C", $0) } ?? "--",
                subtitle: String(localized: "System thermal sensor"),
                symbol: "thermometer.medium",
                tint: .orange
            )
        }
    }

    private func metricCard(
        title: LocalizedStringKey,
        value: String,
        subtitle: String,
        symbol: String,
        tint: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: symbol)
                .font(.caption)
                .foregroundStyle(.secondary)

            Text(value)
                .font(.system(size: 26, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(tint)

            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
    }

    // MARK: - Swift Charts Sections

    private var cpuChartSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Overall CPU Load (%)", systemImage: "waveform.path.ecg")
                    .font(.headline)
                Spacer()
                if let latest = latestSample {
                    Text(String(format: "%.1f%%", latest.cpuPercent))
                        .font(.subheadline.monospacedDigit().bold())
                        .foregroundStyle(.blue)
                }
            }

            Chart(samples) { point in
                AreaMark(
                    x: .value("Time", point.timestamp),
                    y: .value("CPU %", point.cpuPercent)
                )
                .foregroundStyle(
                    LinearGradient(
                        colors: [.blue.opacity(0.35), .blue.opacity(0.02)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .interpolationMethod(.catmullRom)

                LineMark(
                    x: .value("Time", point.timestamp),
                    y: .value("CPU %", point.cpuPercent)
                )
                .foregroundStyle(.blue)
                .lineStyle(StrokeStyle(lineWidth: 2))
                .interpolationMethod(.catmullRom)
            }
            .chartYScale(domain: 0...100)
            .chartYAxis {
                AxisMarks(position: .leading, values: [0, 25, 50, 75, 100]) { val in
                    AxisGridLine()
                    AxisValueLabel {
                        if let v = val.as(Int.self) {
                            Text("\(v)%")
                        }
                    }
                }
            }
            .frame(height: 190)
        }
        .padding(16)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
    }

    private var memoryChartSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("RAM Usage (%)", systemImage: "memorychip.fill")
                    .font(.headline)
                Spacer()
                if let latest = latestSample {
                    Text(String(format: "%.1f%%", latest.memoryPercent))
                        .font(.subheadline.monospacedDigit().bold())
                        .foregroundStyle(.purple)
                }
            }

            Chart(samples) { point in
                AreaMark(
                    x: .value("Time", point.timestamp),
                    y: .value("RAM %", point.memoryPercent)
                )
                .foregroundStyle(
                    LinearGradient(
                        colors: [.purple.opacity(0.35), .purple.opacity(0.02)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .interpolationMethod(.catmullRom)

                LineMark(
                    x: .value("Time", point.timestamp),
                    y: .value("RAM %", point.memoryPercent)
                )
                .foregroundStyle(.purple)
                .lineStyle(StrokeStyle(lineWidth: 2))
                .interpolationMethod(.catmullRom)
            }
            .chartYScale(domain: 0...100)
            .chartYAxis {
                AxisMarks(position: .leading, values: [0, 25, 50, 75, 100]) { val in
                    AxisGridLine()
                    AxisValueLabel {
                        if let v = val.as(Int.self) {
                            Text("\(v)%")
                        }
                    }
                }
            }
            .frame(height: 190)
        }
        .padding(16)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
    }

    // MARK: - Sampling

    private func sampleOnce() async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        do {
            let raw = try await workspace.client.fetchPerformanceSnapshot(
                adbPath: adbPath,
                deviceSerial: device.id
            )

            var cpuUsage: Double = latestSample?.cpuPercent ?? 0
            if let currentTicks = raw.cpuTicks {
                if let prev = previousTicks {
                    cpuUsage = currentTicks.usagePercent(since: prev)
                }
                previousTicks = currentTicks
            }

            let dataPoint = PerformanceDataPoint(
                timestamp: Date(),
                cpuPercent: cpuUsage,
                memoryPercent: raw.memoryUsagePercent,
                memoryUsedBytes: raw.memoryUsedBytes,
                memoryTotalBytes: raw.memoryTotalBytes,
                batteryTempCelsius: raw.batteryTempCelsius,
                loadAverage: raw.loadAverage
            )

            samples.append(dataPoint)
            if samples.count > maxSamples {
                samples.removeFirst(samples.count - maxSamples)
            }
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

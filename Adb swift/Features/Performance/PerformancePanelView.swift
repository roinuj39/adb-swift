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

    private var latestSample: PerformanceDataPoint? {
        samples.last
    }

    var body: some View {
        VStack(spacing: 0) {
            topControlBar
            Divider()

            if let errorMessage {
                InlineBanner(kind: .error, text: errorMessage, onDismiss: { self.errorMessage = nil })
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    summaryCardsRow

                    usageChart(
                        title: "Overall CPU Load (%)",
                        points: samples,
                        symbol: "waveform.path.ecg",
                        tint: .blue,
                        latestText: latestSample.map { Formatters.percent($0.cpuPercent) },
                        value: \.cpuPercent,
                        domain: 0...100,
                        axisValues: [0, 25, 50, 75, 100],
                        axisLabel: { "\($0)%" }
                    )

                    usageChart(
                        title: "RAM Usage (%)",
                        points: samples,
                        symbol: "memorychip.fill",
                        tint: .purple,
                        latestText: latestSample.map { Formatters.percent($0.memoryPercent) },
                        value: \.memoryPercent,
                        domain: 0...100,
                        axisValues: [0, 25, 50, 75, 100],
                        axisLabel: { "\($0)%" }
                    )

                    if samples.contains(where: { $0.batteryTempCelsius != nil }) {
                        usageChart(
                            title: "Battery Temperature (°C)",
                            // Seconds without a reading are left out rather than drawn as 0 °C.
                            points: samples.filter { $0.batteryTempCelsius != nil },
                            symbol: "thermometer.medium",
                            tint: .orange,
                            latestText: latestSample?.batteryTempCelsius.map { String(format: "%.1f °C", $0) },
                            value: \.batteryTempCelsiusOrZero,
                            domain: 0...60,
                            axisValues: [0, 20, 40, 60],
                            axisLabel: { "\($0)°" }
                        )
                    }
                }
                .padding(24)
            }
        }
        .animation(.default, value: errorMessage == nil)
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
            .keyboardShortcut("k", modifiers: .command)

            Spacer()

            if isMonitoring {
                HStack(spacing: 6) {
                    Circle()
                        .fill(.green)
                        .frame(width: 8, height: 8)
                    Text("Live sampling (1 Hz) · last \(maxSamples) s")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .panelBar()
    }

    // MARK: - Summary Cards

    private var summaryCardsRow: some View {
        HStack(spacing: 14) {
            metricCard(
                title: "CPU Usage",
                value: latestSample.map { Formatters.percent($0.cpuPercent) } ?? "--",
                subtitle: String(localized: "Load avg: \(latestSample?.loadAverage ?? "-")"),
                symbol: "cpu",
                tint: .blue
            )

            metricCard(
                title: "Active RAM",
                value: latestSample.map { Formatters.percent($0.memoryPercent) } ?? "--",
                subtitle: latestSample.map {
                    "\(Formatters.bytes($0.memoryUsedBytes, style: .memory)) / \(Formatters.bytes($0.memoryTotalBytes, style: .memory))"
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
                .contentTransition(.numericText())
                .animation(.default, value: value)

            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panelCard()
        .accessibilityElement(children: .combine)
    }

    // MARK: - Charts

    private func usageChart(
        title: LocalizedStringKey,
        points: [PerformanceDataPoint],
        symbol: String,
        tint: Color,
        latestText: String?,
        value: KeyPath<PerformanceDataPoint, Double>,
        domain: ClosedRange<Double>,
        axisValues: [Int],
        axisLabel: @escaping (Int) -> String
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(title, systemImage: symbol)
                    .font(.headline)
                Spacer()
                if let latestText {
                    Text(latestText)
                        .font(.subheadline.monospacedDigit().bold())
                        .foregroundStyle(tint)
                        .contentTransition(.numericText())
                }
            }

            Chart(points) { point in
                AreaMark(
                    x: .value("Time", point.timestamp),
                    y: .value("Value", point[keyPath: value])
                )
                .foregroundStyle(
                    LinearGradient(colors: [tint.opacity(0.35), tint.opacity(0.02)], startPoint: .top, endPoint: .bottom)
                )
                .interpolationMethod(.catmullRom)

                LineMark(
                    x: .value("Time", point.timestamp),
                    y: .value("Value", point[keyPath: value])
                )
                .foregroundStyle(tint)
                .lineStyle(StrokeStyle(lineWidth: 2))
                .interpolationMethod(.catmullRom)
            }
            .chartYScale(domain: domain)
            .chartYAxis {
                AxisMarks(position: .leading, values: axisValues) { axisValue in
                    AxisGridLine()
                    AxisValueLabel {
                        if let intValue = axisValue.as(Int.self) {
                            Text(axisLabel(intValue))
                        }
                    }
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisGridLine()
                    AxisValueLabel(format: .dateTime.hour().minute().second())
                }
            }
            .frame(height: 190)
        }
        .padding(16)
        .panelCard()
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
        } catch is CancellationError {
            // Superseded by a newer load; not an error.
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private extension PerformanceDataPoint {
    var batteryTempCelsiusOrZero: Double { batteryTempCelsius ?? 0 }
}

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct LogcatPanelView: View {
    @Bindable var workspace: ADBWorkspaceState
    let device: ADBDevice

    @State private var entries: [ADBLogcatEntry] = []
    @State private var minimumSeverity: LogcatSeverity = .verbose
    @State private var tagFilter: String = ""
    @State private var searchText: String = ""
    @State private var isPaused: Bool = false
    @State private var autoScroll: Bool = true
    @State private var streamTask: Task<Void, Never>?
    @State private var sequenceCounter: Int = 0
    @State private var selectedEntryID: ADBLogcatEntry.ID?

    private let maxBufferedLines = 2500

    var filteredEntries: [ADBLogcatEntry] {
        entries.filter { entry in
            guard entry.severity.rank >= minimumSeverity.rank else { return false }
            if !tagFilter.isEmpty && !entry.tag.localizedCaseInsensitiveContains(tagFilter) {
                return false
            }
            if !searchText.isEmpty {
                let matchesMessage = entry.message.localizedCaseInsensitiveContains(searchText)
                let matchesTag = entry.tag.localizedCaseInsensitiveContains(searchText)
                let matchesPID = entry.pid.contains(searchText)
                if !matchesMessage && !matchesTag && !matchesPID {
                    return false
                }
            }
            return true
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            controlBar
            Divider()
            logStreamList
        }
        .onAppear {
            startStreaming()
        }
        .onDisappear {
            stopStreaming()
        }
        .onChange(of: device.id) { _, _ in
            entries.removeAll()
            startStreaming()
        }
    }

    // MARK: - Top Control Bar

    private var controlBar: some View {
        HStack(spacing: 10) {
            Button {
                isPaused.toggle()
            } label: {
                Label(
                    isPaused ? "Reanudar" : "Pausar",
                    systemImage: isPaused ? "play.fill" : "pause.fill"
                )
            }
            .buttonStyle(.borderedProminent)
            .tint(isPaused ? .orange : .accentColor)

            Button {
                Task { await clearLogs() }
            } label: {
                Label("Limpiar", systemImage: "trash")
            }
            .help("Limpiar buffer de Logcat (adb logcat -c)")

            Toggle(isOn: $autoScroll) {
                Label("Auto-scroll", systemImage: "arrow.down.to.line")
            }
            .toggleStyle(.button)

            Divider()
                .frame(height: 18)

            Picker("Nivel", selection: $minimumSeverity) {
                ForEach(LogcatSeverity.allCases) { level in
                    Text(level.label).tag(level)
                }
            }
            .labelsHidden()
            .fixedSize()

            TextField("Filtrar Tag…", text: $tagFilter)
                .textFieldStyle(.roundedBorder)
                .frame(width: 130)

            TextField("Buscar mensaje o PID…", text: $searchText)
                .textFieldStyle(.roundedBorder)
                .frame(minWidth: 160, maxWidth: 260)

            Spacer()

            Text("\(filteredEntries.count) líneas")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)

            Button {
                exportLogs()
            } label: {
                Label("Exportar", systemImage: "square.and.arrow.up")
            }
            .disabled(filteredEntries.isEmpty)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.bar)
    }

    // MARK: - Stream List

    private var logStreamList: some View {
        ScrollViewReader { proxy in
            List(filteredEntries, selection: $selectedEntryID) { entry in
                logRow(entry: entry)
                    .id(entry.id)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 2, leading: 10, bottom: 2, trailing: 10))
                    .contextMenu {
                        Button("Copiar línea") {
                            copyToClipboard("[\(entry.timestamp)] \(entry.severity.rawValue)/\(entry.tag) (\(entry.pid)): \(entry.message)")
                        }
                        Button("Copiar solo mensaje") {
                            copyToClipboard(entry.message)
                        }
                        Button("Filtrar por tag '\(entry.tag)'") {
                            tagFilter = entry.tag
                        }
                    }
            }
            .listStyle(.plain)
            .font(.system(size: 12, design: .monospaced))
            .onChange(of: entries.last?.id) { _, lastID in
                guard autoScroll, !isPaused, let lastID else { return }
                proxy.scrollTo(lastID, anchor: .bottom)
            }
        }
    }

    private func logRow(entry: ADBLogcatEntry) -> some View {
        let color = severityColor(entry.severity)
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(entry.timestamp)
                .foregroundStyle(.secondary)
                .frame(width: 135, alignment: .leading)

            Text(entry.pid)
                .foregroundStyle(.tertiary)
                .frame(width: 48, alignment: .trailing)

            Text(entry.severity.rawValue)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(.white)
                .frame(width: 18, height: 18)
                .background(color, in: RoundedRectangle(cornerRadius: 4))

            Text(entry.tag)
                .fontWeight(.semibold)
                .foregroundStyle(color)
                .frame(width: 150, alignment: .leading)
                .lineLimit(1)

            Text(entry.message)
                .foregroundStyle(entry.severity.rank >= LogcatSeverity.error.rank ? color : .primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func severityColor(_ severity: LogcatSeverity) -> Color {
        switch severity {
        case .verbose: return .gray
        case .debug: return .blue
        case .info: return .green
        case .warning: return .orange
        case .error: return .red
        case .fatal: return .pink
        }
    }

    // MARK: - Streaming Logic

    private func startStreaming() {
        stopStreaming()
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        let serial = device.id

        streamTask = Task {
            let stream = await workspace.client.streamLogcat(adbPath: adbPath, deviceSerial: serial)
            var pendingBatch: [ADBLogcatEntry] = []
            var lastFlush = ContinuousClock.now

            do {
                for try await line in stream {
                    if Task.isCancelled { break }
                    if isPaused { continue }

                    sequenceCounter += 1
                    if let parsed = ADBLogcatEntry.parse(line: line, sequenceID: sequenceCounter) {
                        pendingBatch.append(parsed)
                    }

                    let now = ContinuousClock.now
                    if pendingBatch.count >= 25 || now - lastFlush > .milliseconds(120) {
                        let batch = pendingBatch
                        pendingBatch.removeAll(keepingCapacity: true)
                        lastFlush = now
                        appendBatch(batch)
                    }
                }
                if !pendingBatch.isEmpty {
                    appendBatch(pendingBatch)
                }
            } catch {
                // Stream ended or cancelled
            }
        }
    }

    private func appendBatch(_ batch: [ADBLogcatEntry]) {
        entries.append(contentsOf: batch)
        if entries.count > maxBufferedLines {
            entries.removeFirst(entries.count - maxBufferedLines)
        }
    }

    private func stopStreaming() {
        streamTask?.cancel()
        streamTask = nil
    }

    private func clearLogs() async {
        entries.removeAll()
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        try? await workspace.client.clearLogcat(adbPath: adbPath, deviceSerial: device.id)
    }

    private func copyToClipboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func exportLogs() {
        let savePanel = NSSavePanel()
        savePanel.allowedContentTypes = [.plainText]
        savePanel.nameFieldStringValue = "logcat_\(device.displayName.replacingOccurrences(of: " ", with: "_")).txt"

        let textContent = filteredEntries
            .map { "\($0.timestamp) \($0.pid) \($0.tid) \($0.severity.rawValue) \($0.tag): \($0.message)" }
            .joined(separator: "\n")

        savePanel.begin { response in
            guard response == .OK, let url = savePanel.url else { return }
            try? textContent.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct LogcatPanelView: View {
    @Bindable var workspace: ADBWorkspaceState
    let device: ADBDevice

    @State private var minimumSeverity: LogcatSeverity = .verbose
    @State private var tagFilter: String = ""
    @State private var searchText: String = ""
    @State private var autoScroll: Bool = true
    @State private var selectedEntryID: ADBLogcatEntry.ID?

    private var session: LogcatSession {
        workspace.logcatSession(for: device)
    }

    private var filteredEntries: [ADBLogcatEntry] {
        session.entries.filter { entry in
            guard entry.severity.rank >= minimumSeverity.rank else { return false }
            if !tagFilter.isEmpty && !entry.tag.localizedCaseInsensitiveContains(tagFilter) {
                return false
            }
            if !searchText.isEmpty {
                return entry.message.localizedCaseInsensitiveContains(searchText)
                    || entry.tag.localizedCaseInsensitiveContains(searchText)
                    || entry.pid.contains(searchText)
            }
            return true
        }
    }

    var body: some View {
        let session = session
        let entries = filteredEntries

        VStack(spacing: 0) {
            controlBar(session: session, visibleCount: entries.count)
            Divider()

            if let error = session.lastError {
                InlineBanner(kind: .error, text: error, actionTitle: "Reconnect", action: {
                    startStreaming()
                })
            }

            if entries.isEmpty {
                ContentUnavailableView {
                    Label(session.entries.isEmpty ? "Waiting for Log Lines" : "No Matching Lines", systemImage: "doc.text.magnifyingglass")
                } description: {
                    Text(session.entries.isEmpty
                         ? "The stream is connected. New lines from the device appear here."
                         : "Relax the level, tag or search filters to see more lines.")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                logStreamList(entries: entries)
            }
        }
        .task(id: device.id) {
            startStreaming()
        }
    }

    // MARK: - Top Control Bar

    private func controlBar(session: LogcatSession, visibleCount: Int) -> some View {
        @Bindable var session = session
        return HStack(spacing: 10) {
            Button {
                session.isPaused.toggle()
            } label: {
                Label(session.isPaused ? "Resume" : "Pause", systemImage: session.isPaused ? "play.fill" : "pause.fill")
                    .frame(minWidth: 70)
            }
            .buttonStyle(.borderedProminent)
            .tint(session.isPaused ? .orange : .accentColor)
            .help(session.isPaused ? "Lines received while paused are kept and shown on resume" : "Freeze the view without losing lines")

            Button {
                Task { await clearLogs() }
            } label: {
                Label("Clear", systemImage: "trash")
            }
            .help("Clear the Logcat buffer (adb logcat -c)")
            .keyboardShortcut("k", modifiers: .command)

            Toggle(isOn: $autoScroll) {
                Label("Auto-scroll", systemImage: "arrow.down.to.line")
            }
            .toggleStyle(.button)

            Divider()
                .frame(height: 18)

            Picker("Level", selection: $minimumSeverity) {
                ForEach(LogcatSeverity.allCases) { level in
                    Text(level.label).tag(level)
                }
            }
            .labelsHidden()
            .fixedSize()
            .help("Minimum level to show")

            TextField("Filter Tag…", text: $tagFilter)
                .textFieldStyle(.roundedBorder)
                .frame(width: 130)

            TextField("Search Message or PID…", text: $searchText)
                .textFieldStyle(.roundedBorder)
                .frame(minWidth: 160, maxWidth: 260)

            Spacer()

            HStack(spacing: 6) {
                Circle()
                    .fill(session.isStreaming ? (session.isPaused ? Color.orange : Color.green) : Color.secondary)
                    .frame(width: 8, height: 8)
                Text("\(visibleCount) lines")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)

            Button {
                exportLogs()
            } label: {
                Label("Export", systemImage: "square.and.arrow.up")
            }
            .disabled(visibleCount == 0)
        }
        .panelBar()
    }

    // MARK: - Stream List

    private func logStreamList(entries: [ADBLogcatEntry]) -> some View {
        ScrollViewReader { proxy in
            List(entries, selection: $selectedEntryID) { entry in
                logRow(entry: entry)
                    .id(entry.id)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 2, leading: 10, bottom: 2, trailing: 10))
                    .contextMenu {
                        Button("Copy Line") {
                            Pasteboard.copy("[\(entry.timestamp)] \(entry.severity.rawValue)/\(entry.tag) (\(entry.pid)): \(entry.message)")
                        }
                        Button("Copy Message Only") {
                            Pasteboard.copy(entry.message)
                        }
                        Divider()
                        Button("Filter by Tag '\(entry.tag)'") {
                            tagFilter = entry.tag
                        }
                        Button("Filter by PID \(entry.pid)") {
                            searchText = entry.pid
                        }
                    }
            }
            .listStyle(.plain)
            .font(.system(size: 12, design: .monospaced))
            .onChange(of: entries.last?.id) { _, lastID in
                guard autoScroll, !session.isPaused, let lastID else { return }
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
                .accessibilityLabel(entry.severity.label)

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
        case .verbose: .gray
        case .debug: .blue
        case .info: .green
        case .warning: .orange
        case .error: .red
        case .fatal: .pink
        }
    }

    // MARK: - Streaming Logic

    private func startStreaming() {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        session.start(adbPath: adbPath, client: workspace.client)
    }

    private func clearLogs() async {
        session.clear()
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        try? await workspace.client.clearLogcat(adbPath: adbPath, deviceSerial: device.id)
    }

    private func exportLogs() {
        let savePanel = NSSavePanel()
        savePanel.allowedContentTypes = [.plainText]
        savePanel.nameFieldStringValue = "logcat_\(device.displayName.replacingOccurrences(of: " ", with: "_"))_\(Formatters.fileStamp()).txt"

        let textContent = filteredEntries
            .map { "\($0.timestamp) \($0.pid) \($0.tid) \($0.severity.rawValue) \($0.tag): \($0.message)" }
            .joined(separator: "\n")

        savePanel.begin { response in
            guard response == .OK, let url = savePanel.url else { return }
            try? textContent.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}

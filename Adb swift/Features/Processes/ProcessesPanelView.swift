import AppKit
import SwiftUI

struct ProcessesPanelView: View {
    @Bindable var workspace: ADBWorkspaceState
    let device: ADBDevice

    @State private var processes: [ADBProcessItem] = []
    @State private var selectedPID: ADBProcessItem.ID?
    @State private var sortOrder = [KeyPathComparator(\ADBProcessItem.cpuPercent, order: .reverse)]
    @State private var searchText: String = ""
    @State private var autoRefresh: Bool = true
    @State private var isLoading: Bool = false
    @State private var statusMessage: String?
    @State private var errorMessage: String?
    @State private var processPendingKill: ADBProcessItem?

    private var selectedProcess: ADBProcessItem? {
        processes.first(where: { $0.id == selectedPID })
    }

    private var filteredProcesses: [ADBProcessItem] {
        let base = searchText.isEmpty
            ? processes
            : processes.filter {
                $0.name.localizedCaseInsensitiveContains(searchText) ||
                $0.user.localizedCaseInsensitiveContains(searchText) ||
                "\($0.pid)".contains(searchText)
            }
        return base.sorted(using: sortOrder)
    }

    var body: some View {
        VStack(spacing: 0) {
            topControlBar
            Divider()

            if let errorMessage {
                InlineBanner(kind: .error, text: errorMessage, onDismiss: { self.errorMessage = nil })
            }
            if let statusMessage {
                InlineBanner(kind: .info, text: statusMessage, onDismiss: { self.statusMessage = nil })
            }

            Table(filteredProcesses, selection: $selectedPID, sortOrder: $sortOrder) {
                TableColumn("PID", value: \.pid) { proc in
                    Text("\(proc.pid)")
                        .font(.body.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .width(min: 60, ideal: 75, max: 95)

                TableColumn("Process / Package", value: \.name) { proc in
                    HStack(spacing: 8) {
                        Image(systemName: proc.name.contains(".") ? "app.badge.checkmark" : "gearshape")
                            .foregroundStyle(proc.name.contains(".") ? Color.accentColor : Color.secondary)
                        Text(proc.name)
                            .font(.body.monospaced())
                            .lineLimit(1)
                    }
                }

                TableColumn("User", value: \.user) { proc in
                    Text(proc.user)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
                .width(min: 80, ideal: 100, max: 130)

                TableColumn("CPU %", value: \.cpuPercent) { proc in
                    Text(Formatters.percent(proc.cpuPercent))
                        .font(.body.monospacedDigit())
                        .foregroundStyle(proc.cpuPercent > 20 ? .orange : .primary)
                }
                .width(min: 70, ideal: 85, max: 100)

                TableColumn("MEM %", value: \.memPercent) { proc in
                    Text(Formatters.percent(proc.memPercent))
                        .font(.body.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .width(min: 70, ideal: 85, max: 100)

                TableColumn("RSS Memory", value: \.rssKB) { proc in
                    Text(Formatters.bytes(proc.rssBytes, style: .memory))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .width(min: 95, ideal: 115, max: 140)
            }
            .contextMenu(forSelectionType: ADBProcessItem.ID.self) { selectedIDs in
                if let firstID = selectedIDs.first, let proc = processes.first(where: { $0.id == firstID }) {
                    Button("Terminate Process…", role: .destructive) {
                        processPendingKill = proc
                    }
                    Button("Copy Process Name") {
                        Pasteboard.copy(proc.name)
                    }
                    if proc.name.contains("."), !proc.name.hasPrefix("/") {
                        Button("Show in Applications") {
                            workspace.selectedPanel = .applications
                        }
                    }
                }
            }
            .onDeleteCommand {
                if let selectedProcess { processPendingKill = selectedProcess }
            }
        }
        .animation(.default, value: errorMessage == nil)
        .animation(.default, value: statusMessage == nil)
        .task(id: "\(device.id):\(autoRefresh)") {
            await loadProcesses()
            guard autoRefresh else { return }
            while !Task.isCancelled && autoRefresh {
                try? await Task.sleep(for: .seconds(3))
                if Task.isCancelled || !autoRefresh { break }
                await loadProcesses()
            }
        }
        .confirmationDialog("Terminate Process?", item: $processPendingKill, titleVisibility: .visible) { proc in
            Button("Terminate \(proc.name)", role: .destructive) {
                Task { await killProcess(proc) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { proc in
            Text("PID \(proc.pid) will receive SIGKILL; app packages are also force-stopped. Unsaved data in that app is lost.")
        }
    }

    private var topControlBar: some View {
        HStack(spacing: 12) {
            Toggle(isOn: $autoRefresh) {
                Label("Auto-Refresh (3s)", systemImage: "waveform.path.ecg")
            }
            .toggleStyle(.button)

            Button {
                Task { await loadProcesses() }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .disabled(isLoading)

            if let proc = selectedProcess {
                Divider()
                    .frame(height: 18)

                Button(role: .destructive) {
                    processPendingKill = proc
                } label: {
                    Label("Terminate (\(proc.pid))…", systemImage: "xmark.octagon.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .help("Kill the selected process (⌫)")
            }

            Spacer()

            Text("\(filteredProcesses.count) processes")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)

            TextField("Filter by name, user, or PID…", text: $searchText)
                .textFieldStyle(.roundedBorder)
                .frame(width: 230)
        }
        .panelBar()
    }

    private func loadProcesses() async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        isLoading = true
        defer { isLoading = false }

        do {
            processes = try await workspace.client.fetchProcesses(adbPath: adbPath, deviceSerial: device.id)
            errorMessage = nil
        } catch is CancellationError {
            // Superseded by a newer load; not an error.
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func killProcess(_ proc: ADBProcessItem) async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        try? await workspace.client.killProcess(
            pid: proc.pid,
            packageNameOrName: proc.name,
            adbPath: adbPath,
            deviceSerial: device.id
        )
        statusMessage = String(localized: "Termination signal sent to \(proc.name) (PID \(proc.pid))")
        await loadProcesses()
    }
}

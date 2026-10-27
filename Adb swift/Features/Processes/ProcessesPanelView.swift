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

    var selectedProcess: ADBProcessItem? {
        processes.first(where: { $0.id == selectedPID })
    }

    var filteredProcesses: [ADBProcessItem] {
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
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Text(errorMessage)
                        .font(.caption)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(.red.opacity(0.12))
                Divider()
            }

            Table(filteredProcesses, selection: $selectedPID, sortOrder: $sortOrder) {
                TableColumn("PID", value: \.pid) { proc in
                    Text("\(proc.pid)")
                        .font(.body.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .width(min: 60, ideal: 75, max: 95)

                TableColumn("Proceso / Paquete", value: \.name) { proc in
                    HStack(spacing: 8) {
                        Image(systemName: proc.name.contains(".") ? "app.badge.checkmark" : "gearshape")
                            .foregroundStyle(proc.name.contains(".") ? Color.accentColor : Color.secondary)
                        Text(proc.name)
                            .font(.body.monospaced())
                            .lineLimit(1)
                    }
                }

                TableColumn("Usuario", value: \.user) { proc in
                    Text(proc.user)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
                .width(min: 80, ideal: 100, max: 130)

                TableColumn("CPU %", value: \.cpuPercent) { proc in
                    Text(String(format: "%.1f%%", proc.cpuPercent))
                        .font(.body.monospacedDigit())
                        .foregroundStyle(proc.cpuPercent > 20 ? .orange : .primary)
                }
                .width(min: 70, ideal: 85, max: 100)

                TableColumn("MEM %", value: \.memPercent) { proc in
                    Text(String(format: "%.1f%%", proc.memPercent))
                        .font(.body.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .width(min: 70, ideal: 85, max: 100)

                TableColumn("Memoria RSS", value: \.rssKB) { proc in
                    Text(ByteCountFormatter.string(fromByteCount: proc.rssBytes, countStyle: .memory))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .width(min: 95, ideal: 115, max: 140)
            }
            .contextMenu(forSelectionType: ADBProcessItem.ID.self) { selectedIDs in
                if let firstID = selectedIDs.first, let proc = processes.first(where: { $0.id == firstID }) {
                    Button("Terminar proceso (kill / force-stop)", role: .destructive) {
                        Task { await killProcess(proc) }
                    }
                    Button("Copiar nombre de proceso") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(proc.name, forType: .string)
                    }
                }
            }
        }
        .task(id: "\(device.id):\(autoRefresh)") {
            await loadProcesses()
            guard autoRefresh else { return }
            while !Task.isCancelled && autoRefresh {
                try? await Task.sleep(for: .seconds(3))
                if Task.isCancelled || !autoRefresh { break }
                await loadProcesses()
            }
        }
    }

    private var topControlBar: some View {
        HStack(spacing: 12) {
            Toggle(isOn: $autoRefresh) {
                Label("Auto-actualizar (3s)", systemImage: "waveform.path.ecg")
            }
            .toggleStyle(.button)

            Button {
                Task { await loadProcesses() }
            } label: {
                Label("Actualizar", systemImage: "arrow.clockwise")
            }
            .disabled(isLoading)

            if let proc = selectedProcess {
                Divider()
                    .frame(height: 18)

                Button(role: .destructive) {
                    Task { await killProcess(proc) }
                } label: {
                    Label("Matar Proceso (\(proc.pid))", systemImage: "xmark.octagon.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
            }

            if let statusMessage {
                Text(statusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Text("\(filteredProcesses.count) procesos")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)

            TextField("Filtrar por nombre, usuario o PID…", text: $searchText)
                .textFieldStyle(.roundedBorder)
                .frame(width: 230)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func loadProcesses() async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        isLoading = true
        defer { isLoading = false }

        do {
            let list = try await workspace.client.fetchProcesses(adbPath: adbPath, deviceSerial: device.id)
            processes = list
            errorMessage = nil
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
        statusMessage = "Señal de cierre enviada a \(proc.name) (PID \(proc.pid))"
        await loadProcesses()
    }
}

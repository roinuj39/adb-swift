import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct BugreportPanelView: View {
    @Bindable var workspace: ADBWorkspaceState
    let device: ADBDevice

    @State private var sections: [BugreportSection] = []
    @State private var selectedSectionID: BugreportSection.ID?
    @State private var searchText: String = ""
    @State private var isLoading: Bool = false
    @State private var isGeneratingZip: Bool = false
    @State private var statusBanner: String?
    @State private var errorMessage: String?

    var selectedSection: BugreportSection? {
        sections.first(where: { $0.id == selectedSectionID }) ?? sections.first
    }

    var filteredContent: String {
        guard let content = selectedSection?.content else { return "" }
        if searchText.isEmpty { return content }
        return content
            .components(separatedBy: .newlines)
            .filter { $0.localizedCaseInsensitiveContains(searchText) }
            .joined(separator: "\n")
    }

    var body: some View {
        VStack(spacing: 0) {
            topControlBar
            Divider()

            if let statusBanner {
                HStack(spacing: 8) {
                    if isGeneratingZip {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    }
                    Text(statusBanner).font(.caption)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(.blue.opacity(0.1))
                Divider()
            }

            if let errorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    Text(errorMessage).font(.caption)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(.red.opacity(0.1))
                Divider()
            }

            if isLoading {
                VStack(spacing: 12) {
                    ProgressView().controlSize(.large)
                    Text("Collecting system diagnostics from \(device.displayName)…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HSplitView {
                    List(sections, selection: $selectedSectionID) { section in
                        Label(section.title, systemImage: section.symbol)
                            .tag(section.id)
                    }
                    .listStyle(.sidebar)
                    .frame(minWidth: 220, maxWidth: 280)

                    ScrollView {
                        Text(filteredContent.isEmpty ? String(localized: "No matching lines.") : filteredContent)
                            .font(.system(size: 12, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(16)
                            .textSelection(.enabled)
                    }
                    .background(Color(nsColor: .textBackgroundColor))
                }
            }
        }
        .task(id: device.id) {
            await loadDiagnostics()
        }
    }

    private var topControlBar: some View {
        HStack(spacing: 12) {
            Button {
                Task { await loadDiagnostics() }
            } label: {
                Label("Refresh Diagnostics", systemImage: "arrow.clockwise")
            }
            .disabled(isLoading)

            Button {
                promptExportFullBugreportZip()
            } label: {
                Label("Export Full Bugreport (.zip)…", systemImage: "archivebox")
            }
            .buttonStyle(.borderedProminent)
            .disabled(isGeneratingZip)

            if let section = selectedSection {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(section.content, forType: .string)
                    statusBanner = String(localized: "Section '\(section.title)' copied to the clipboard.")
                } label: {
                    Label("Copy Section", systemImage: "doc.on.doc")
                }
            }

            Spacer()

            TextField("Filter lines in this section…", text: $searchText)
                .textFieldStyle(.roundedBorder)
                .frame(width: 220)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func loadDiagnostics() async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let fetched = try await workspace.client.fetchDiagnosticSections(
                adbPath: adbPath,
                deviceSerial: device.id
            )
            sections = fetched
            if selectedSectionID == nil {
                selectedSectionID = fetched.first?.id
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func promptExportFullBugreportZip() {
        let savePanel = NSSavePanel()
        savePanel.allowedContentTypes = [.zip]
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let cleanModel = device.displayName.replacingOccurrences(of: " ", with: "_")
        savePanel.nameFieldStringValue = "bugreport_\(cleanModel)_\(formatter.string(from: Date())).zip"

        savePanel.begin { response in
            guard response == .OK, let url = savePanel.url else { return }
            Task {
                await generateZip(at: url)
            }
        }
    }

    private func generateZip(at destinationURL: URL) async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        isGeneratingZip = true
        statusBanner = String(localized: "Generating adb bugreport (this may take 1–2 minutes on the device)…")
        defer { isGeneratingZip = false }

        do {
            try await workspace.client.generateFullBugreportZip(
                destinationURL: destinationURL,
                adbPath: adbPath,
                deviceSerial: device.id
            )
            statusBanner = String(localized: "Bugreport saved to \(destinationURL.lastPathComponent)")
        } catch {
            errorMessage = error.localizedDescription
            statusBanner = nil
        }
    }
}

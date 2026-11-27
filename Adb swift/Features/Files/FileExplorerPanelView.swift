import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct FileExplorerPanelView: View {
    @Bindable var workspace: ADBWorkspaceState
    let device: ADBDevice

    @State private var currentPath: String = "/sdcard"
    @State private var pathInput: String = "/sdcard"
    @State private var items: [ADBFileItem] = []
    @State private var selectedItemID: ADBFileItem.ID?
    @State private var sortOrder = [KeyPathComparator(\ADBFileItem.name)]
    @State private var searchText: String = ""

    @State private var isLoading: Bool = false
    @State private var isTransferring: Bool = false
    @State private var transferStatusMessage: String?
    @State private var errorMessage: String?

    // Dialogs
    @State private var isShowingNewFolderDialog = false
    @State private var newFolderName: String = ""
    @State private var isShowingRenameDialog = false
    @State private var renameTarget: ADBFileItem?
    @State private var renameNewName: String = ""
    @State private var previewItem: ADBFileItem?
    @State private var previewTextContent: String?
    @State private var previewImageData: Data?
    @State private var previewErrorMessage: String?
    @State private var isTargetedForDrop: Bool = false

    var selectedItem: ADBFileItem? {
        items.first(where: { $0.id == selectedItemID })
    }

    var filteredItems: [ADBFileItem] {
        let list = searchText.isEmpty
            ? items
            : items.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
        return list.sorted(using: sortOrder)
    }

    var body: some View {
        VStack(spacing: 0) {
            topNavigationBar
            Divider()

            if let transferStatusMessage {
                transferBanner(transferStatusMessage)
                Divider()
            }

            if let errorMessage {
                errorBanner(errorMessage)
                Divider()
            }

            HSplitView {
                tableArea
                    .frame(minWidth: 420)

                if let item = selectedItem {
                    fileInspectorSidebar(item: item)
                        .frame(minWidth: 260, maxWidth: 360)
                }
            }
        }
        .task(id: "\(device.id):\(currentPath)") {
            await loadDirectory(path: currentPath)
        }
        .onDrop(of: [.fileURL], isTargeted: $isTargetedForDrop) { providers in
            handleDropFiles(providers)
            return true
        }
        .sheet(item: $previewItem) { item in
            filePreviewSheet(item: item)
        }
        .alert("New Folder", isPresented: $isShowingNewFolderDialog) {
            TextField("Folder name", text: $newFolderName)
            Button("Create") {
                Task { await createFolder() }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Rename", isPresented: $isShowingRenameDialog) {
            TextField("New name", text: $renameNewName)
            Button("Rename") {
                Task { await executeRename() }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    // MARK: - Top Navigation Bar

    private var topNavigationBar: some View {
        HStack(spacing: 10) {
            Button {
                goUpDirectory()
            } label: {
                Image(systemName: "arrow.up")
            }
            .help("Go Up One Level")
            .disabled(currentPath == "/" || isLoading)

            quickPathsMenu

            TextField("Path", text: $pathInput)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    navigateTo(path: pathInput)
                }

            Button {
                navigateTo(path: pathInput)
            } label: {
                Image(systemName: "arrow.right.circle")
            }
            .disabled(isLoading)

            Divider()
                .frame(height: 18)

            Button {
                newFolderName = ""
                isShowingNewFolderDialog = true
            } label: {
                Label("New Folder", systemImage: "folder.badge.plus")
            }
            .disabled(isLoading || isTransferring)

            Button {
                promptUploadFiles()
            } label: {
                Label("Upload…", systemImage: "arrow.up.doc")
            }
            .help("Upload a file from your Mac (or drag files into the window)")
            .disabled(isLoading || isTransferring)

            if let item = selectedItem {
                Button {
                    promptDownloadFile(item: item)
                } label: {
                    Label("Download", systemImage: "arrow.down.doc")
                }
                .disabled(isTransferring)
            }

            Button {
                Task { await loadDirectory(path: currentPath) }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .help("Refresh List")
            .disabled(isLoading)

            TextField("Filter", text: $searchText)
                .textFieldStyle(.roundedBorder)
                .frame(width: 140)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private var quickPathsMenu: some View {
        Menu {
            Button("/sdcard (Storage)") { navigateTo(path: "/sdcard") }
            Button("/sdcard/Download") { navigateTo(path: "/sdcard/Download") }
            Button("/sdcard/DCIM") { navigateTo(path: "/sdcard/DCIM") }
            Button("/data/local/tmp") { navigateTo(path: "/data/local/tmp") }
            Divider()
            Button("/ (Root)") { navigateTo(path: "/") }
            Button("/system") { navigateTo(path: "/system") }
            Button("/data") { navigateTo(path: "/data") }
        } label: {
            Image(systemName: "bookmark")
        }
        .menuStyle(.borderlessButton)
        .frame(width: 24)
        .help("Quick Folders")
    }

    // MARK: - Table Area

    private var tableArea: some View {
        Group {
            if isLoading {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("Loading \(currentPath)…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filteredItems.isEmpty {
                ContentUnavailableView(
                    searchText.isEmpty ? String(localized: "Empty Folder") : String(localized: "No Results"),
                    systemImage: "folder",
                    description: Text(searchText.isEmpty ? String(localized: "This folder has no files or requires root permissions.") : String(localized: "No files match '\(searchText)'."))
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Table(filteredItems, selection: $selectedItemID, sortOrder: $sortOrder) {
                    TableColumn("Name", value: \.name) { item in
                        HStack(spacing: 8) {
                            Image(systemName: item.systemIconName)
                                .foregroundStyle(item.isDirectory ? Color.accentColor : Color.secondary)
                                .frame(width: 16)
                            Text(item.name)
                                .lineLimit(1)
                            if let target = item.linkTarget {
                                Text("→ \(target)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }

                    TableColumn("Size", value: \.sizeBytes) { item in
                        Text(item.isDirectory ? "--" : ByteCountFormatter.string(fromByteCount: item.sizeBytes, countStyle: .file))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .width(min: 80, ideal: 100, max: 130)

                    TableColumn("Permissions", value: \.permissions) { item in
                        Text(item.permissions)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    .width(min: 100, ideal: 120, max: 140)

                    TableColumn("User:Group") { item in
                        Text("\(item.owner):\(item.group)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .width(min: 100, ideal: 120, max: 150)

                    TableColumn("Date", value: \.modificationDate) { item in
                        Text(item.modificationDate)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .width(min: 130, ideal: 150, max: 180)
                }
                .contextMenu(forSelectionType: ADBFileItem.ID.self) { selectedIDs in
                    if let firstID = selectedIDs.first, let item = items.first(where: { $0.id == firstID }) {
                        if item.isDirectory {
                            Button("Open Folder") {
                                navigateTo(path: item.path)
                            }
                        } else {
                            Button("Preview") {
                                openPreview(for: item)
                            }
                            Button("Download to Mac…") {
                                promptDownloadFile(item: item)
                            }
                        }
                        Divider()
                        Button("Rename…") {
                            renameTarget = item
                            renameNewName = item.name
                            isShowingRenameDialog = true
                        }
                        Button("Copy Path") {
                            copyText(item.path)
                        }
                        Divider()
                        Button("Delete", role: .destructive) {
                            Task { await deleteItem(item) }
                        }
                    }
                } primaryAction: { selectedIDs in
                    if let firstID = selectedIDs.first, let item = items.first(where: { $0.id == firstID }) {
                        if item.isDirectory {
                            navigateTo(path: item.path)
                        } else {
                            openPreview(for: item)
                        }
                    }
                }
            }
        }
        .overlay {
            if isTargetedForDrop {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color.accentColor, lineWidth: 3)
                    .background(Color.accentColor.opacity(0.08))
                    .overlay {
                        Label("Drop to upload to \(currentPath)", systemImage: "arrow.down.doc.fill")
                            .font(.title2.bold())
                            .padding()
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                    }
            }
        }
    }

    // MARK: - Inspector Sidebar

    private func fileInspectorSidebar(item: ADBFileItem) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: item.systemIconName)
                    .font(.system(size: 28))
                    .foregroundStyle(item.isDirectory ? Color.accentColor : Color.secondary)

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name)
                        .font(.headline)
                        .lineLimit(2)
                    Text(item.isDirectory ? String(localized: "Folder") : ByteCountFormatter.string(fromByteCount: item.sizeBytes, countStyle: .file))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                LabeledContent("Path", value: item.path)
                    .contextMenu { Button("Copy") { copyText(item.path) } }
                LabeledContent("Permissions", value: item.permissions)
                LabeledContent("Owner", value: "\(item.owner):\(item.group)")
                LabeledContent("Modified", value: item.modificationDate)
                if let target = item.linkTarget {
                    LabeledContent("Points To", value: target)
                }
            }
            .font(.caption)

            Divider()

            VStack(spacing: 8) {
                if item.isDirectory {
                    Button {
                        navigateTo(path: item.path)
                    } label: {
                        Label("Open Folder", systemImage: "folder.fill")
                            .frame(maxWidth: .infinity)
                    }
                } else {
                    Button {
                        openPreview(for: item)
                    } label: {
                        Label("Preview", systemImage: "eye")
                            .frame(maxWidth: .infinity)
                    }

                    Button {
                        promptDownloadFile(item: item)
                    } label: {
                        Label("Download to Mac…", systemImage: "arrow.down.doc")
                            .frame(maxWidth: .infinity)
                    }
                }

                Button {
                    renameTarget = item
                    renameNewName = item.name
                    isShowingRenameDialog = true
                } label: {
                    Label("Rename…", systemImage: "pencil")
                        .frame(maxWidth: .infinity)
                }

                Button(role: .destructive) {
                    Task { await deleteItem(item) }
                } label: {
                    Label("Delete", systemImage: "trash")
                        .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Spacer()
        }
        .padding(14)
        .background(.background)
    }

    // MARK: - Preview Sheet

    private func filePreviewSheet(item: ADBFileItem) -> some View {
        NavigationStack {
            Group {
                if let previewErrorMessage {
                    ContentUnavailableView(
                        "Unable to Preview",
                        systemImage: "exclamationmark.triangle",
                        description: Text(previewErrorMessage)
                    )
                } else if let data = previewImageData, let nsImage = NSImage(data: data) {
                    ScrollView([.horizontal, .vertical]) {
                        Image(nsImage: nsImage)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .padding()
                    }
                } else if let text = previewTextContent {
                    ScrollView {
                        Text(text.isEmpty ? String(localized: "(Empty file)") : text)
                            .font(.system(.body, design: .monospaced))
                            .padding()
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                } else {
                    VStack(spacing: 10) {
                        ProgressView()
                        Text("Loading preview…")
                            .font(.caption)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle(item.name)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Close") {
                        previewItem = nil
                        previewTextContent = nil
                        previewImageData = nil
                        previewErrorMessage = nil
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        promptDownloadFile(item: item)
                    } label: {
                        Label("Download", systemImage: "arrow.down.doc")
                    }
                }
            }
        }
        .frame(minWidth: 600, minHeight: 450)
    }

    // MARK: - Banner Helpers

    private func transferBanner(_ text: String) -> some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
            Text(text)
                .font(.caption)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(.blue.opacity(0.12))
    }

    private func errorBanner(_ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
            Text(text)
                .font(.caption)
            Spacer()
            Button {
                errorMessage = nil
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(.red.opacity(0.12))
    }

    // MARK: - Navigation & Action Methods

    private func navigateTo(path: String) {
        let clean = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        currentPath = clean
        pathInput = clean
    }

    private func goUpDirectory() {
        guard currentPath != "/" else { return }
        let url = URL(fileURLWithPath: currentPath)
        let parent = url.deletingLastPathComponent().path
        navigateTo(path: parent.isEmpty ? "/" : parent)
    }

    private func loadDirectory(path: String) async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let fetched = try await workspace.client.listFiles(at: path, adbPath: adbPath, deviceSerial: device.id)
            items = fetched
            selectedItemID = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func createFolder() async {
        guard let adbPath = workspace.settings.resolvedADBPath, !newFolderName.isEmpty else { return }
        let target = "\(currentPath)/\(newFolderName)"
        do {
            try await workspace.client.createDirectory(at: target, adbPath: adbPath, deviceSerial: device.id)
            await loadDirectory(path: currentPath)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func executeRename() async {
        guard let adbPath = workspace.settings.resolvedADBPath,
              let target = renameTarget,
              !renameNewName.isEmpty else { return }
        let parent = (target.path as NSString).deletingLastPathComponent
        let newPath = "\(parent)/\(renameNewName)"
        do {
            try await workspace.client.renameFileOrDirectory(from: target.path, to: newPath, adbPath: adbPath, deviceSerial: device.id)
            renameTarget = nil
            await loadDirectory(path: currentPath)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func deleteItem(_ item: ADBFileItem) async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        do {
            try await workspace.client.deleteFileOrDirectory(at: item.path, adbPath: adbPath, deviceSerial: device.id)
            await loadDirectory(path: currentPath)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func promptUploadFiles() {
        let openPanel = NSOpenPanel()
        openPanel.allowsMultipleSelection = true
        openPanel.canChooseDirectories = true
        openPanel.canChooseFiles = true

        openPanel.begin { response in
            guard response == .OK, !openPanel.urls.isEmpty else { return }
            Task {
                await uploadURLs(openPanel.urls)
            }
        }
    }

    private func handleDropFiles(_ providers: [NSItemProvider]) {
        for provider in providers {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in
                    await self.uploadURLs([url])
                }
            }
        }
    }

    private func uploadURLs(_ urls: [URL]) async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        isTransferring = true
        defer {
            isTransferring = false
            transferStatusMessage = nil
        }

        for url in urls {
            transferStatusMessage = String(localized: "Uploading \(url.lastPathComponent) to \(currentPath)…")
            do {
                try await workspace.client.pushFile(
                    localURL: url,
                    remoteDestination: currentPath,
                    adbPath: adbPath,
                    deviceSerial: device.id
                )
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        await loadDirectory(path: currentPath)
    }

    private func promptDownloadFile(item: ADBFileItem) {
        let savePanel = NSSavePanel()
        savePanel.nameFieldStringValue = item.name

        savePanel.begin { response in
            guard response == .OK, let destinationURL = savePanel.url else { return }
            Task {
                await downloadFile(item: item, to: destinationURL)
            }
        }
    }

    private func downloadFile(item: ADBFileItem, to localURL: URL) async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        isTransferring = true
        transferStatusMessage = String(localized: "Downloading \(item.name)…")
        defer {
            isTransferring = false
            transferStatusMessage = nil
        }

        do {
            try await workspace.client.pullFile(
                remoteSource: item.path,
                localDestinationURL: localURL,
                adbPath: adbPath,
                deviceSerial: device.id
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func openPreview(for item: ADBFileItem) {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        previewItem = item
        previewTextContent = nil
        previewImageData = nil
        previewErrorMessage = nil

        Task {
            do {
                if item.isPreviewableImage {
                    let data = try await workspace.client.readImageFile(at: item.path, adbPath: adbPath, deviceSerial: device.id)
                    if NSImage(data: data) != nil {
                        self.previewImageData = data
                    } else {
                        self.previewErrorMessage = String(localized: "The file could not be decoded as an image.")
                    }
                } else {
                    let text = try await workspace.client.readFileSnippet(at: item.path, adbPath: adbPath, deviceSerial: device.id)
                    self.previewTextContent = text
                }
            } catch {
                self.previewErrorMessage = error.localizedDescription
            }
        }
    }

    private func copyText(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

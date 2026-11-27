import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct FileExplorerPanelView: View {
    @Bindable var workspace: ADBWorkspaceState
    let device: ADBDevice

    @State private var currentPath: String = "/sdcard"
    @State private var pathInput: String = "/sdcard"
    @State private var isEditingPath = false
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
    @State private var renameTarget: ADBFileItem?
    @State private var renameNewName: String = ""
    @State private var itemPendingDeletion: ADBFileItem?
    @State private var previewItem: ADBFileItem?
    @State private var previewTextContent: String?
    @State private var previewImageData: Data?
    @State private var previewErrorMessage: String?
    @State private var isTargetedForDrop: Bool = false
    @FocusState private var isPathFieldFocused: Bool

    private var selectedItem: ADBFileItem? {
        items.first(where: { $0.id == selectedItemID })
    }

    private var filteredItems: [ADBFileItem] {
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
                InlineBanner(kind: .progress, text: transferStatusMessage)
            }
            if let errorMessage {
                InlineBanner(kind: .error, text: errorMessage, onDismiss: { self.errorMessage = nil })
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
        .animation(.default, value: errorMessage == nil)
        .animation(.default, value: transferStatusMessage == nil)
        .task(id: "\(device.id):\(currentPath)") {
            await loadDirectory(path: currentPath)
        }
        .dropDestination(for: URL.self) { urls, _ in
            Task { await uploadURLs(urls) }
            return true
        } isTargeted: { isTargetedForDrop = $0 }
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
        .alert("Rename", item: $renameTarget) { target in
            TextField("New name", text: $renameNewName)
            Button("Rename") {
                Task { await executeRename(target) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { target in
            Text("Enter a new name for “\(target.name)”.")
        }
        .confirmationDialog("Delete Permanently?", item: $itemPendingDeletion, titleVisibility: .visible) { item in
            Button("Delete \(item.name)", role: .destructive) {
                Task { await deleteItem(item) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { item in
            if item.isDirectory {
                Text("The folder “\(item.name)” and everything inside it will be removed from the device. This cannot be undone.")
            } else {
                Text("“\(item.name)” will be removed from the device. This cannot be undone.")
            }
        }
    }

    // MARK: - Top Navigation Bar

    private var topNavigationBar: some View {
        HStack(spacing: 8) {
            Button {
                goUpDirectory()
            } label: {
                Label("Go Up One Level", systemImage: "arrow.up")
                    .labelStyle(.iconOnly)
            }
            .help("Go Up One Level")
            .keyboardShortcut(.upArrow, modifiers: .command)
            .disabled(currentPath == "/" || isLoading)

            quickPathsMenu

            if isEditingPath {
                TextField("Path", text: $pathInput)
                    .textFieldStyle(.roundedBorder)
                    .font(.body.monospaced())
                    .autocorrectionDisabled()
                    .focused($isPathFieldFocused)
                    .onSubmit {
                        navigateTo(path: pathInput)
                        isEditingPath = false
                    }
                    .onExitCommand {
                        pathInput = currentPath
                        isEditingPath = false
                    }
            } else {
                breadcrumbBar
            }

            Button {
                isEditingPath.toggle()
                if isEditingPath {
                    pathInput = currentPath
                    isPathFieldFocused = true
                }
            } label: {
                Label(isEditingPath ? "Show Breadcrumbs" : "Edit Path", systemImage: isEditingPath ? "list.bullet.indent" : "pencil")
                    .labelStyle(.iconOnly)
            }
            .help(isEditingPath ? "Show breadcrumbs" : "Type a path (⌘L)")
            .keyboardShortcut("l", modifiers: .command)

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
                    promptDownload(item: item)
                } label: {
                    Label("Download", systemImage: "arrow.down.doc")
                }
                .disabled(isTransferring)
            }

            Button {
                Task { await loadDirectory(path: currentPath) }
            } label: {
                Label("Refresh List", systemImage: "arrow.clockwise")
                    .labelStyle(.iconOnly)
            }
            .help("Refresh List")
            .disabled(isLoading)

            TextField("Filter", text: $searchText)
                .textFieldStyle(.roundedBorder)
                .frame(width: 140)
        }
        .panelBar()
    }

    /// Clickable path segments; the last one is the current folder.
    private var breadcrumbBar: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 2) {
                ForEach(Array(pathSegments.enumerated()), id: \.element.path) { index, segment in
                    if index > 0 {
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    let isCurrent = index == pathSegments.count - 1
                    Button {
                        navigateTo(path: segment.path)
                    } label: {
                        Text(segment.name)
                            .font(.callout.weight(isCurrent ? .semibold : .regular))
                            .foregroundStyle(isCurrent ? .primary : .secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(.quaternary.opacity(isCurrent ? 0.8 : 0), in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .disabled(isCurrent)
                    .help(segment.path)
                }
            }
        }
        .scrollIndicators(.hidden)
        .defaultScrollAnchor(.trailing)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onTapGesture(count: 2) {
            pathInput = currentPath
            isEditingPath = true
            isPathFieldFocused = true
        }
    }

    private var pathSegments: [(name: String, path: String)] {
        var segments: [(name: String, path: String)] = [("/", "/")]
        var accumulated = ""
        for component in currentPath.split(separator: "/") where !component.isEmpty {
            accumulated += "/\(component)"
            segments.append((String(component), accumulated))
        }
        return segments
    }

    private var quickPathsMenu: some View {
        Menu {
            Button("/sdcard (Storage)") { navigateTo(path: "/sdcard") }
            Button("/sdcard/Download") { navigateTo(path: "/sdcard/Download") }
            Button("/sdcard/DCIM") { navigateTo(path: "/sdcard/DCIM") }
            Button("/sdcard/Pictures/Screenshots") { navigateTo(path: "/sdcard/Pictures/Screenshots") }
            Button("/data/local/tmp") { navigateTo(path: "/data/local/tmp") }
            Divider()
            Button("/ (Root)") { navigateTo(path: "/") }
            Button("/system") { navigateTo(path: "/system") }
            Button("/data") { navigateTo(path: "/data") }
        } label: {
            Label("Quick Folders", systemImage: "bookmark")
                .labelStyle(.iconOnly)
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
                        Text(item.isDirectory ? "--" : Formatters.bytes(item.sizeBytes))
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
                        }
                        Button("Download to Mac…") {
                            promptDownload(item: item)
                        }
                        Divider()
                        Button("Rename…") {
                            beginRename(item)
                        }
                        Button("Copy Path") {
                            Pasteboard.copy(item.path)
                        }
                        Divider()
                        Button("Delete…", role: .destructive) {
                            itemPendingDeletion = item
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
                .onDeleteCommand {
                    if let selectedItem { itemPendingDeletion = selectedItem }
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
                            .glassEffect(.regular, in: .rect(cornerRadius: 12))
                    }
                    .allowsHitTesting(false)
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
                        .textSelection(.enabled)
                    Text(item.isDirectory ? String(localized: "Folder") : Formatters.bytes(item.sizeBytes))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                LabeledContent("Path", value: item.path)
                    .contextMenu { Button("Copy") { Pasteboard.copy(item.path) } }
                LabeledContent("Permissions", value: item.permissions)
                LabeledContent("Owner", value: "\(item.owner):\(item.group)")
                LabeledContent("Modified", value: item.modificationDate)
                if let target = item.linkTarget {
                    LabeledContent("Points To", value: target)
                }
            }
            .font(.caption)
            .textSelection(.enabled)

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
                }

                Button {
                    promptDownload(item: item)
                } label: {
                    Label("Download to Mac…", systemImage: "arrow.down.doc")
                        .frame(maxWidth: .infinity)
                }

                Button {
                    beginRename(item)
                } label: {
                    Label("Rename…", systemImage: "pencil")
                        .frame(maxWidth: .infinity)
                }

                Button(role: .destructive) {
                    itemPendingDeletion = item
                } label: {
                    Label("Delete…", systemImage: "trash")
                        .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(isTransferring)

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
                        promptDownload(item: item)
                    } label: {
                        Label("Download", systemImage: "arrow.down.doc")
                    }
                }
            }
        }
        .frame(minWidth: 600, minHeight: 450)
    }

    // MARK: - Navigation & Action Methods

    private func navigateTo(path: String) {
        let clean = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let normalized = clean.count > 1 && clean.hasSuffix("/") ? String(clean.dropLast()) : clean
        currentPath = normalized
        pathInput = normalized
        searchText = ""
    }

    private func goUpDirectory() {
        guard currentPath != "/" else { return }
        let parent = (currentPath as NSString).deletingLastPathComponent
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
        } catch is CancellationError {
            // Superseded by a newer load; not an error.
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func createFolder() async {
        guard let adbPath = workspace.settings.resolvedADBPath, !newFolderName.isEmpty else { return }
        let target = (currentPath as NSString).appendingPathComponent(newFolderName)
        do {
            try await workspace.client.createDirectory(at: target, adbPath: adbPath, deviceSerial: device.id)
            await loadDirectory(path: currentPath)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func beginRename(_ item: ADBFileItem) {
        renameNewName = item.name
        renameTarget = item
    }

    private func executeRename(_ target: ADBFileItem) async {
        guard let adbPath = workspace.settings.resolvedADBPath, !renameNewName.isEmpty, renameNewName != target.name else { return }
        let parent = (target.path as NSString).deletingLastPathComponent
        let newPath = (parent as NSString).appendingPathComponent(renameNewName)
        do {
            try await workspace.client.renameFileOrDirectory(from: target.path, to: newPath, adbPath: adbPath, deviceSerial: device.id)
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
        openPanel.message = String(localized: "Choose files or folders to upload to \(currentPath)")

        openPanel.begin { response in
            guard response == .OK, !openPanel.urls.isEmpty else { return }
            Task { await uploadURLs(openPanel.urls) }
        }
    }

    private func uploadURLs(_ urls: [URL]) async {
        guard let adbPath = workspace.settings.resolvedADBPath, !urls.isEmpty else { return }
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

    /// Files go through a save panel; folders are pulled into a chosen parent folder.
    private func promptDownload(item: ADBFileItem) {
        if item.isDirectory {
            let openPanel = NSOpenPanel()
            openPanel.canChooseDirectories = true
            openPanel.canChooseFiles = false
            openPanel.canCreateDirectories = true
            openPanel.prompt = String(localized: "Download Here")
            openPanel.message = String(localized: "Choose where to save the folder “\(item.name)”")
            openPanel.begin { response in
                guard response == .OK, let parent = openPanel.url else { return }
                Task { await downloadItem(item, to: parent.appendingPathComponent(item.name)) }
            }
        } else {
            let savePanel = NSSavePanel()
            savePanel.nameFieldStringValue = item.name
            savePanel.begin { response in
                guard response == .OK, let destinationURL = savePanel.url else { return }
                Task { await downloadItem(item, to: destinationURL) }
            }
        }
    }

    private func downloadItem(_ item: ADBFileItem, to localURL: URL) async {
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
            NSWorkspace.shared.activateFileViewerSelecting([localURL])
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
}

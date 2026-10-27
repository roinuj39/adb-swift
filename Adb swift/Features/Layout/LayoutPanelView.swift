import AppKit
import SwiftUI

struct LayoutPanelView: View {
    @Bindable var workspace: ADBWorkspaceState
    let device: ADBDevice

    @State private var rootNodes: [UILayoutNode] = []
    @State private var allFlatNodes: [UILayoutNode] = []
    @State private var selectedNodeID: UILayoutNode.ID?
    @State private var screenshotImage: NSImage?
    @State private var searchText: String = ""
    @State private var isLoading: Bool = false
    @State private var errorMessage: String?

    var selectedNode: UILayoutNode? {
        allFlatNodes.first(where: { $0.id == selectedNodeID })
    }

    var filteredFlatNodes: [UILayoutNode] {
        guard !searchText.isEmpty else { return [] }
        return allFlatNodes.filter { node in
            node.className.localizedCaseInsensitiveContains(searchText) ||
            node.resourceId.localizedCaseInsensitiveContains(searchText) ||
            node.text.localizedCaseInsensitiveContains(searchText) ||
            node.contentDesc.localizedCaseInsensitiveContains(searchText)
        }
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

            if isLoading {
                VStack(spacing: 12) {
                    ProgressView()
                        .controlSize(.large)
                    Text("Capturando jerarquía XML de UIAutomator y pantalla…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if rootNodes.isEmpty {
                ContentUnavailableView {
                    Label("Inspector de Layout UI", systemImage: "square.stack.3d.up")
                } description: {
                    Text("Captura el árbol de vistas actual de la pantalla junto con sus límites y atributos.")
                } actions: {
                    Button("Capturar Layout Ahora") {
                        Task { await captureLayout() }
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HSplitView {
                    interactivePreviewPane
                        .frame(minWidth: 260, idealWidth: 320, maxWidth: 420)

                    hierarchyTreePane
                        .frame(minWidth: 320, idealWidth: 420)

                    nodeAttributesInspector
                        .frame(minWidth: 270, idealWidth: 320, maxWidth: 380)
                }
            }
        }
        .task(id: device.id) {
            if rootNodes.isEmpty {
                await captureLayout()
            }
        }
    }

    // MARK: - Top Control Bar

    private var topControlBar: some View {
        HStack(spacing: 12) {
            Button {
                Task { await captureLayout() }
            } label: {
                Label("Actualizar Jerarquía", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.borderedProminent)
            .disabled(isLoading)

            Text("\(allFlatNodes.count) nodos UI")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)

            Spacer()

            TextField("Buscar por id, texto o clase…", text: $searchText)
                .textFieldStyle(.roundedBorder)
                .frame(width: 240)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.bar)
    }

    // MARK: - Interactive Screenshot Preview with Bounding Box Overlay

    private var interactivePreviewPane: some View {
        VStack(spacing: 8) {
            Text("Haz clic sobre un elemento para inspeccionarlo")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.top, 8)

            GeometryReader { geo in
                if let image = screenshotImage, image.size.width > 0, image.size.height > 0 {
                    let imgSize = image.size
                    let scale = min(
                        (geo.size.width - 24) / imgSize.width,
                        (geo.size.height - 24) / imgSize.height
                    )
                    let displayWidth = max(1, imgSize.width * scale)
                    let displayHeight = max(1, imgSize.height * scale)

                    ZStack(alignment: .topLeading) {
                        Image(nsImage: image)
                            .resizable()
                            .frame(width: displayWidth, height: displayHeight)
                            .shadow(radius: 6)
                            .gesture(
                                SpatialTapGesture()
                                    .onEnded { event in
                                        let deviceX = event.location.x / scale
                                        let deviceY = event.location.y / scale
                                        selectNodeAt(point: CGPoint(x: deviceX, y: deviceY))
                                    }
                            )

                        if let node = selectedNode, let rect = node.boundsRect {
                            Rectangle()
                                .strokeBorder(Color.red, lineWidth: 2)
                                .background(Color.red.opacity(0.18))
                                .frame(
                                    width: max(2, rect.width * scale),
                                    height: max(2, rect.height * scale)
                                )
                                .offset(
                                    x: rect.origin.x * scale,
                                    y: rect.origin.y * scale
                                )
                                .allowsHitTesting(false)
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                } else {
                    ContentUnavailableView("Sin imagen", systemImage: "photo")
                }
            }
        }
        .background(Color(nsColor: .underPageBackgroundColor))
    }

    // MARK: - Hierarchy Tree Pane

    private var hierarchyTreePane: some View {
        Group {
            if !searchText.isEmpty {
                List(filteredFlatNodes, selection: $selectedNodeID) { node in
                    nodeRowLabel(node)
                        .tag(node.id)
                }
            } else {
                List(rootNodes, children: \.children, selection: $selectedNodeID) { node in
                    nodeRowLabel(node)
                        .tag(node.id)
                }
            }
        }
        .listStyle(.sidebar)
    }

    private func nodeRowLabel(_ node: UILayoutNode) -> some View {
        HStack(spacing: 6) {
            Image(systemName: node.children != nil ? "square.stack.3d.down.right" : "rectangle")
                .font(.caption)
                .foregroundStyle(node.clickable ? Color.accentColor : Color.secondary)

            Text(node.displayTitle)
                .font(.system(size: 12, design: .monospaced))
                .lineLimit(1)
        }
    }

    // MARK: - Node Attributes Inspector

    private var nodeAttributesInspector: some View {
        Group {
            if let node = selectedNode {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(node.shortClassName)
                                    .font(.headline)
                                Text(node.className)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }

                        if let rect = node.boundsRect {
                            Button {
                                Task { await tapNodeOnDevice(rect: rect) }
                            } label: {
                                Label("Simular Tap en Dispositivo", systemImage: "hand.tap.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }

                        Divider()

                        Group {
                            attributeRow("resource-id", value: node.resourceId)
                            attributeRow("text", value: node.text)
                            attributeRow("content-desc", value: node.contentDesc)
                            attributeRow("package", value: node.packageName)
                            attributeRow("bounds", value: node.boundsString)
                            attributeRow("index", value: node.index)
                        }

                        Divider()

                        Text("Estados Booleanos")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                            flagBadge("clickable", active: node.clickable)
                            flagBadge("enabled", active: node.enabled)
                            flagBadge("focusable", active: node.focusable)
                            flagBadge("focused", active: node.focused)
                            flagBadge("scrollable", active: node.scrollable)
                            flagBadge("long-clickable", active: node.longClickable)
                            flagBadge("checkable", active: node.checkable)
                            flagBadge("checked", active: node.checked)
                            flagBadge("selected", active: node.selected)
                        }
                    }
                    .padding(14)
                }
            } else {
                ContentUnavailableView(
                    "Selecciona un Nodo",
                    systemImage: "cursorarrow.click",
                    description: Text("Elige un nodo en el árbol o haz clic directamente sobre la captura de pantalla.")
                )
            }
        }
        .background(.background)
    }

    private func attributeRow(_ label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(label)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if !value.isEmpty {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(value, forType: .string)
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.caption2)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
            }
            Text(value.isEmpty ? "-" : value)
                .font(.caption.monospaced())
                .textSelection(.enabled)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
    }

    private func flagBadge(_ title: String, active: Bool) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(active ? Color.green : Color.secondary.opacity(0.3))
                .frame(width: 6, height: 6)
            Text(title)
                .font(.caption2.monospaced())
                .foregroundStyle(active ? .primary : .secondary)
            Spacer()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.primary.opacity(active ? 0.08 : 0.03), in: RoundedRectangle(cornerRadius: 6))
    }

    // MARK: - Actions

    private func captureLayout() async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            async let nodesTask = workspace.client.dumpUIHierarchyXML(adbPath: adbPath, deviceSerial: device.id)
            async let screenshotTask = try? workspace.client.captureScreenshotPNG(adbPath: adbPath, deviceSerial: device.id)

            let (nodes, pngData) = try await (nodesTask, screenshotTask)
            self.rootNodes = nodes
            self.allFlatNodes = nodes.flatMap { $0.flattened() }
            if let pngData, let img = NSImage(data: pngData) {
                self.screenshotImage = img
            }
            self.selectedNodeID = allFlatNodes.first?.id
        } catch {
            self.errorMessage = error.localizedDescription
        }
    }

    private func selectNodeAt(point: CGPoint) {
        for root in rootNodes.reversed() {
            if let match = root.smallestNode(containing: point) {
                selectedNodeID = match.id
                return
            }
        }
    }

    private func tapNodeOnDevice(rect: CGRect) async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        let centerX = Int(rect.midX.rounded())
        let centerY = Int(rect.midY.rounded())
        try? await workspace.client.sendTap(x: centerX, y: centerY, adbPath: adbPath, deviceSerial: device.id)
        try? await Task.sleep(for: .milliseconds(600))
        await captureLayout()
    }
}

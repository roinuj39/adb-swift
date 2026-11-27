import AppKit
import SwiftUI

nonisolated struct WebViewDebugSocket: Identifiable, Hashable, Sendable {
    let socketName: String
    let pidHint: String?
    var forwardedLocalPort: Int?

    var id: String { socketName }
}

struct WebviewPanelView: View {
    @Bindable var workspace: ADBWorkspaceState
    let device: ADBDevice

    @State private var sockets: [WebViewDebugSocket] = []
    @State private var isLoading: Bool = false
    @State private var statusMessage: String?
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()

            if let statusMessage {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text(statusMessage).font(.caption)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(.green.opacity(0.1))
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
                VStack(spacing: 10) {
                    ProgressView()
                    Text("Scanning DevTools sockets in /proc/net/unix…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if sockets.isEmpty {
                ContentUnavailableView {
                    Label("No Debuggable WebViews Active", systemImage: "globe")
                } description: {
                    Text("Open an app with WebView.setWebContentsDebuggingEnabled(true) or a Chromium-based browser on your device, then tap Refresh.")
                } actions: {
                    Button("Scan Now") {
                        Task { await scanWebViewSockets() }
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(sockets) { item in
                    HStack(spacing: 12) {
                        Image(systemName: "globe.americas.fill")
                            .font(.title2)
                            .foregroundStyle(.blue)

                        VStack(alignment: .leading, spacing: 3) {
                            Text("@\(item.socketName)")
                                .font(.body.monospaced().bold())
                            if let pid = item.pidHint {
                                Text("Associated PID: \(pid)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Spacer()

                        if let port = item.forwardedLocalPort {
                            Button {
                                if let url = URL(string: "http://127.0.0.1:\(port)/json") {
                                    NSWorkspace.shared.open(url)
                                }
                            } label: {
                                Label("Open JSON (127.0.0.1:\(port))", systemImage: "safari")
                            }
                            .buttonStyle(.borderedProminent)
                        } else {
                            Button {
                                Task { await forwardSocket(item) }
                            } label: {
                                Label("Map DevTools Port", systemImage: "arrow.left.arrow.right")
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
        }
        .task(id: device.id) {
            await scanWebViewSockets()
        }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Button {
                Task { await scanWebViewSockets() }
            } label: {
                Label("Scan DevTools Sockets", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.borderedProminent)
            .disabled(isLoading)

            Button {
                if let url = URL(string: "chrome://inspect/#devices") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url.absoluteString, forType: .string)
                    statusMessage = String(localized: "URL 'chrome://inspect/#devices' copied to the clipboard.")
                }
            } label: {
                Label("Copy chrome://inspect", systemImage: "doc.on.doc")
            }

            Spacer()

            Text("\(sockets.count) sockets found")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func scanWebViewSockets() async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let raw = try await workspace.client.runADB(
                adbPath: adbPath,
                arguments: ["shell", "cat /proc/net/unix 2>/dev/null | grep -E 'devtools_remote|webview' || true"],
                deviceSerial: device.id
            )
            var found: Set<String> = []
            var list: [WebViewDebugSocket] = []

            for line in raw.components(separatedBy: .newlines) {
                guard let atIdx = line.firstIndex(of: "@") else { continue }
                let socketName = String(line[line.index(after: atIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !socketName.isEmpty, !found.contains(socketName) else { continue }
                found.insert(socketName)

                let pidHint = socketName.components(separatedBy: "_").last
                list.append(
                    WebViewDebugSocket(
                        socketName: socketName,
                        pidHint: pidHint?.allSatisfy(\.isNumber) == true ? pidHint : nil,
                        forwardedLocalPort: nil
                    )
                )
            }
            sockets = list
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func forwardSocket(_ item: WebViewDebugSocket) async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        let localPort = Int.random(in: 9222...9399)
        do {
            try await workspace.client.addPortMapping(
                direction: .forward,
                localSpec: "tcp:\(localPort)",
                remoteSpec: "localabstract:\(item.socketName)",
                adbPath: adbPath,
                deviceSerial: device.id
            )
            if let idx = sockets.firstIndex(where: { $0.id == item.id }) {
                sockets[idx].forwardedLocalPort = localPort
            }
            statusMessage = String(localized: "Socket @\(item.socketName) forwarded to http://127.0.0.1:\(localPort)/json")
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

import AppKit
import SwiftUI

struct ShellPanelView: View {
    @Bindable var workspace: ADBWorkspaceState
    let device: ADBDevice

    @State private var workingDirectory: String = "/"
    @State private var commandInput: String = ""
    @State private var history: [ShellCommandRecord] = []
    @State private var isExecuting: Bool = false
    @FocusState private var isInputFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            topSnippetsBar
            Divider()
            terminalTranscript
            Divider()
            commandPromptBar
        }
        .onAppear {
            isInputFocused = true
        }
    }

    // MARK: - Top Snippets Bar

    private var topSnippetsBar: some View {
        HStack(spacing: 8) {
            Label("Atajos:", systemImage: "bolt.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            snippetButton("getprop", command: "getprop")
            snippetButton("df -h", command: "df -h")
            snippetButton("dumpsys battery", command: "dumpsys battery")
            snippetButton("ip addr", command: "ip -4 addr")
            snippetButton("uname -a", command: "uname -a")
            snippetButton("top -n 1", command: "top -b -n 1 | head -n 25")

            Spacer()

            Button {
                history.removeAll()
            } label: {
                Label("Limpiar Terminal", systemImage: "trash")
            }
            .controlSize(.small)
            .disabled(history.isEmpty)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func snippetButton(_ label: String, command: String) -> some View {
        Button(label) {
            commandInput = command
            Task { await executeCurrentCommand() }
        }
        .controlSize(.small)
        .buttonStyle(.bordered)
        .disabled(isExecuting)
    }

    // MARK: - Transcript View

    private var terminalTranscript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if history.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("ADB Shell Interactivo — \(device.displayName) (\(device.id))")
                                .font(.system(.subheadline, design: .monospaced).bold())
                                .foregroundStyle(.green)
                            Text("Escribe cualquier comando de Android/Linux (ej. 'ls -la /sdcard', 'cd /data/local/tmp', 'dumpsys activity') y presiona Enter.")
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        .padding(16)
                    }

                    ForEach(history) { entry in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Text("$ \(entry.command)")
                                    .font(.system(.body, design: .monospaced).bold())
                                    .foregroundStyle(.green)
                                Spacer()
                                Button {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(entry.output, forType: .string)
                                } label: {
                                    Image(systemName: "doc.on.doc")
                                        .font(.caption)
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(.secondary)
                                .help("Copiar salida")
                            }

                            if !entry.output.isEmpty {
                                Text(entry.output)
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundStyle(entry.isError ? .red : .primary)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(12)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                        .id(entry.id)
                    }
                }
                .padding(14)
            }
            .background(Color(nsColor: .textBackgroundColor))
            .onChange(of: history.last?.id) { _, lastID in
                if let lastID {
                    withAnimation(.easeOut(duration: 0.15)) {
                        proxy.scrollTo(lastID, anchor: .bottom)
                    }
                }
            }
        }
    }

    // MARK: - Command Input Bar

    private var commandPromptBar: some View {
        HStack(spacing: 10) {
            Text("\(device.displayName):\(workingDirectory) $")
                .font(.system(.callout, design: .monospaced).bold())
                .foregroundStyle(.secondary)
                .lineLimit(1)

            TextField("Escribe un comando shell…", text: $commandInput)
                .font(.system(.body, design: .monospaced))
                .textFieldStyle(.plain)
                .focused($isInputFocused)
                .onSubmit {
                    Task { await executeCurrentCommand() }
                }

            if isExecuting {
                ProgressView()
                    .controlSize(.small)
            }

            Button("Ejecutar") {
                Task { await executeCurrentCommand() }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(commandInput.trimmingCharacters(in: .whitespaces).isEmpty || isExecuting)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private func executeCurrentCommand() async {
        let trimmed = commandInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let adbPath = workspace.settings.resolvedADBPath else { return }

        if trimmed == "clear" {
            commandInput = ""
            history.removeAll()
            return
        }

        commandInput = ""
        isExecuting = true
        defer {
            isExecuting = false
            isInputFocused = true
        }

        do {
            let result = try await workspace.client.executeShellCommand(
                trimmed,
                workingDirectory: workingDirectory,
                adbPath: adbPath,
                deviceSerial: device.id
            )
            workingDirectory = result.newWorkingDirectory
            history.append(
                ShellCommandRecord(
                    timestamp: Date(),
                    command: trimmed,
                    output: result.output,
                    isError: false
                )
            )
        } catch {
            history.append(
                ShellCommandRecord(
                    timestamp: Date(),
                    command: trimmed,
                    output: error.localizedDescription,
                    isError: true
                )
            )
        }
    }
}

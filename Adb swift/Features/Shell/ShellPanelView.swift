import AppKit
import SwiftUI

struct ShellPanelView: View {
    @Bindable var workspace: ADBWorkspaceState
    let device: ADBDevice

    @State private var commandInput: String = ""
    /// Position in the command history while browsing with ↑/↓; nil when typing a new command.
    @State private var historyCursor: Int?
    @State private var draftBeforeHistory: String = ""
    @FocusState private var isInputFocused: Bool

    private var session: ShellSession {
        workspace.shellSession(for: device)
    }

    var body: some View {
        let session = session
        VStack(spacing: 0) {
            topSnippetsBar(session: session)
            Divider()
            terminalTranscript(session: session)
            Divider()
            commandPromptBar(session: session)
        }
        .onAppear {
            isInputFocused = true
        }
    }

    // MARK: - Top Snippets Bar

    private func topSnippetsBar(session: ShellSession) -> some View {
        HStack(spacing: 8) {
            Label("Shortcuts:", systemImage: "bolt.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    snippetButton("getprop", command: "getprop", session: session)
                    snippetButton("df -h", command: "df -h", session: session)
                    snippetButton("dumpsys battery", command: "dumpsys battery", session: session)
                    snippetButton("ip addr", command: "ip -4 addr", session: session)
                    snippetButton("uname -a", command: "uname -a", session: session)
                    snippetButton("top -n 1", command: "top -b -n 1 | head -n 25", session: session)
                    snippetButton("logcat -d -t 50", command: "logcat -d -t 50", session: session)
                }
            }
            .scrollIndicators(.hidden)

            Spacer()

            Button {
                session.clearTranscript()
            } label: {
                Label("Clear Terminal", systemImage: "trash")
            }
            .controlSize(.small)
            .keyboardShortcut("k", modifiers: .command)
            .disabled(session.transcript.isEmpty)
        }
        .panelBar()
    }

    private func snippetButton(_ label: String, command: String, session: ShellSession) -> some View {
        Button(label) {
            run(command, session: session)
        }
        .controlSize(.small)
        .buttonStyle(.bordered)
        .disabled(session.isExecuting)
        .help(command)
    }

    // MARK: - Transcript View

    private func terminalTranscript(session: ShellSession) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if session.transcript.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Interactive ADB Shell — \(device.displayName) (\(device.id))")
                                .font(.system(.subheadline, design: .monospaced).bold())
                                .foregroundStyle(.green)
                            Text("Type any Android/Linux command (e.g. 'ls -la /sdcard', 'cd /data/local/tmp', 'dumpsys activity') and press Return. Use ↑ and ↓ to recall previous commands.")
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        .padding(16)
                    }

                    ForEach(session.transcript) { entry in
                        transcriptEntry(entry)
                            .id(entry.id)
                    }
                }
                .padding(14)
            }
            .background(Color(nsColor: .textBackgroundColor))
            .onChange(of: session.transcript.last?.id) { _, lastID in
                if let lastID {
                    withAnimation(.easeOut(duration: 0.15)) {
                        proxy.scrollTo(lastID, anchor: .bottom)
                    }
                }
            }
        }
    }

    private func transcriptEntry(_ entry: ShellCommandRecord) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("$ \(entry.command)")
                    .font(.system(.body, design: .monospaced).bold())
                    .foregroundStyle(.green)
                    .textSelection(.enabled)
                Spacer()
                Button {
                    commandInput = entry.command
                    isInputFocused = true
                } label: {
                    Label("Reuse Command", systemImage: "arrow.uturn.backward")
                        .labelStyle(.iconOnly)
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Put this command back in the prompt")
                Button {
                    Pasteboard.copy(entry.output)
                } label: {
                    Label("Copy Output", systemImage: "doc.on.doc")
                        .labelStyle(.iconOnly)
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Copy Output")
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
        .panelCard(cornerRadius: 8)
    }

    // MARK: - Command Input Bar

    private func commandPromptBar(session: ShellSession) -> some View {
        HStack(spacing: 10) {
            Text("\(device.displayName):\(session.workingDirectory) $")
                .font(.system(.callout, design: .monospaced).bold())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.head)
                .frame(maxWidth: 320, alignment: .leading)

            TextField("Type a shell command…", text: $commandInput)
                .font(.system(.body, design: .monospaced))
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
                .focused($isInputFocused)
                .onSubmit {
                    run(commandInput, session: session)
                }
                .onKeyPress(.upArrow) {
                    recallHistory(step: -1, session: session)
                }
                .onKeyPress(.downArrow) {
                    recallHistory(step: 1, session: session)
                }
                .onChange(of: commandInput) { _, newValue in
                    // Typing leaves history-browsing mode. onChange runs after the recall has set the
                    // text, so a flag can't tell them apart; compare with the recalled entry instead.
                    let history = session.commandHistory
                    if let cursor = historyCursor, !history.indices.contains(cursor) || history[cursor] != newValue {
                        historyCursor = nil
                    }
                }

            if session.isExecuting {
                ProgressView()
                    .controlSize(.small)
            }

            Button("Run") {
                run(commandInput, session: session)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(commandInput.trimmingCharacters(in: .whitespaces).isEmpty || session.isExecuting)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.bar)
    }

    // MARK: - Actions

    private func run(_ command: String, session: ShellSession) {
        // Return still submits while the Run button is disabled; keep the text instead of losing it.
        guard !session.isExecuting, let adbPath = workspace.settings.resolvedADBPath else { return }
        let text = command
        commandInput = ""
        historyCursor = nil
        Task {
            await session.run(text, adbPath: adbPath, client: workspace.client)
            isInputFocused = true
        }
    }

    /// ↑ walks back through history, ↓ forward; going past the newest entry restores the draft.
    private func recallHistory(step: Int, session: ShellSession) -> KeyPress.Result {
        let history = session.commandHistory
        guard !history.isEmpty else { return .ignored }

        let next: Int?
        if let cursor = historyCursor {
            let candidate = cursor + step
            next = candidate < 0 ? 0 : (candidate >= history.count ? nil : candidate)
        } else {
            guard step < 0 else { return .ignored }
            draftBeforeHistory = commandInput
            next = history.count - 1
        }

        historyCursor = next
        commandInput = next.map { history[$0] } ?? draftBeforeHistory
        return .handled
    }
}

import SwiftUI

@main
struct MyApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate
    private var workspace: ADBWorkspaceState { appDelegate.workspace }

    var body: some Scene {
        Window("Adb Swift", id: "main") {
            ContentView(workspace: workspace)
                .frame(minWidth: 960, minHeight: 620)
        }
        .defaultSize(width: 1180, height: 760)
        .commands {
            CommandMenu("Device") {
                Button("Refresh Devices") {
                    Task { await workspace.refreshEnvironmentAndDevices() }
                }
                .keyboardShortcut("r", modifiers: .command)

                Button("Devices and Wi-Fi…") {
                    workspace.isShowingDeviceManager = true
                }
                .keyboardShortcut("d", modifiers: [.command, .shift])

                Button("Restart ADB Server") {
                    Task { await workspace.restartADBServer() }
                }
                .disabled(!workspace.isADBConfigured)

                Divider()

                Button("Copy Screenshot") {
                    QuickActions.copyScreenshot(workspace: workspace)
                }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(workspace.readyDevices.isEmpty)

                Button("Install APK…") {
                    QuickActions.promptInstallAPK(workspace: workspace)
                }
                .disabled(workspace.readyDevices.isEmpty)

                Button("Send File to Phone…") {
                    QuickActions.promptSendFiles(workspace: workspace)
                }
                .disabled(workspace.readyDevices.isEmpty)
            }

            CommandMenu("Mirroring") {
                Button("Start / Stop Mirroring") {
                    ScrcpyCompanionOverlayManager.shared.toggleMirroring(workspace: workspace)
                }
                .keyboardShortcut("m", modifiers: [.command, .shift])

                Button("Restart with Current Settings") {
                    ScrcpyCompanionOverlayManager.shared.restartMirroring()
                }

                Divider()

                Button("Toggle Clipboard Sync") {
                    ScrcpyCompanionOverlayManager.shared.toggleClipboardSync(workspace: workspace)
                }
                .keyboardShortcut("c", modifiers: [.command, .shift])

                Button("Start / Stop Screen Recording") {
                    ScrcpyCompanionOverlayManager.shared.toggleRecording(workspace: workspace)
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
            }

            CommandMenu("Panel") {
                // Same order as the sidebar, which groups panels by category.
                let sidebarOrder = AppPanel.Category.allCases.flatMap(AppPanel.panels(in:))
                ForEach(Array(sidebarOrder.enumerated()), id: \.element) { index, panel in
                    Button {
                        workspace.selectedPanel = panel
                    } label: {
                        Label(panel.title, systemImage: panel.symbolName)
                    }
                    .keyboardShortcut(Self.panelShortcut(at: index))
                }
            }
        }

        Settings {
            SettingsView(workspace: workspace)
        }

        MenuBarExtra {
            StatusMenu(workspace: workspace)
        } label: {
            StatusMenuIcon(workspace: workspace)
        }
    }

    /// ⌘1…⌘9 for the first nine panels; the rest have no shortcut (⌘0 is the screenshot's Fit).
    private static func panelShortcut(at index: Int) -> KeyboardShortcut? {
        guard index < 9 else { return nil }
        return KeyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
    }
}

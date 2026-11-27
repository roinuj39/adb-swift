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
}

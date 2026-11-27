import SwiftUI

@main
struct MyApp: App {
    @State private var workspace = ADBWorkspaceState()

    var body: some Scene {
        Window("Adb Swift", id: "main") {
            ContentView(workspace: workspace)
                .frame(minWidth: 960, minHeight: 620)
        }
        .defaultSize(width: 1180, height: 760)
        .commands {
            CommandMenu("Mirroring") {
                Button("Iniciar / Detener Mirroring") {
                    ScrcpyCompanionOverlayManager.shared.toggleMirroring(workspace: workspace)
                }
                .keyboardShortcut("m", modifiers: [.command, .shift])

                Button("Reiniciar con ajustes actuales") {
                    ScrcpyCompanionOverlayManager.shared.restartMirroring()
                }

                Divider()

                Button("Activar / Desactivar sincronización de clipboard") {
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

import SwiftUI

@main
struct MyApp: App {
    @State private var workspace = ADBWorkspaceState()

    var body: some Scene {
        WindowGroup("AYA for macOS") {
            ContentView(workspace: workspace)
                .frame(minWidth: 960, minHeight: 620)
        }
        .defaultSize(width: 1180, height: 760)

        Settings {
            SettingsView(workspace: workspace)
        }
    }
}

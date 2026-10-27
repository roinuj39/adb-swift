import SwiftUI

struct ContentView: View {
    @Bindable var workspace: ADBWorkspaceState

    var body: some View {
        MainWorkspaceView(workspace: workspace)
    }
}

#Preview {
    ContentView(workspace: ADBWorkspaceState())
}

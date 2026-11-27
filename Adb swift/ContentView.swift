import SwiftUI

struct ContentView: View {
    @Bindable var workspace: ADBWorkspaceState

    var body: some View {
        MainWorkspaceView(workspace: workspace)
    }
}

#if DEBUG
#Preview {
    ContentView(workspace: ADBWorkspaceState())
}
#endif

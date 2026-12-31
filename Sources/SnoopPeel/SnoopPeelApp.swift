import SwiftUI

@main
struct SnoopPeelApp: App {
    @StateObject private var state = AppState()
    @StateObject private var updates = UpdateChecker()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(state)
                .environmentObject(updates)
                .tint(Theme.accent)
                .task {
                    await state.bootstrap()
                    await updates.check()
                }
                .onChange(of: scenePhase) { phase in
                    if phase == .active { Task { await state.refreshAccount(); state.refreshLibrary() } }
                }
        }
    }
}

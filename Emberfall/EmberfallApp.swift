import SwiftUI

@main
struct EmberfallApp: App {
    @StateObject private var game = GameState.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(game)
                .preferredColorScheme(.dark)
                .onChange(of: scenePhase) { _, phase in game.sceneChanged(phase) }
                .task {
                    await StoreManager.shared.requestProducts()
                    await game.tryRestoreSession()
                }
        }
    }
}

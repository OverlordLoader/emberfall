import SwiftUI

/// Root: tab bar over the game, onboarding overlay for first launch,
/// "while you were away" sheet, and a gentle error banner.
struct RootView: View {
    @EnvironmentObject var game: GameState
    @State private var tab = RootView.initialTab()
    /// Queues is a sheet off City, not a sixth tab: six tabs push
    /// Settings into the "More" overflow and break tab-bar navigation.
    @State private var showQueues = ProcessInfo.processInfo.arguments.contains("--show-queues")
    /// A pending City-tab action from the World Map tab's bottom bar
    /// (MAP-SPEC §5): the bar works on both tabs; CityView consumes
    /// it once and clears it.
    @State private var cityAction = CityAction.none
    /// Evidence labs (review §6(g)/(h)): deterministic screens that
    /// prove the stage side-by-side and the troop close-up.
    @State private var showStageLab = ProcessInfo.processInfo.arguments.contains("--show-stage-lab")
    @State private var showTroopLab = ProcessInfo.processInfo.arguments.contains("--show-troop-lab")

    /// Retention acceptance launches straight to the screen under test.
    static func initialTab() -> Int {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--show-commanders") { return 2 }
        if args.contains("--show-ap") || args.contains("--show-march")
            || args.contains("--show-worldmap") { return 1 }
        if args.contains("--show-troops") { return 0 }
        return 0
    }

    var body: some View {
        let theme = ThemePack.active
        ZStack {
            theme.background.ignoresSafeArea()
            TabView(selection: $tab) {
                CityView(onShowQueues: { showQueues = true },
                         onOpenQuests: { tab = 3 },
                         onOpenWorld: { tab = 1 },
                         onOpenWardens: { tab = 2 },
                         onOpenSettings: { tab = 4 },
                         cityAction: $cityAction)
                    // The native tab strip sits BELOW the custom
                    // 8-action bar on these tabs (v2 Priority 1) —
                    // hide it here; Wardens/Quests/Settings keep it,
                    // and the top band's gear is the Settings access.
                    .toolbar(.hidden, for: .tabBar)
                    .tabItem {
                        Label("City", systemImage: "crown.fill")
                    }.tag(0)
                MapView(onOpenCity: { tab = 0 },
                        onCityAction: { action in cityAction = action; tab = 0 },
                        onOpenWardens: { tab = 2 },
                        onOpenQuests: { tab = 3 },
                        onOpenSettings: { tab = 4 })
                    .toolbar(.hidden, for: .tabBar)
                    .tabItem {
                        Label("World Map", systemImage: "map.fill")
                    }.tag(1)
                SummonView().tabItem {
                    Label("Wardens", systemImage: "sparkles")
                }.tag(2)
                QuestsView().tabItem {
                    Label("Quests", systemImage: "scroll.fill")
                }.tag(3)
                SettingsView().tabItem {
                    Label("Settings", systemImage: "gearshape.fill")
                }.tag(4)
            }
            .tint(theme.primary)
            .sheet(isPresented: $showQueues) { QueuesView() }
            .fullScreenCover(isPresented: $showStageLab) { StageLabView() }
            .fullScreenCover(isPresented: $showTroopLab) { TroopLabView() }

            if !game.onboardingDone {
                OnboardingView()
                    .transition(.opacity)
                    .zIndex(10)
            }
        }
        .sheet(item: $game.awaySheet) { box in
            AwaySheet(values: box.values)
        }
        .overlay(alignment: .top) {
            if let err = game.lastError {
                ErrorBanner(text: err) { game.clearError() }
                    .padding(.top, 8)
                    .padding(.horizontal)
                    .zIndex(20)
            }
        }
    }
}

struct AwayGainsBox: Identifiable {
    let id: UUID
    let values: [(ResourceKind, Double)]
}

struct AwaySheet: View {
    let values: [(ResourceKind, Double)]
    @Environment(\.dismiss) var dismiss
    var body: some View {
        let theme = ThemePack.active
        VStack(spacing: 16) {
            Image(systemName: "moon.stars.fill")
                .font(.largeTitle).foregroundColor(theme.gold)
            Text(theme.away.title).font(.title2).bold().foregroundColor(theme.text)
            Text(theme.away.body).foregroundColor(theme.textDim)
            ForEach(values, id: \.0) { kind, amount in
                HStack {
                    Image(systemName: kind.icon).foregroundColor(theme.gold)
                    Text(kind.rawValue.capitalized).foregroundColor(theme.text)
                    Spacer()
                    Text("+\(Int(amount))").bold().foregroundColor(theme.success)
                }
                .padding(.horizontal, 32)
            }
            ThemedButton(title: "Welcome back") {
                GameState.shared.dismissAway()
                dismiss()
            }
            .padding(.horizontal, 32)
        }
        .padding()
        .presentationDetents([.medium])
    }
}

struct ErrorBanner: View {
    let text: String
    var onDismiss: () -> Void
    var body: some View {
        let theme = ThemePack.active
        HStack {
            Image(systemName: "exclamationmark.triangle.fill").foregroundColor(theme.gold)
            Text(text).font(.caption).foregroundColor(theme.text)
            Spacer()
            Button(action: onDismiss) {
                Image(systemName: "xmark").foregroundColor(theme.textDim)
            }
        }
        .padding(10)
        .background(theme.surface2)
        .cornerRadius(10)
        .task(id: text) {
            do { try await Task.sleep(nanoseconds: 6_000_000_000) }
            catch { return }
            onDismiss()
        }
    }
}

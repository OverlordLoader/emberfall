import SwiftUI

/// Root: one route at a time over the game, onboarding overlay for
/// first launch, "while you were away" sheet, and a gentle error
/// banner. No TabView (Claude A1.1): the native strip + the custom
/// 8-action bar + the top band were ~145pt of double nav chrome —
/// 37% of the screen. Routes are city / world / wardens / quests /
/// settings; the map routes own the full screen, the other three get
/// the same chrome (top band + content + bottom bar) so every
/// navigation id the tests use still exists. One shared
/// WorldCameraModel (Claude A1.4): City and World are presets on ONE
/// persistent camera, not two cameras with a hard cut between them.
struct RootView: View {
    enum Route: Equatable { case city, world, wardens, quests, settings }

    @EnvironmentObject var game: GameState
    @State private var route = RootView.initialRoute()
    @StateObject private var camera = WorldCameraModel()
    /// Queues is a sheet off City, not a sixth route: a sixth tab
    /// pushed Settings into the "More" overflow and broke navigation.
    @State private var showQueues = ProcessInfo.processInfo.arguments.contains("--show-queues")
    /// A pending City-tab action from the World Map tab's bottom bar
    /// (MAP-SPEC §5): the bar works on both tabs; CityView consumes
    /// it once and clears it.
    @State private var cityAction = CityAction.none
    /// Evidence labs (review §6(g)/(h)): deterministic screens that
    /// prove the stage side-by-side and the troop close-up.
    @State private var showStageLab = ProcessInfo.processInfo.arguments.contains("--show-stage-lab")
    @State private var showTroopLab = ProcessInfo.processInfo.arguments.contains("--show-troop-lab")
    /// The initial route's camera preset is applied exactly once, on
    /// first appear — tabs never re-apply presets on appear (the bar
    /// callbacks do that on every switch).
    @State private var appliedInitialPreset = false

    /// Retention acceptance launches straight to the screen under test.
    static func initialRoute() -> Route {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--show-commanders") { return .wardens }
        if args.contains("--show-ap") || args.contains("--show-march")
            || args.contains("--show-worldmap") { return .world }
        if args.contains("--show-troops") { return .city }
        return .city
    }

    /// The capital's projected centre (4096, 2048).
    private var capitalCenter: CGPoint {
        WorldMapGeometry.project(CGPoint(x: WorldMapGeometry.capital.midX,
                                         y: WorldMapGeometry.capital.midY))
    }

    /// Route switches that move the camera: switching tabs is a
    /// camera move on the shared camera, not a reload. The City
    /// preset is the capital at the district-derived zoom (round 4);
    /// the World preset is the whole world at 0.30.
    private func goToCity() {
        route = .city
        camera.goTo(center: (Double(capitalCenter.x), Double(capitalCenter.y)),
                    zoom: camera.cityZoom(), mode: "City")
    }

    private func goToWorld() {
        route = .world
        camera.goTo(center: (Double(capitalCenter.x), Double(capitalCenter.y)),
                    zoom: WorldCamera.worldPreset, mode: "Whole world")
    }

    var body: some View {
        let theme = ThemePack.active
        ZStack {
            theme.background.ignoresSafeArea()
            routeContent(theme: theme)

            if !game.onboardingDone {
                OnboardingView()
                    .transition(.opacity)
                    .zIndex(10)
            }
        }
        .sheet(isPresented: $showQueues) { QueuesView() }
        .fullScreenCover(isPresented: $showStageLab) { StageLabView() }
        .fullScreenCover(isPresented: $showTroopLab) { TroopLabView() }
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
        .onAppear {
            guard !appliedInitialPreset else { return }
            appliedInitialPreset = true
            switch route {
            case .city:
                camera.goTo(center: (Double(capitalCenter.x), Double(capitalCenter.y)),
                            zoom: camera.cityZoom(), mode: "City")
            case .world:
                camera.goTo(center: (Double(capitalCenter.x), Double(capitalCenter.y)),
                            zoom: WorldCamera.worldPreset, mode: "Whole world")
            case .wardens, .quests, .settings:
                break
            }
        }
    }

    /// The active route's content. The switch lives in its own
    /// @ViewBuilder function: a switch with a modifier chained onto
    /// it inside the ZStack builder does not compile ("instance
    /// member 'sheet' cannot be used on type 'View'").
    @ViewBuilder
    private func routeContent(theme: ThemePack) -> some View {
        switch route {
        case .city:
            CityView(camera: camera,
                     onShowQueues: { showQueues = true },
                     onOpenQuests: { route = .quests },
                     onOpenWorld: { goToWorld() },
                     onOpenWardens: { route = .wardens },
                     onOpenSettings: { route = .settings },
                     cityAction: $cityAction)
        case .world:
            MapView(camera: camera,
                    onOpenCity: { goToCity() },
                    onCityAction: { action in cityAction = action; goToCity() },
                    onOpenWardens: { route = .wardens },
                    onOpenSettings: { route = .settings },
                    onOpenQuests: { route = .quests })
        case .wardens:
            routeChrome(theme: theme) { SummonView() }
        case .quests:
            routeChrome(theme: theme) { QuestsView() }
        case .settings:
            routeChrome(theme: theme) { SettingsView() }
        }
    }

    /// The chrome for the non-map routes (Wardens / Quests /
    /// Settings): the same top band + 8-action bottom bar as the map
    /// tabs, so the bar ids (city-bar-*) exist on every route and the
    /// GameFlow journey navigates by bar, never by a tab strip.
    @ViewBuilder
    private func routeChrome<Content: View>(theme: ThemePack,
                                            @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) {
            TopBandView(theme: theme,
                        onOpenWardens: { route = .wardens },
                        onOpenSettings: { route = .settings })
            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            BottomActionBar(marchAvailable: game.nodes.contains { !$0.defeated }, idleBadges: game.idleQueueKinds,
                            onCity: { goToCity() },
                            onWorld: { goToWorld() },
                            onBuild: { cityAction = .build; goToCity() },
                            onTrain: { cityAction = .train; goToCity() },
                            onMarch: { goToWorld() },
                            onWardens: { route = .wardens },
                            onAlliance: { cityAction = .alliance; goToCity() },
                            onQuests: { route = .quests })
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

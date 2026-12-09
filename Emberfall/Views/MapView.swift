import SwiftUI

/// The World Map tab: the city district inside a scrollable, zoomable
/// world — wilds beyond it (frost dens, marches), alliance territory,
/// Frostfront, Thaw War. The camera is the point: pinch out to see the
/// whole world, zoom in to the city. The city is ONE district of the
/// map, not the whole screen. Online the map shows the shared world;
/// offline it shows your local wilds.
struct MapView: View {
    @EnvironmentObject var game: GameState
    @State private var selectedNode: NodeView?
    @State private var showReports = false
    /// The acceptance auto-open runs once, on the next runloop, so the
    /// sheet is never dropped during the first layout commit.
    @State private var autoOpened = false
    /// Opens the City tab (passed down from RootView, which owns the tab).
    var onOpenCity: () -> Void = {}
    /// A City-tab action from the bottom bar (Build/Train):
    /// RootView sets the pending action and switches to the City tab.
    var onCityAction: (CityAction) -> Void = { _ in }
    /// Opens the Wardens tab (the hero entry point on the top band).
    var onOpenWardens: () -> Void = {}
    /// Opens the Quests tab (the bottom bar's Quests action).
    var onOpenQuests: () -> Void = {}
    /// Camera state: the world canvas is drawn at world size and scaled.
    @State private var zoomScale: CGFloat = CGFloat(WorldCamera.worldPreset)
    @State private var baseZoomScale: CGFloat = 0.22
    @State private var fitScale: CGFloat = 0.22
    @State private var zoomMode = "Whole world"
    /// The map viewport's size, for the bounds-based region focus
    /// (review §6(i)): focusRegion fits the live POI bounds against
    /// the unobstructed viewport.
    @State private var mapViewportSize: CGSize = .zero

    /// The first den that can still be marched on — the March bar
    /// action's target, and the March button's enabled state.
    private var firstUndefeatedDen: NodeView? { game.nodes.first { !$0.defeated } }

    var body: some View {
        let theme = ThemePack.active
        // §5.4 layout (review addendum fix 2): the top band (48pt) and
        // the 8-action bottom bar (48pt) frame a FULL-WIDTH map
        // viewport (294pt). The 300pt AP/Marches rail is gone — AP
        // lives in the top band, marches live on the map and in the
        // active-march strip. No NavigationStack: its nav bar broke
        // the 48pt top band. The ScrollViewReader sits above the
        // VStack so the bottom bar can drive the camera (World,
        // Alliance) instead of floating over the map.
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                TopBandView(theme: theme, onOpenWardens: onOpenWardens,
                            onOpenReports: { showReports = true })
                mapCamera(theme, proxy: proxy)
                if !game.marches.isEmpty {
                    MarchStripView()
                }
                BottomActionBar(marchAvailable: firstUndefeatedDen != nil,
                                onCity: onOpenCity,
                                onWorld: { zoomToWorld(proxy) },
                                onBuild: { onCityAction(.build) },
                                onTrain: { onCityAction(.train) },
                                onMarch: { selectedNode = firstUndefeatedDen },
                                onWardens: onOpenWardens,
                                onAlliance: { zoomToRegion(proxy, anchor: "region-alliance", mode: "Alliance Territory") },
                                onQuests: onOpenQuests)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(theme.background)
            .task {
                // Retention acceptance opens the march composer directly —
                // never by tapping a tiny map cell. Yield first so the
                // sheet is not dropped during the first layout commit.
                await Task.yield()
                tryAutoOpenMarch()
            }
            .onChange(of: game.nodes.count) { _, _ in tryAutoOpenMarch() }
            .onChange(of: game.marches.count) { _, _ in tryAutoOpenMarch() }
            .sheet(item: $selectedNode) { node in
                MarchSheet(node: node)
            }
            .sheet(isPresented: $showReports) {
                ReportsView()
            }
        }
    }

    // MARK: - Camera: expansion strip + zoom row + scroll/zoom canvas
    //
    // The map fills the middle row; the HUD sits on its EDGES as
    // overlays (strip + zoom row on top) — never as a full-size
    // VStack over the canvas. A full-size overlay VStack swallows taps
    // in its empty middle (CI run 48296964822: the district tap
    // synthesized but the tab never switched, no sheet, no selection
    // — the tap never reached the canvas). Edge overlays are sized to
    // their content, so the middle of the world is tappable: district,
    // buildings, dens. The bottom bar is NOT an overlay here — it is
    // the VStack's bottom row (§5.4), so it never covers the map's
    // bottom edge. The ScrollViewReader lives in the body, so the bar
    // can drive the camera.

    private func mapCamera(_ theme: ThemePack, proxy: ScrollViewProxy) -> some View {
        GeometryReader { geo in
            ScrollView([.horizontal, .vertical]) {
                WorldMapCanvas(selectedNode: $selectedNode, onOpenCity: onOpenCity)
                    .scaleEffect(zoomScale, anchor: .topLeading)
                    .frame(width: WorldMapGeometry.width * zoomScale,
                           height: WorldMapGeometry.projectedHeight * zoomScale,
                           alignment: .topLeading)
            }
            .accessibilityIdentifier("worldmap-scroll")
            .gesture(MagnificationGesture()
                .onChanged { value in
                    zoomScale = CGFloat(WorldCamera.clampZoom(Double(baseZoomScale * value)))
                    zoomMode = "Custom"
                }
                .onEnded { value in
                    baseZoomScale = min(2.5, max(0.15, baseZoomScale * value))
                })
            .cornerRadius(12)
            .onAppear { mapViewportSize = geo.size; fitFrom(geo) }
            .onChange(of: geo.size) { _, newSize in mapViewportSize = newSize; fitFrom(geo) }
            // Top edge: expansion strip + zoom row + the pinch hint
            // on its own line (it crowded the zoom row and squeezed
            // HOME to "HOM / E", CI run 48302943892).
            .overlay(alignment: .top) {
                VStack(spacing: 8) {
                    expansionStrip(theme, proxy: proxy)
                    zoomRow(theme, proxy: proxy)
                    Text("Pinch to zoom • drag to pan")
                        .font(.caption2).foregroundColor(theme.textDim)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .frame(maxWidth: .infinity)
                .padding(8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The scale that fits the whole world in the canvas area (review
    /// §3.3 fit formula, clamped to the 0.18-2.20 zoom range). The HUD
    /// floats over the map, so the fit is against the whole column,
    /// not the leftover strip.
    private func fitFrom(_ geo: GeometryProxy) {
        let clamped = CGFloat(WorldCamera.fitScale(viewportWidth: Double(geo.size.width),
                                                   viewportHeight: Double(geo.size.height)))
        guard abs(clamped - fitScale) > 0.005 else { return }
        fitScale = clamped
        if zoomMode == "Whole world" {
            zoomScale = clamped
            baseZoomScale = clamped
        }
    }

    /// Zoom presets animate (MAP-SPEC §1: seamless zoom with a zoom
    /// animation on transition). The pinch gesture stays live.
    /// "Whole world" never zooms below the World preset (0.30): the
    /// whole 128x128 world cannot fit a phone's visible map area
    /// (the AP rail + expansion strip + zoom row leave ~160pt), so
    /// the fit would shrink it to an unreadable postage stamp. The
    /// World preset (district + surroundings, review §3.3) is the
    /// useful whole-world view on a phone.
    private func zoomToWorld(_ proxy: ScrollViewProxy) {
        zoomMode = "Whole world"
        withAnimation(.easeInOut(duration: 0.6)) {
            zoomScale = max(fitScale, CGFloat(WorldCamera.worldPreset))
            baseZoomScale = zoomScale
        }
        // Scroll AFTER the zoom animation: scrolling on the next
        // runloop races the layout update, so the offset is computed
        // for the OLD canvas size and the district never centers (CI
        // run 48302943892: the district tap's hit point was off-screen
        // at y 455). The layout is at the new zoom by 1.0s. The scroll
        // is instant (no animation) so it lands exactly on the anchor
        // instead of animating against a still-settling layout.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            proxy.scrollTo("world-origin", anchor: .topLeading)
        }
    }

    private func zoomToCity(_ proxy: ScrollViewProxy) {
        zoomMode = "City"
        withAnimation(.easeInOut(duration: 0.6)) {
            zoomScale = CGFloat(WorldCamera.cityPreset)
            baseZoomScale = CGFloat(WorldCamera.cityPreset)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            proxy.scrollTo("region-capital", anchor: .center)
        }
    }

    /// Frost Dens focus (review §6(i)): the camera target comes from
    /// the LIVE DEN NODES' projected bounds — centroid + fit zoom via
    /// WorldCamera.focusRegion — not from the biome's geometric centre
    /// (mostly empty snow) and not from a scroll-view offset. The zoom
    /// and the scroll to the nodes-centroid anchor are one camera move,
    /// after the 0.6s zoom animation settles.
    private func focusDens(_ proxy: ScrollViewProxy) {
        let grid = game.mode == .offline ? 24 : 64
        let ox = game.mode == .offline ? 0 : game.mapOriginX
        let oy = game.mode == .offline ? 0 : game.mapOriginY
        let pts = game.nodes.filter { !$0.defeated }.map {
            WorldMapGeometry.project(WorldMapGeometry.densPoint(gridX: $0.x, gridY: $0.y, grid: grid, originX: ox, originY: oy))
        }
        let bounds = WorldCamera.bounds(of: pts.map { ($0.x, $0.y) }, padding: 80)
        let target = WorldCamera.focusRegion(bounds: bounds,
                                             viewportWidth: Double(mapViewportSize.width),
                                             viewportHeight: Double(mapViewportSize.height))
        zoomMode = "Frost Dens"
        withAnimation(.easeInOut(duration: 0.6)) {
            zoomScale = CGFloat(target.zoom)
            baseZoomScale = CGFloat(target.zoom)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            proxy.scrollTo("region-dens-focus", anchor: .center)
        }
    }

    private func zoomToRegion(_ proxy: ScrollViewProxy, anchor: String, mode: String) {
        zoomMode = mode
        withAnimation(.easeInOut(duration: 0.6)) {
            zoomScale = 0.45
            baseZoomScale = 0.45
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            proxy.scrollTo(anchor, anchor: .center)
        }
    }

    /// One on-screen +/− step, animated.
    private func zoomStep(closer: Bool) {
        zoomMode = "Custom"
        withAnimation(.easeInOut(duration: 0.4)) {
            zoomScale = CGFloat(WorldCamera.zoomed(Double(zoomScale), closer: closer))
            baseZoomScale = zoomScale
        }
    }

    // MARK: - Expansion strip: the map's growth order, on the map

    private var expansionStates: [WorldMapExpansion.StageState] {
        let citadel = game.snapshot?.buildings.first { $0.type == .citadel }?.level ?? 0
        let barracks = game.snapshot?.buildings.contains { $0.type == .barracks } ?? false
        let defeated = game.nodes.filter { $0.defeated }.count
        return WorldMapExpansion.stages(citadelLevel: citadel, hasBarracks: barracks,
                                        allianceJoined: false,
                                        defeatedNodeCount: defeated, totalNodeCount: game.nodes.count,
                                        seasonSystemsReady: false)
    }

    private func expansionStrip(_ theme: ThemePack, proxy: ScrollViewProxy) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(expansionStates.enumerated()), id: \.offset) { index, state in
                    stageChip(index: index, state: state, theme: theme, proxy: proxy)
                }
            }
        }
        .accessibilityIdentifier("worldmap-expansion-strip")
    }

    @ViewBuilder
    private func stageChip(index: Int, state: WorldMapExpansion.StageState,
                           theme: ThemePack, proxy: ScrollViewProxy) -> some View {
        let label = HStack(spacing: 6) {
            Text("\(index + 1)").font(.caption2).bold()
                .foregroundColor(state.unlocked ? .white : theme.textDim)
                .padding(4).background((state.unlocked ? theme.primary : theme.surface2))
                .clipShape(Circle())
            Text(state.stage.title).font(.caption).bold()
                .foregroundColor(state.unlocked ? theme.text : theme.textDim)
            Image(systemName: state.unlocked ? "checkmark.circle.fill" : "lock.fill")
                .font(.caption2).foregroundColor(state.unlocked ? theme.success : theme.textDim)
            if !state.unlocked {
                Text(state.stage.requirement).font(.caption2).foregroundColor(theme.textDim)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(theme.surface).cornerRadius(16)
        if state.unlocked {
            Button(action: {
                switch state.stage {
                case .capital: zoomToCity(proxy)
                case .nearWilds: zoomToRegion(proxy, anchor: "region-capital", mode: "Near Wilds")
                case .frostDens: focusDens(proxy)
                default: break
                }
            }) { label }
            .buttonStyle(.plain)
            .accessibilityIdentifier("worldmap-stage-\(state.stage.rawValue)")
        } else {
            label.accessibilityIdentifier("worldmap-stage-\(state.stage.rawValue)")
        }
    }

    /// Zoom presets + on-screen zoom controls (MAP-SPEC §1). The mode
    /// label is GONE whenever a preset is active (review §6(e)): the
    /// active pill IS the mode indicator (highlighted + accessibility
    /// value "active"); the label returns only in free-pan/custom-zoom
    /// state. A region focus (Frost Dens) has no zoom-row pill — its
    /// state lives on the expansion strip chip.
    private func zoomRow(_ theme: ThemePack, proxy: ScrollViewProxy) -> some View {
        HStack(spacing: 8) {
            Button("Whole world") { zoomToWorld(proxy) }
                .font(.caption).bold()
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(zoomMode == "Whole world" ? theme.primary.opacity(0.25) : theme.surface)
                .foregroundColor(theme.text).cornerRadius(8)
                .accessibilityIdentifier("worldmap-zoom-world")
                .accessibilityValue(zoomMode == "Whole world" ? "active" : "not active")
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            Button("City") { zoomToCity(proxy) }
                .font(.caption).bold()
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(zoomMode == "City" ? theme.primary.opacity(0.25) : theme.surface)
                .foregroundColor(theme.text).cornerRadius(8)
                .accessibilityIdentifier("worldmap-zoom-city")
                .accessibilityValue(zoomMode == "City" ? "active" : "not active")
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            if zoomMode == "Custom" {
                Text("Custom zoom").font(.caption).foregroundColor(theme.textDim)
                    .accessibilityIdentifier("worldmap-zoom-label")
            }
            Spacer()
            // On-screen zoom controls (MAP-SPEC §1): +/−/HOME from the
            // mock, plus pinch. HOME is the whole-world view.
            Button("+") { zoomStep(closer: true) }
                .font(.caption).bold()
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(theme.surface).foregroundColor(theme.text).cornerRadius(8)
                .accessibilityIdentifier("worldmap-zoom-in")
            Button("−") { zoomStep(closer: false) }
                .font(.caption).bold()
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(theme.surface).foregroundColor(theme.text).cornerRadius(8)
                .accessibilityIdentifier("worldmap-zoom-out")
            Button("HOME") { zoomToWorld(proxy) }
                .font(.caption).bold()
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(theme.surface).foregroundColor(theme.text).cornerRadius(8)
                .accessibilityIdentifier("worldmap-zoom-home")
                // Never wrap mid-word: the crowded row squeezed HOME
                // to "HOM / E" (CI run 48302943892 screenshot).
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    /// Acceptance auto-open, retried whenever the node/march lists settle:
    /// the first undefeated den with no march already heading to it.
    private func tryAutoOpenMarch() {
        guard !autoOpened,
              ProcessInfo.processInfo.arguments.contains("--show-march"),
              selectedNode == nil,
              let node = game.nodes.first(where: { n in
                  !n.defeated && !game.marches.contains { $0.tx == n.x && $0.ty == n.y }
              }) else { return }
        autoOpened = true
        selectedNode = node
    }

}

// MARK: - March composer

struct MarchSheet: View {
    @EnvironmentObject var game: GameState
    let node: NodeView
    @Environment(\.dismiss) var dismiss
    @State private var counts: [TroopType: Int] = [:]
    @State private var tier = 1
    @State private var primaryId: String?
    @State private var secondaryId: String?

    private var dominant: TroopType { TroopCounters.dominantType(nodeLevel: node.level) }

    var body: some View {
        let theme = ThemePack.active
        NavigationStack {
            // LANDSCAPE: den + counters on the left, commanders + troops
            // on the right. The whole composer scrolls: the sheet is only
            // ~402pt tall in landscape. The March button is a fixed
            // footer below the ScrollView (not inside it), so it is
            // always on screen.
            VStack(spacing: 0) {
                ScrollView {
                HStack(alignment: .top, spacing: 16) {
                    VStack(spacing: 12) {
                        themedImage(theme.enemySprite(name: node.name), systemFallback: "snowflake", size: 44)
                        Text(node.name).font(.title3).bold().foregroundColor(theme.text)
                        Text("Level \(node.level) \(theme.enemy.plural.singularized()) den")
                            .font(.caption).foregroundColor(theme.textDim)
                        // MATCH 3: the counter, stated before the player commits.
                        let counter = TroopCounters.weakAgainst(dominant)
                        Text("This den fields mostly \(theme.troop(dominant).name) — \(theme.troop(counter).name) are strong against them.")
                            .font(.caption).foregroundColor(theme.gold)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("march-counter-hint")
                        // MATCH 4: the AP cost, stated before the player commits.
                        HStack(spacing: 6) {
                            Image(systemName: "bolt.fill").foregroundColor(theme.gold)
                            Text("Costs \(ActionPoints.marchCost) Action Points — you have \(game.actionPoints)")
                                .font(.caption).foregroundColor(theme.text)
                        }
                        .accessibilityIdentifier("march-ap-cost")
                        if game.mode == .offline,
                           let losses = game.local.state.lossesByLevel[String(node.level)], losses > 0 {
                            Text("Scouts warn this pack has beaten you \(losses)×. Bring more troops — or find an easier den.")
                                .font(.caption).foregroundColor(theme.gold)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        HStack {
                            ForEach(1...game.maximumTroopTier, id: \.self) { t in
                                Button(action: { tier = t }) {
                                    Text(theme.tierName(t)).font(.caption).bold()
                                        .padding(.horizontal, 12).padding(.vertical, 8)
                                        .background(t == tier ? theme.primary : theme.surface)
                                        .foregroundColor(t == tier ? .white : theme.text)
                                        .cornerRadius(8)
                                }
                            }
                            Spacer()
                        }
                    }
                    .frame(maxWidth: .infinity)
                    VStack(spacing: 12) {
                        commanderPickers(theme)
                        ForEach(TroopType.allCases, id: \.self) { type in
                            let def = theme.troop(type)
                            let have = game.snapshot?.troops[tier]?[type] ?? 0
                            HStack {
                                // The role silhouette (review §6(h)): a
                                // soldier in the Inferno uniform, not an
                                // SF Symbol. v2 art drops in via theme
                                // art names when it exists.
                                if let sprite = theme.troopSprite(type: type, tier: tier),
                                   UIImage(named: sprite) != nil {
                                    themedImage(sprite, systemFallback: def.icon, size: 28)
                                } else {
                                    TroopFigure(index: (TroopType.allCases.firstIndex(of: type) ?? 0) + tier * 10,
                                                role: type, scale: 1.6)
                                        .frame(width: 26, height: 40, alignment: .bottom)
                                }
                                VStack(alignment: .leading) {
                                    Text(def.name).foregroundColor(theme.text)
                                    Text("Have \(have)").font(.caption).foregroundColor(theme.textDim)
                                }
                                Spacer()
                                // Explicit +/- controls, not a Stepper and
                                // not plain Buttons: neither reliably
                                // registers a tap inside the sheet's
                                // ScrollView (CI runs 48362163726 and
                                // 48389650447: Increment taps left the
                                // count at 0, so March! stayed disabled).
                                // A high-priority gesture takes precedence
                                // over the ScrollView's pan gesture (the
                                // district-marker fix that landed
                                // testWorldMap). The button trait keeps
                                // them discoverable as buttons for tests
                                // and VoiceOver.
                                Image(systemName: "minus.circle.fill")
                                    .font(.title3).foregroundColor(theme.textDim)
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                                    .opacity((counts[type] ?? 0) <= 0 ? 0.4 : 1)
                                    .highPriorityGesture(TapGesture().onEnded {
                                        counts[type] = max(0, (counts[type] ?? 0) - 1)
                                    })
                                    .accessibilityIdentifier("march-\(type.rawValue)-Decrement")
                                    .accessibilityLabel("March \(type.rawValue), Decrement")
                                    .accessibilityAddTraits(.isButton)
                                Image(systemName: "plus.circle.fill")
                                    .font(.title3).foregroundColor(theme.primary)
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                                    .opacity((counts[type] ?? 0) >= have ? 0.4 : 1)
                                    .highPriorityGesture(TapGesture().onEnded {
                                        counts[type] = min(have, (counts[type] ?? 0) + 1)
                                    })
                                    .accessibilityIdentifier("march-\(type.rawValue)-Increment")
                                    .accessibilityLabel("March \(type.rawValue), Increment")
                                    .accessibilityAddTraits(.isButton)
                                Text("\(counts[type] ?? 0)").foregroundColor(theme.text).frame(width: 40)
                            }
                            .padding(8).background(theme.surface).cornerRadius(10)
                        }
                        if total > 0 {
                            FormationPreview(counts: counts)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .padding()
            }
            // Fixed footer: the March button is always on screen, never
            // below the fold in the tall composer (CI run 48362163726:
            // its hit point was y 620, off-screen, so the tap never
            // launched the march). The composer scrolls above it.
            ThemedButton(title: "March! (\(troopCountLabel(total)))", enabled: total > 0 && game.actionPoints >= ActionPoints.marchCost) {
                Task {
                    await game.launchMarch(troops: counts.filter { $0.value > 0 }, tier: tier, node: node,
                                           primaryCommanderId: primaryId, secondaryCommanderId: secondaryId)
                    SoundManager.shared.play(.march)
                    Haptics.heavy()
                    dismiss()
                }
            }
            .accessibilityIdentifier("march-go")
            .padding()
            }
            .navigationTitle("Attack")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                if primaryId == nil { primaryId = game.marchPrimaryId }
                if secondaryId == nil { secondaryId = game.marchSecondaryId }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
    }

    /// MATCH 2: primary + secondary commander for this march. Primary
    /// talents and role apply; the secondary lends half their power.
    private func commanderPickers(_ theme: ThemePack) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Wardens leading this march").font(.headline).foregroundColor(theme.text)
            if game.commanders.isEmpty {
                Text("No wardens yet — recruit some from the Wardens tab and they can lead your marches.")
                    .font(.caption).foregroundColor(theme.textDim)
            }
            ForEach([("Primary", true), ("Secondary", false)], id: \.0) { label, isPrimary in
                HStack {
                    Text(label).font(.caption).bold().foregroundColor(theme.text).frame(width: 70, alignment: .leading)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(game.commanders) { c in
                                let selected = isPrimary ? primaryId == c.id : secondaryId == c.id
                                Button(action: {
                                    if isPrimary {
                                        primaryId = c.id
                                        if secondaryId == c.id { secondaryId = nil }
                                    } else {
                                        secondaryId = c.id
                                        if primaryId == c.id { primaryId = nil }
                                    }
                                }) {
                                    Text(c.key)
                                        .font(.caption).bold()
                                        .padding(.horizontal, 10).padding(.vertical, 6)
                                        .background(selected ? theme.primary : theme.surface)
                                        .foregroundColor(selected ? .white : theme.text)
                                        .cornerRadius(8)
                                }
                                .accessibilityIdentifier("march-\(isPrimary ? "primary" : "secondary")-\(c.id)")
                            }
                        }
                    }
                }
            }
        }
        .padding(10).background(theme.surface).cornerRadius(10)
    }

    private var total: Int { counts.values.reduce(0, +) }
}

/// The army the player is about to march, as soldiers — not numbers
/// (review §6(h)): one row per type in the march, up to six figures
/// per row, with the real count label. Shown only once troops are
/// picked, so the empty composer is unchanged.
struct FormationPreview: View {
    let counts: [TroopType: Int]

    var body: some View {
        let theme = ThemePack.active
        VStack(alignment: .leading, spacing: 8) {
            Text("Your formation").font(.headline).foregroundColor(theme.text)
            ForEach(TroopType.allCases, id: \.self) { type in
                if let count = counts[type], count > 0 {
                    HStack(alignment: .bottom, spacing: 2) {
                        ForEach(0..<min(count, 6), id: \.self) { i in
                            TroopFigure(index: i * 3 + (TroopType.allCases.firstIndex(of: type) ?? 0),
                                        role: type, scale: 1.8)
                        }
                        Text("×\(count) \(theme.troop(type).name)")
                            .font(.caption).bold().foregroundColor(theme.text)
                            .padding(.leading, 4)
                    }
                    .accessibilityIdentifier("formation-\(type.rawValue)")
                }
            }
        }
        .padding(8).background(theme.surface).cornerRadius(10)
    }
}

// MARK: - Battle reports

struct ReportsView: View {
    @EnvironmentObject var game: GameState
    @Environment(\.dismiss) var dismiss
    var body: some View {
        let theme = ThemePack.active
        NavigationStack {
            List {
                if game.reports.isEmpty {
                    Text("No battles yet. March on the \(theme.enemy.plural) to write history.")
                        .foregroundColor(theme.textDim)
                }
                ForEach(game.reports) { r in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Image(systemName: r.outcome == "victory" ? "trophy.fill" : "flag.slash.fill")
                                .foregroundColor(r.outcome == "victory" ? theme.gold : theme.danger)
                            Text(r.title).font(.headline).foregroundColor(theme.text)
                            Spacer()
                            Text(r.createdAt, style: .time).font(.caption).foregroundColor(theme.textDim)
                        }
                        Text(r.summary).font(.subheadline).foregroundColor(theme.textDim)
                        if let loot = r.loot, !loot.isEmpty {
                            HStack {
                                Image(systemName: "gift.fill").foregroundColor(theme.success)
                                Text("Loot: " + loot.map { "\($0.key) +\($0.value)" }.joined(separator: ", "))
                                    .font(.caption).foregroundColor(theme.success)
                            }
                        }
                        if let losses = r.attackerLosses, !losses.isEmpty {
                            Text("Lost: " + losses.filter { $0.value > 0 }.map { "\($0.value)× \($0.key)" }.joined(separator: ", "))
                                .font(.caption).foregroundColor(theme.danger)
                        }
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(theme.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .background(theme.background)
            .navigationTitle("Battle Reports")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

private extension String {
    func singularized() -> String {
        hasSuffix("s") ? String(dropLast()) : self
    }
}

import SwiftUI

/// The City tab: the tilted world, edge-to-edge behind a compact HUD.
/// Design review (Dec 9): the city is a living kingdom, not a
/// dashboard — the world takes ≥75–80% of the display; the HUD is a
/// compact top band, a collapsible quest strip, a builder status and
/// a bottom action bar. No side panel, no grid in normal play, no
/// building names until a building is selected. MAP-SPEC (Dec 9):
/// the kingdom is one district of a bigger world; the camera is the
/// MapView camera at the city scale — pinch/scroll zoom, drag to pan,
/// +/−/HOME on screen, default 0.65 (review §3.3 City preset — the
/// middle ground between the close city view and the district view).
struct CityView: View {
    @EnvironmentObject var game: GameState
    /// The shared world camera (Claude A1.4): centre + zoom + mode +
    /// generation, owned by RootView. City and World are presets on
    /// ONE persistent camera — switching tabs is a camera move, not a
    /// reload. The City tab clamps to the capital + 8 cells (A1.8).
    @ObservedObject var camera: WorldCameraModel
    @State private var selectedCell: CGPoint?
    @State private var selectedBuilding: BuildingView?
    /// A frost den tapped on the city map opens the march composer
    /// (the same MarchSheet as the World Map tab — one game).
    @State private var selectedNode: NodeView?
    @State private var showTrain = false
    @State private var showResearch = false
    /// Build mode: the plot grid shows, and only then. Tapping a plot
    /// selects its building or offers to build on it.
    @State private var buildMode = false
    /// The quest strip starts collapsed: the quest title only, so the
    /// world is the default view. Expanding shows the next unlock,
    /// streak and economy (the old side panel's content, compact).
    @State private var questExpanded = false
    /// Queue pill (kingdom slice 6, team decision Dec 11): the
    /// active queue floats as a right-edge pill, not a full-width
    /// banner. Collapsed it still carries label + countdown +
    /// Speed up; tapping expands to cancel / all-queues actions.
    @State private var queuePillExpanded = false
    /// One deterministic camera (v2 Priority 1): centre (canvas
    /// coords) + zoom + mode, shared with the World Map tab's camera
    /// contract. The canvas is positioned by MapCamera.offset; pan
    /// and pinch write this state; presets set it directly. No
    /// ScrollViewReader, no delayed scrollTo.
    @State private var mapViewportSize: CGSize = .zero
    @State private var visibleWorldRect: CGRect = CGRect(x: 0, y: 0, width: 8192, height: 4096)
    @StateObject private var receipt = SceneReceipt()
    @State private var dragAnchor: CGPoint? = nil
    @State private var pinchBaseZoom: Double? = nil
    /// The world point under the fingers when the pinch started
    /// (MagnifyGesture startAnchor) — it stays under them.
    @State private var pinchAnchorWorld: (x: Double, y: Double)? = nil
    /// Opens the all-queues screen (presented as a sheet by RootView).
    var onShowQueues: () -> Void = {}
    /// Opens the Quests tab (passed down from RootView, which owns the tab).
    var onOpenQuests: () -> Void = {}
    /// Opens the World Map tab (passed down from RootView).
    var onOpenWorld: () -> Void = {}
    /// Opens the Wardens tab (the hero entry point on the map).
    var onOpenWardens: () -> Void = {}
    /// Opens the Settings tab (the gear in the top band — the native
    /// tab bar is hidden on the City/World tabs, v2 Priority 1).
    var onOpenSettings: () -> Void = {}
    /// A pending action from the World Map tab's bottom bar (set by
    /// RootView): train / research / build, opened once, then cleared.
    @Binding var cityAction: CityAction
    /// The acceptance auto-open runs once, on the next runloop, so the
    /// sheet is never dropped during the first layout commit.
    @State private var autoOpened = false

    /// The first den that can still be marched on — the March bar
    /// action's target, and the March button's enabled state.
    private var firstUndefeatedDen: NodeView? { game.nodes.first { !$0.defeated } }

    var body: some View {
        let theme = ThemePack.active
        GeometryReader { geo in
            let offset = MapCamera.offset(center: (Double(camera.center.x), Double(camera.center.y)),
                                          zoom: Double(camera.zoom),
                                          viewport: (Double(geo.size.width), Double(geo.size.height)))
            ZStack(alignment: .topLeading) {
                    // The world, edge-to-edge behind the HUD.
                    WorldMapCanvas(selectedNode: $selectedNode,
                                   onSelectBuilding: { selectedBuilding = $0 },
                                   onSelectCell: { selectedCell = $0 },
                                   zoomScale: CGFloat(camera.zoom), cameraCenter: CGPoint(x: camera.center.x, y: camera.center.y),
                                   visibleWorldRect: visibleWorldRect,
                                   receipt: receipt,
                                   debugGrid: ProcessInfo.processInfo.arguments.contains("--debug-grid"),
                                   buildMode: buildMode)
                        .frame(width: WorldMapGeometry.width, height: WorldMapGeometry.projectedHeight)
                        .scaleEffect(CGFloat(camera.zoom), anchor: .topLeading)
                        .offset(x: offset.x, y: offset.y)
                    // No accessibilityIdentifier on the canvas itself:
                    // an ancestor identifier hides the descendants'
                    // own ids in the AX tree (buildings, grid cells,
                    // nodes all reported the canvas id, so no test
                    // could query them — CI 48447443754 testCityHUD).
                    // Scene receipt, exposed for the capture gates (v2 P2).
                    Color.clear.frame(width: 1, height: 1)
                        .accessibilityIdentifier("citymap-scene-receipt")
                        .accessibilityLabel(receipt.diagnostics)
                        .accessibilityValue(receipt.ready ? "ready" : "not-ready")
                    // Subtle corner vignette (round 4, same as the Map
                    // tab): over the map, under the HUD, never taps.
                    Rectangle()
                        .fill(RadialGradient(
                            gradient: Gradient(colors: [.clear, Color.black.opacity(0.12)]),
                            center: .center, startRadius: 0,
                            endRadius: max(geo.size.width, geo.size.height) * 0.7))
                        .frame(width: geo.size.width, height: geo.size.height)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    // HUD on the EDGES as overlays — top band + quest
                    // strip + builder status on top, action bar at the
                    // bottom. Never a full-size VStack over the canvas:
                    // that swallows taps in its empty middle (CI run
                    // 48296964822: the World Map tab's district tap never
                    // reached the canvas). Edge overlays are sized to
                    // their content, so buildings and plots in the middle
                    // stay tappable. The overlays attach to the ZStack
                    // (framed to the viewport below), never to the 1x1
                    // receipt view — an overlay takes its base view's
                    // size, and 1pt would crush the HUD.
                }
                // The ZStack must be exactly the viewport: without this
                // frame it sizes to the 8192x4096 canvas and spills over
                // the HUD. The clip cuts the canvas to the viewport.
                // alignment .topLeading is load-bearing: .frame defaults
                // to .center, which centres the 8192x4096 content in
                // the viewport frame and shifts the whole canvas
                // off-screen by (-3721,-1857) (CI 48447443754: black
                // map, every canvas element at negative coords). The
                // canvas offset is computed from the viewport's
                // topLeading corner, so the content must anchor there too.
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                .clipped()
                .overlay(alignment: .top) { topOverlay(theme, geo: geo) }
                // Kingdom slice 1 trimmed (other-guys r2): NO
                // left-edge slot column — deferred until Henry's
                // queue-pill decision (slice 6). Idle queues nag via amber
                // badges on the existing bottom-bar icons; slot
                // counts live in the Queues sheet.
                .overlay(alignment: .bottom) { bottomOverlay(theme, geo: geo) }
                // Zoom controls on the right edge, clear of the HUD.
                .overlay(alignment: .trailing) { zoomOverlay(theme, geo: geo) }
                // The drag must not swallow child taps: a plain
                // .gesture() on this container competes with the
                // canvas tap and the building Buttons below it, and a
                // tap on the Citadel never reached either (CI
                // 48479468824 — Button present, tap synthesized, no
                // sheet). Simultaneous: a tap has no translation so
                // the drag does nothing, and a drag moves so the tap
                // gesture never fires.
                .simultaneousGesture(dragGesture.simultaneously(with: pinchGesture))
                .onAppear {
                    mapViewportSize = geo.size
                    camera.viewport = (Double(geo.size.width), Double(geo.size.height))
                    // The City clamp region (A1.8): the capital + 8
                    // cells, in canvas coords. The tab does NOT
                    // re-apply the City preset on appear — RootView
                    // applies the initial preset once, and the bar
                    // callbacks apply it on every switch.
                    let rect = WorldMapGeometry.projectedRect(for: WorldMapGeometry.capital)
                        .insetBy(dx: -256, dy: -128)
                    camera.clampRegion = (Double(rect.minX), Double(rect.minY),
                                          Double(rect.width), Double(rect.height))
                    // Seed the receipt on appear: without a camera move
                    // nothing calls syncCameraToReceipt (the onChanges
                    // below only fire on a change), so the receipt sat
                    // at gen=0 with a zero viewport and could never
                    // become ready (CI 48485978699 — GameFlow's scene
                    // gate timed out on a fresh City route that never
                    // moved the camera).
                    syncCameraToReceipt()
                }
                .onChange(of: geo.size) { _, newSize in
                    mapViewportSize = newSize
                    camera.viewport = (Double(newSize.width), Double(newSize.height))
                    camera.commit(mode: camera.mode)
                }
                // The shared camera also moves from outside this tab
                // (route switches from RootView / the World tab's bar)
                // — the receipt and the culled rect follow every move.
                .onChange(of: camera.center.x) { _, _ in syncCameraToReceipt() }
                .onChange(of: camera.center.y) { _, _ in syncCameraToReceipt() }
                .onChange(of: camera.zoom) { _, _ in syncCameraToReceipt() }
                .onChange(of: camera.generation) { _, _ in syncCameraToReceipt() }
                // Building sheet via isPresented, not .sheet(item:):
                // .sheet(item: $selectedBuilding) never presented — the
                // Citadel tap set the building but no sheet appeared
                // (CI 48497323501), while the Build sheet on the same
                // view, presented via isPresented on selectedCell,
                // opens fine from a map tap (retention testCityHUD).
                // Mirror the proven pattern.
                .sheet(isPresented: Binding(
                    get: { selectedBuilding != nil },
                    set: { if !$0 { selectedBuilding = nil } }
                )) {
                    if let b = selectedBuilding {
                        BuildingSheet(building: b)
                    }
                }
                .sheet(item: $selectedNode) { node in
                    MarchSheet(node: node)
                }
                .sheet(isPresented: Binding(
                    get: { selectedCell != nil },
                    set: { if !$0 { selectedCell = nil } }
                )) {
                    if let cell = selectedCell {
                        BuildSheet(cell: cell) { selectedCell = nil }
                    }
                }
                .sheet(isPresented: $showTrain) { TrainSheet() }
                .sheet(isPresented: $showResearch) { ResearchSheet() }
                .task {
                    // Retention acceptance opens the Train sheet directly.
                    // Yield first: a sheet set synchronously in onAppear can
                    // be dropped while the first layout is still committing
                    // (the march/troops failures of CI run 48257390680).
                    await Task.yield()
                    if !autoOpened {
                        autoOpened = true
                        if ProcessInfo.processInfo.arguments.contains("--show-troops") {
                            showTrain = true
                        }
                    }
                    applyCityAction()
                }
                .task {
                    // Scene receipt evaluation (v2 Priority 2): 0.25s cycles.
                    while !Task.isCancelled {
                        receipt.evaluate(contentHash: SceneReceipt.contentHash(for: game))
                        try? await Task.sleep(for: .milliseconds(250))
                    }
                }
                .onChange(of: cityAction) { _, _ in applyCityAction() }
        }
        // Full-bleed canvas (world-zoom lane, D1): the world canvas
        // runs edge to edge like the concept; the HUD keeps its
        // safe-area inset via geo.safeAreaInsets (see the zoom
        // column and the queue pill / march strip paddings).
        .ignoresSafeArea(.all, edges: .horizontal)
        .background(theme.background)
    }

    /// A pending action from the World Map tab's bottom bar: open the
    /// sheet / build mode once, then clear it so it never re-fires.
    private func applyCityAction() {
        switch cityAction {
        case .none: return
        case .train: showTrain = true
        case .research: showResearch = true
        case .build: buildMode = true
        case .alliance: zoomToAlliance()
        }
        cityAction = .none
    }

    /// The capital's projected centre (4096, 2048).
    private var capitalCenter: CGPoint {
        WorldMapGeometry.project(CGPoint(x: WorldMapGeometry.capital.midX,
                                         y: WorldMapGeometry.capital.midY))
    }

    private func receiptMode(for mode: String) -> SceneReceipt.Mode {
        switch mode {
        case "City": return .city
        case "Whole world": return .world
        case "Frost Dens": return .dens
        default: return .custom
        }
    }

    /// One-finger pan (v2 Priority 1): the centre moves by the
    /// negative screen delta over zoom. A manual pan clears the
    /// preset state — the mode becomes Custom. minimumDistance 8: a
    /// tap (no movement) still reaches the canvas children. The drag
    /// writes the shared camera live (no generation bump per frame);
    /// the end commits (clamp + bump).
    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                if dragAnchor == nil { dragAnchor = CGPoint(x: camera.center.x, y: camera.center.y) }
                let anchor = dragAnchor ?? CGPoint(x: camera.center.x, y: camera.center.y)
                let p = MapCamera.pannedCenter((Double(anchor.x), Double(anchor.y)),
                                               translation: (Double(value.translation.width),
                                                             Double(value.translation.height)),
                                               zoom: Double(camera.zoom))
                camera.center = p
                camera.mode = "Custom"
            }
            .onEnded { _ in
                dragAnchor = nil
                camera.commit(mode: "Custom")
                syncCameraToReceipt()
            }
    }

    /// Pinch zoom about the fingers (Claude A1.9): MagnifyGesture
    /// exposes the gesture's start anchor, so the world point under
    /// the fingers at pinch start stays under them through the pinch
    /// (MapCamera.pinchCenter, offline-tested). Writes the shared
    /// camera live; the end commits.
    private var pinchGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                if pinchBaseZoom == nil {
                    pinchBaseZoom = camera.zoom
                    let centroid = CGPoint(x: value.startAnchor.x * mapViewportSize.width,
                                           y: value.startAnchor.y * mapViewportSize.height)
                    pinchAnchorWorld = MapCamera.worldPoint(screen: (Double(centroid.x), Double(centroid.y)),
                                                            center: (Double(camera.center.x), Double(camera.center.y)),
                                                            zoom: Double(camera.zoom),
                                                            viewport: (Double(mapViewportSize.width), Double(mapViewportSize.height)))
                }
                guard let anchor = pinchAnchorWorld, let base = pinchBaseZoom else { return }
                let newZoom = WorldCamera.clampZoom(Double(base) * Double(value.magnification))
                let centroid = CGPoint(x: value.startAnchor.x * mapViewportSize.width,
                                       y: value.startAnchor.y * mapViewportSize.height)
                let c = MapCamera.pinchCenter(anchorWorld: anchor,
                                              centroid: (Double(centroid.x), Double(centroid.y)),
                                              newZoom: newZoom,
                                              viewport: (Double(mapViewportSize.width), Double(mapViewportSize.height)))
                camera.center = c
                camera.zoom = newZoom
                camera.mode = "Custom"
            }
            .onEnded { _ in
                pinchBaseZoom = nil
                pinchAnchorWorld = nil
                camera.commit(mode: "Custom")
                syncCameraToReceipt()
            }
    }

    /// The single camera setter: a preset / committed move on the
    /// shared camera (clamp + generation bump). Every preset, pan
    /// end and pinch end goes through here — no camera state is set
    /// anywhere else.
    private func applyCamera(center: CGPoint, zoom: CGFloat, mode: String, animated: Bool = true) {
        let apply = {
            camera.goTo(center: (Double(center.x), Double(center.y)),
                        zoom: Double(zoom), mode: mode)
            syncCameraToReceipt()
        }
        if animated {
            withAnimation(.easeInOut(duration: 0.6), apply)
        } else {
            apply()
        }
    }

    /// The receipt + visible rect follow the shared camera: any move
    /// (preset, drag, pinch, route switch) notes the camera and
    /// refreshes the culled rect. Called from applyCamera, gesture
    /// ends, and the camera's onChange observers in body.
    private func syncCameraToReceipt() {
        receipt.noteCamera(center: CGPoint(x: camera.center.x, y: camera.center.y),
                           zoom: CGFloat(camera.zoom),
                           viewport: CGRect(origin: .zero, size: mapViewportSize),
                           mode: receiptMode(for: camera.mode))
        updateVisibleRect()
    }

    /// The settled visible rect, quantized to 16-cell chunk
    /// boundaries + a one-chunk prefetch ring (v2 Priority 3).
    private func updateVisibleRect() {
        guard mapViewportSize.width > 0, mapViewportSize.height > 0 else { return }
        let vr = MapCamera.visibleRect(center: (Double(camera.center.x), Double(camera.center.y)),
                                       zoom: Double(camera.zoom),
                                       viewport: (Double(mapViewportSize.width), Double(mapViewportSize.height)))
        let corners = [
            WorldMapGeometry.unproject(CGPoint(x: vr.x, y: vr.y)),
            WorldMapGeometry.unproject(CGPoint(x: vr.x + vr.width, y: vr.y)),
            WorldMapGeometry.unproject(CGPoint(x: vr.x, y: vr.y + vr.height)),
            WorldMapGeometry.unproject(CGPoint(x: vr.x + vr.width, y: vr.y + vr.height)),
        ]
        let us = corners.map(\.x), vs = corners.map(\.y)
        let u0 = max(0, Int(floor((us.min() ?? 0) / 16)) * 16 - 16)
        let v0 = max(0, Int(floor((vs.min() ?? 0) / 16)) * 16 - 16)
        let u1 = min(128, Int(ceil((us.max() ?? 128) / 16)) * 16 + 16)
        let v1 = min(128, Int(ceil((vs.max() ?? 128) / 16)) * 16 + 16)
        let rect = CGRect(x: CGFloat(u0), y: CGFloat(v0),
                          width: CGFloat(max(0, u1 - u0)), height: CGFloat(max(0, v1 - v0)))
        visibleWorldRect = WorldMapGeometry.projectedRect(for: rect)
    }

    /// One on-screen +/− step, animated (MAP-SPEC §1).
    private func zoomStep(closer: Bool) {
        let z = CGFloat(WorldCamera.zoomed(Double(camera.zoom), closer: closer))
        applyCamera(center: CGPoint(x: camera.center.x, y: camera.center.y), zoom: z, mode: "Custom")
    }

    /// HOME: back to the default city view, animated — the zoom
    /// derived from the district (round 4), not a hard-coded preset.
    private func zoomHome() {
        applyCamera(center: capitalCenter, zoom: CGFloat(camera.cityZoom()), mode: "City")
    }

    /// Alliance: the camera flies to the locked alliance territory —
    /// the expansion order, shown on the map (Package B unlocks it).
    private func zoomToAlliance() {
        let c = WorldMapGeometry.project(CGPoint(x: WorldMapGeometry.alliance.midX,
                                                 y: WorldMapGeometry.alliance.midY))
        applyCamera(center: c, zoom: 0.45, mode: "Alliance Territory")
    }

    /// Entering build mode shows the district so plots are visible
    /// and tappable. At the default city zoom most plots are
    /// off-screen (CI run 48302943892: plot 26 sat at x -584, its tap
    /// had no hit point). Zoom to the City preset on the capital.
    private func toggleBuildMode() {
        buildMode.toggle()
        Haptics.tap()
        guard buildMode else { return }
        applyCamera(center: capitalCenter, zoom: CGFloat(camera.cityZoom()), mode: "City")
    }


    private func zoomButton(_ theme: ThemePack, label: String, id: String, small: Bool = false,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(small ? .caption2 : .title3).bold()
                .frame(width: 44, height: 44)
                .background(Color(hex: "10243E").opacity(0.94)) // slice15 mock navy zoom cards
                .foregroundColor(theme.text)
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(theme.gold.opacity(0.55), lineWidth: 1)) // r16
                .cornerRadius(10)
        }
        .accessibilityIdentifier(id)
    }

    // MARK: - Top band: badge + resources + streak + hero

    /// The shared §5.4 top band (TopBandView in UIHelpers): the same
    /// band on the City and World Map tabs, with AP in the badge.
    /// Full-bleed canvas: the scrim runs edge to edge, the content
    /// keeps the safe-area inset.
    private func topBand(_ theme: ThemePack, insets: EdgeInsets) -> some View {
        TopBandView(theme: theme, onOpenWardens: onOpenWardens,
                    onOpenSettings: onOpenSettings, contentInsets: insets)
    }

    // MARK: - Quest strip (collapsible, upper-left)

    /// The quest strip (round 4): the main quest, always visible on
    /// the map, styled like the concept's single chip — scroll icon,
    /// title, progress, collapse chevron, gold hairline border. No
    /// "What to do next" header and no "N/M done" counter — the
    /// concept has neither. Collapsed it is the title row; expanded
    /// it also shows the next unlock, the streak and the economy —
    /// the old side panel's content, compact, in a floating card
    /// instead of a third of the screen.
    private func questStrip(_ theme: ThemePack) -> some View {
        // Kingdom slice 1: claimable quests nag from home instead of
        // vanishing, and a quest whose work is running shows its
        // countdown instead of a frozen 0/1 (QuestPill priority).
        let display = game.questPillDisplay
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "scroll.fill").foregroundColor(theme.primary)
                switch display {
                case .claim(let q):
                    Button(action: onOpenQuests) {
                        Text("Claim: \(q.title)").font(.subheadline).bold().foregroundColor(theme.gold)
                            .lineLimit(2).minimumScaleFactor(0.85)
                    }
                    .accessibilityIdentifier("city-quest-card")
                    Text("\(q.progress)/\(q.target)").font(.caption2).foregroundColor(theme.gold)
                case .inProgress(let q, let endsAt):
                    Button(action: onOpenQuests) {
                        Text("\(fmtCountdown(to: endsAt)) · \(q.title)")
                            .font(.subheadline).bold().foregroundColor(theme.text)
                            .lineLimit(2).minimumScaleFactor(0.85).monospacedDigit()
                    }
                    .accessibilityIdentifier("city-quest-card")
                    Text("\(q.progress)/\(q.target)").font(.caption2).foregroundColor(theme.textDim)
                case .next(let q):
                    Button(action: onOpenQuests) {
                        Text(q.title).font(.subheadline).bold().foregroundColor(theme.text)
                            .lineLimit(2).minimumScaleFactor(0.85)
                    }
                    .accessibilityIdentifier("city-quest-card")
                    Text("\(q.progress)/\(q.target)").font(.caption2).foregroundColor(theme.textDim)
                case .allDone:
                    Text("All daily quests done — nice.")
                        .font(.subheadline).foregroundColor(theme.success)
                }
                Spacer()
                Button(action: { questExpanded.toggle(); Haptics.tap() }) {
                    Image(systemName: questExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption).foregroundColor(theme.textDim)
                        .frame(width: 36, height: 28)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("city-quest-collapse")
            }
            // Slice 13: mock quest card shows its progress bar
            // collapsed; expanded keeps its own (no duplicate).
            if !questExpanded {
                switch display {
                case .claim(let q), .inProgress(let q, _):
                    // Slice 14: count already sits beside the title
                    // (mock 3/5); progress is AX-visible, and a
                    // not-yet-started .next quest shows no empty bar.
                    ProgressView(value: Double(min(q.progress, q.target)),
                                 total: Double(max(q.target, 1)))
                        .tint(theme.gold)
                        .accessibilityIdentifier("city-quest-progress")
                        .accessibilityLabel("Quest progress \(q.progress) of \(q.target)")
                case .next, .allDone:
                    EmptyView()
                }
            }
            if questExpanded {
                // Progress + reward in every state (r3 regression:
                // expanded card lost both outside .claim).
                switch display {
                case .claim(let q), .inProgress(let q, _), .next(let q):
                    ProgressView(value: Double(min(q.progress, q.target)),
                                 total: Double(max(q.target, 1)))
                        .tint(theme.gold)
                    Text("Reward: 150 gold, 100 wood, 1 speedup")
                        .font(.caption2).foregroundColor(theme.gold)
                case .allDone:
                    EmptyView()
                }
                Divider()
                unlockRow(theme)
                streakRow(theme)
                economyRow(theme)
            }
        }
        .padding(10)
        .background(Color(hex: "10243E").opacity(0.94)) // slice15 mock navy quest card
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(theme.gold.opacity(0.6), lineWidth: 1))
        .cornerRadius(12)
        // Slice 13: 264 truncated "42m 4s · Raise a…" in the
        // slice-12 capture; 296 fits countdown + title.
        .frame(width: 296)
    }

    // Round 4: the next-unlock chip is DELETED — it duplicated the
    // quest strip (both opened the same unlock detail) and the
    // concept has one chip. The next unlock still shows in the
    // strip's expanded state (unlockRow) and in the Quests tab.

    /// The nearest unlock: troop tier gate, next research, or Citadel level.
    private func unlockRow(_ theme: ThemePack) -> some View {
        let unlock = game.local.nextUnlock()
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Image(systemName: "lock.open.fill").foregroundColor(theme.gold)
                Text("Next unlock").font(.caption).bold().foregroundColor(theme.text)
            }
            Text(unlock.title).font(.subheadline).bold().foregroundColor(theme.text)
            Text(unlock.detail).font(.caption2).foregroundColor(theme.textDim)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Daily login streak. Warm, never punishing: a missed day just
    /// restarts the count — nothing is lost, nothing expires.
    private func streakRow(_ theme: ThemePack) -> some View {
        let days = game.local.state.streakDays
        return HStack(spacing: 8) {
            Image(systemName: "flame.fill").foregroundColor(theme.primary)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(days)-day streak").font(.subheadline).bold().foregroundColor(theme.text)
                Text("Come back tomorrow to keep it warm.")
                    .font(.caption2).foregroundColor(theme.textDim)
            }
            Spacer()
        }
    }

    /// What the kingdom earns per hour, from real production rates.
    private func economyRow(_ theme: ThemePack) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "chart.line.uptrend.xyaxis").foregroundColor(theme.primary)
                Text("Economy").font(.caption).bold().foregroundColor(theme.text)
            }
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                ForEach(ResourceKind.allCases, id: \.self) { kind in
                    if let r = game.local.state.resources[kind.rawValue], r.ratePerSec > 0 {
                        HStack(spacing: 4) {
                            themedImage(theme.resourceIcon(kind), systemFallback: kind.icon, size: 14)
                            Text("+\(compactRate(r.ratePerSec * 3600))/hr")
                                .font(.caption).bold().foregroundColor(theme.success)
                                .monospacedDigit()
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("city-economy")
    }

    private func compactRate(_ v: Double) -> String {
        if v >= 1_000_000 { return String(format: "%.1fM", v / 1_000_000) }
        if v >= 10_000 { return String(format: "%.1fK", v / 1_000) }
        return "\(Int(v))"
    }

    // MARK: - HUD overlays (extracted: body type-check timeout,
    // CI 48771533724 CityView:69)

    @ViewBuilder
    private func topOverlay(_ theme: ThemePack, geo: GeometryProxy) -> some View {
        VStack(spacing: 8) {
            topBand(theme, insets: geo.safeAreaInsets)
            HStack(alignment: .top, spacing: 8) {
                questStrip(theme)
                Spacer()
                VStack(alignment: .trailing, spacing: 8) {
                    builderStatus(theme)
                    bankChip(theme)
                }
            }
            .padding(.leading, 10 + geo.safeAreaInsets.leading)
            .padding(.trailing, 10 + geo.safeAreaInsets.trailing)
            completionToast(theme)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func bottomOverlay(_ theme: ThemePack, geo: GeometryProxy) -> some View {
                    VStack(spacing: 8) {
                        if buildMode {
                            Text("Build mode — tap a cell to build, or a building to select it.")
                                .font(.caption).bold().foregroundColor(.white)
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(Color(hex: "2E1B0E").opacity(0.85))
                                .cornerRadius(8)
                                .accessibilityIdentifier("city-build-hint")
                        }
                        HStack {
                            Spacer()
                            activeQueuePill(theme)
                        }
                        // r7: collapse across an empty-queue gap so a
                        // later queue never appears pre-expanded.
                        .onChange(of: game.snapshot.map {
                            ($0.trainQueues + $0.buildQueues).isEmpty
                        } ?? true) { _, empty in
                            if empty { queuePillExpanded = false }
                        }
                        // Clear the zoom column on the right edge:
                        // the old banner's Speed up button sat under
                        // the HOME zoom button (CI run 48302943892
                        // city-hud). The 56pt clears the column;
                        // the safe-area inset keeps it clear of
                        // the sensor housing on the full-bleed canvas.
                        .padding(.leading, 10 + geo.safeAreaInsets.leading)
                        .padding(.trailing, 56 + geo.safeAreaInsets.trailing)
                        if !game.marches.isEmpty {
                            HStack {
                                Spacer()
                                MarchStripView()
                            }
                            .padding(.trailing, 56 + geo.safeAreaInsets.trailing)
                        }
                        BottomActionBar(buildMode: buildMode,
                                        marchAvailable: firstUndefeatedDen != nil,
                                        idleBadges: game.idleQueueKinds,
                                        onCity: { zoomHome() },
                                        onWorld: onOpenWorld,
                                        onBuild: { toggleBuildMode() },
                                        onTrain: { showTrain = true },
                                        onMarch: { selectedNode = firstUndefeatedDen },
                                        onWardens: onOpenWardens,
                                        onAlliance: { zoomToAlliance() },
                                        onQuests: onOpenQuests)
                    }
                    .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func zoomOverlay(_ theme: ThemePack, geo: GeometryProxy) -> some View {
                    VStack(spacing: 8) {
                        zoomButton(theme, label: "+", id: "city-zoom-in") {
                            zoomStep(closer: true)
                        }
                        zoomButton(theme, label: "−", id: "city-zoom-out") {
                            zoomStep(closer: false)
                        }
                        zoomButton(theme, label: "HOME", id: "city-zoom-home", small: true) {
                            zoomHome()
                        }
                    }
                    .padding(.trailing, 8 + geo.safeAreaInsets.trailing)
    }

    // MARK: - Completion toast (kingdom slice 1)

    /// Completion banner: the newest live completion, named. Ages
    /// out with GameState.completions (12s); the building itself
    /// glows in-world (WorldMapCanvas).
    @ViewBuilder
    private func completionToast(_ theme: ThemePack) -> some View {
        if let done = game.completions.last {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.seal.fill").foregroundColor(theme.gold)
                Text("\(done.label) — complete!").font(.caption).bold()
                    .foregroundColor(theme.text).lineLimit(1)
            }
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(Color(hex: "10243E").opacity(0.95))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(theme.gold, lineWidth: 1))
            .cornerRadius(10)
            .accessibilityIdentifier("city-completion-toast")
        }
    }

    /// Offline-bank collect chip (kingdom slice 2): visible fill
    /// meter toward the cap + one-tap free collect. Only while a
    /// bank is pending.
    @ViewBuilder
    private func bankChip(_ theme: ThemePack) -> some View {
        if game.mode == .offline, game.bankReceipt != nil, !game.pendingBank.isEmpty {
            Button(action: { game.collectBank(); Haptics.success() }) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image(systemName: "moon.stars.fill").foregroundColor(theme.gold)
                        Text("Banked \(OfflineBank.formatDuration(game.pendingBankSeconds)) — Collect")
                            .font(.caption).bold().foregroundColor(theme.text)
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 3).fill(theme.surface2)
                            RoundedRectangle(cornerRadius: 3).fill(theme.gold)
                                .frame(width: geo.size.width * OfflineBank.fillFraction(bankedSeconds: game.pendingBankSeconds))
                        }
                    }
                    .frame(height: 6)
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(Color(hex: "10243E").opacity(0.94))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(theme.gold.opacity(0.6), lineWidth: 1))
                .cornerRadius(10)
            }
            .accessibilityIdentifier("city-bank-chip")
        }
    }

    // MARK: - Builder status (upper-right)

    /// The builder status: the active build queue, or "Builder free".
    /// Tapping opens the Queues sheet.
    private func builderStatus(_ theme: ThemePack) -> some View {
        let active = game.snapshot?.buildQueues.first
        return Button(action: onShowQueues) {
            HStack(spacing: 6) {
                Image(systemName: "hammer.fill").foregroundColor(theme.gold)
                if let q = active {
                    Text("\(q.label) • \(fmtCountdown(to: q.endsAt))")
                        .font(.caption).bold().foregroundColor(theme.text)
                        .monospacedDigit()
                } else {
                    Text("Builder free").font(.caption).bold().foregroundColor(theme.text)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(Color(hex: "10243E").opacity(0.94))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(theme.gold.opacity(0.55), lineWidth: 1))
            .cornerRadius(10)
        }
        .accessibilityIdentifier("city-builder-status")
    }

    /// The most recently started active queue (train or build) as a
    /// right-edge floating pill above the action bar (kingdom
    /// slice 6, team decision Dec 11 — replaces the full-width
    /// queue banner, which covered the district's south half and
    /// the gatehouse). Collapsed: icon + label + countdown +
    /// "Speed up" stay one tap away (GameFlow's Speed up step,
    /// CI run 48296964822, must never need an expand first).
    /// Tapping the label expands the pill in place: full label,
    /// Cancel (build queues), and All queues (the Queues sheet,
    /// same destination as the builder status). Every queue
    /// action the banner carried stays reachable; the full list
    /// still lives in the Queues sheet. Hidden when no queue is
    /// active. A new queue taking over the pill collapses it, so
    /// expanded actions never point at a stale queue.
    @ViewBuilder
    private func activeQueuePill(_ theme: ThemePack) -> some View {
        if let snap = game.snapshot,
           let q = (snap.trainQueues + snap.buildQueues)
            .max(by: { ($0.startsAt ?? $0.endsAt) < ($1.startsAt ?? $1.endsAt) }) {
            let canSpeedup = game.mode == .offline || q.kind == "build"
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Button(action: {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            queuePillExpanded.toggle()
                        }
                        Haptics.tap()
                    }) {
                        HStack(spacing: 6) {
                            Image(systemName: q.kind == "build" ? "hammer.fill"
                                  : q.kind == "train" ? "shield.fill" : "book.fill")
                                .foregroundColor(theme.primary)
                            Text(q.label)
                                .font(.caption).bold().foregroundColor(theme.text)
                                .lineLimit(queuePillExpanded ? 2 : 1)
                                .frame(maxWidth: queuePillExpanded ? 220 : 150,
                                       alignment: .leading)
                            Text(fmtCountdown(to: q.endsAt))
                                .font(.caption).foregroundColor(theme.textDim)
                                .monospacedDigit().lineLimit(1)
                            Image(systemName: queuePillExpanded
                                  ? "chevron.down" : "chevron.up")
                                .font(.caption2).foregroundColor(theme.textDim)
                        }
                    }
                    .accessibilityIdentifier("city-queue-pill")
                    .accessibilityLabel("\(q.label), \(fmtCountdown(to: q.endsAt)) left")
                    .accessibilityHint(queuePillExpanded
                                       ? "Collapse queue actions"
                                       : "Expand queue actions")
                    if canSpeedup {
                        Button("Speed up") {
                            Task { await game.speedup(queueId: q.id) }
                        }
                        .font(.caption).bold()
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(theme.primary)
                        .foregroundColor(.white)
                        .cornerRadius(8)
                    }
                }
                if queuePillExpanded {
                    HStack(spacing: 8) {
                        if q.kind == "build" {
                            Button("Cancel build") {
                                Task { await game.cancelBuild(queueId: q.id) }
                            }
                            .font(.caption).bold()
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(theme.surface2)
                            .foregroundColor(theme.text)
                            .cornerRadius(8)
                            .accessibilityIdentifier("city-queue-cancel")
                        }
                        Button("All queues", action: onShowQueues)
                            .font(.caption).bold()
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(theme.surface2)
                            .foregroundColor(theme.text)
                            .cornerRadius(8)
                            .accessibilityIdentifier("city-queue-all")
                        Spacer()
                    }
                    // children:.contain so the row id does not hide the
                    // Cancel/All-queues button ids (ancestor-id trap).
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("city-queue-pill-expanded")
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Color(hex: "10243E").opacity(0.94))
            .overlay(RoundedRectangle(cornerRadius: 16)
                .stroke(theme.gold.opacity(0.6), lineWidth: 1))
            .cornerRadius(16)
            .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
            .onChange(of: q.id) { _, _ in queuePillExpanded = false }
        }
    }
}

// MARK: - Build sheet

struct BuildSheet: View {
    @EnvironmentObject var game: GameState
    let cell: CGPoint
    var onDone: () -> Void
    var body: some View {
        let theme = ThemePack.active
        NavigationStack {
            List {
                ForEach(BuildingKey.allCases, id: \.self) { key in
                    let def = theme.building(key)
                    // MAP-SPEC §2: producers are duplicable — a second
                    // farm on a free footprint is a new building. Unique
                    // structures show as built, not buildable.
                    let owned = game.snapshot?.buildings.filter { $0.type == key }.count ?? 0
                    let nextLevel = 1
                    // Only offer types whose footprint actually fits
                    // here (offline: DistrictGrid; online: always).
                    let placeable = game.canPlace(type: key, cell: cell)
                    if let cost = game.buildCost(type: key, level: nextLevel) {
                        if (key.isDuplicable || owned == 0) && placeable {
                            Button(action: {
                                Haptics.tap()
                                Task {
                                    // Success feedback only on success:
                                    // a refused build keeps the sheet up
                                    // with the error banner (Codex flag).
                                    if await game.build(type: key, cell: cell) {
                                        SoundManager.shared.play(.build)
                                        onDone()
                                    }
                                }
                            }) {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Image(systemName: def.icon).foregroundColor(theme.primary)
                                        Text(def.name).font(.headline).foregroundColor(theme.text)
                                        if owned == 0 {
                                            Text("NEW").font(.caption2).bold()
                                                .padding(.horizontal, 6).padding(.vertical, 2)
                                                .background(theme.success.opacity(0.2))
                                                .foregroundColor(theme.success)
                                                .cornerRadius(6)
                                        } else {
                                            Text("Owned ×\(owned) • Build another").font(.caption2).bold()
                                                .padding(.horizontal, 6).padding(.vertical, 2)
                                                .background(theme.primary.opacity(0.2))
                                                .foregroundColor(theme.primary)
                                                .cornerRadius(6)
                                        }
                                        Spacer()
                                        Text("Lv \(nextLevel)").font(.caption).foregroundColor(theme.gold)
                                    }
                                    Text(def.description).font(.caption).foregroundColor(theme.textDim)
                                    CostLine(cost: cost)
                                }
                                .padding(.vertical, 4)
                            }
                        } else {
                            HStack {
                                Image(systemName: def.icon).foregroundColor(theme.textDim)
                                Text(def.name).font(.headline).foregroundColor(theme.text)
                                Spacer()
                                Text(placeable ? "Built" : "No room here").font(.caption).foregroundColor(theme.success)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            .navigationTitle("Build")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onDone)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Building detail sheet

struct BuildingSheet: View {
    @EnvironmentObject var game: GameState
    let building: BuildingView
    @Environment(\.dismiss) var dismiss
    var body: some View {
        let theme = ThemePack.active
        let def = theme.building(building.type)
        VStack(spacing: 12) {
            themedImage(theme.buildingSprite(building.type, level: building.level),
                        systemFallback: def.icon, size: 96)
            Text(def.name).font(.title2).bold().foregroundColor(theme.text)
            Text("Level \(building.level)").foregroundColor(theme.gold)
            Text(def.flavor).italic().foregroundColor(theme.textDim)
            Text(def.description).foregroundColor(theme.textDim).multilineTextAlignment(.center)
            if building.state == "building" {
                Text("Construction is in progress. Use the queue to speed it up or cancel.")
                    .foregroundColor(theme.textDim)
            } else if building.level < game.maximumBuildingLevel(building.type),
               let cost = game.buildCost(type: building.type, level: building.level + 1) {
                CostLine(cost: cost)
                ThemedButton(title: "Upgrade to Lv \(building.level + 1)") {
                    Task {
                        if await game.build(type: building.type, cell: building.cell) {
                            SoundManager.shared.play(.build)
                            dismiss()
                        }
                    }
                }
            } else {
                Text("Max level reached").foregroundColor(theme.textDim)
            }
            Spacer()
        }
        .padding()
        // Close affordance, as an OVERLAY — not a row: in landscape
        // the sheet is full-screen (compact height ignores the
        // .medium detent), so there is no drag-to-dismiss and no way
        // out except the Upgrade button — at max level there is no
        // button at all, and a user who opens the detail and does
        // not want to upgrade is trapped. The X is the dismiss path
        // (and the UI test's), for every building state. It overlays
        // so it costs no vertical space: as a 44pt top row it pushed
        // the content 34pt past the 402pt sheet and the X itself
        // landed off-screen at y=-8 (CI 48535492096).
        .overlay(alignment: .topTrailing) {
            Button(action: { dismiss() }) {
                Image(systemName: "xmark")
                    .font(.headline).bold()
                    .foregroundColor(theme.textDim)
                    .frame(width: 44, height: 44)
                    .background(theme.surface)
                    .clipShape(Circle())
            }
            .accessibilityIdentifier("building-sheet-close")
            .accessibilityLabel("Close")
        }
        .presentationDetents([.medium])
    }
}

// MARK: - Train sheet

struct TrainSheet: View {
    @EnvironmentObject var game: GameState
    @Environment(\.dismiss) var dismiss
    @State private var counts: [TroopType: Int] = [:]
    @State private var tier = 1

    var body: some View {
        let theme = ThemePack.active
        let maxTier = game.maximumTroopTier
        NavigationStack {
            // LANDSCAPE: tiers + counter legend on the left, troop rows +
            // the Train button on the right. The sheet scrolls: landscape
            // height is only ~402pt.
            ScrollView {
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 12) {
                        // Tier picker (T2/T3 gated by Academy research)
                        HStack {
                            ForEach(1...3, id: \.self) { t in
                                Button(action: { if t <= maxTier { tier = t; Haptics.tap() } }) {
                                    Text(theme.tierName(t))
                                        .font(.caption).bold()
                                        .padding(.horizontal, 12).padding(.vertical, 8)
                                        .background(t == tier ? theme.primary : theme.surface)
                                        .foregroundColor(t == tier ? .white : (t <= maxTier ? theme.text : theme.textDim))
                                        .cornerRadius(8)
                                }
                                .disabled(t > maxTier)
                            }
                            Spacer()
                            if game.mode == .online { ServerBadge() }
                        }
                        if maxTier < 3 {
                            Text(game.mode == .offline ? "Higher tiers unlock via Academy research." : "This server currently reports troops without separate tiers. Only Tier 1 is available here.")
                                .font(.caption).foregroundColor(theme.textDim)
                        }
                        // MATCH 3: tier gates, stated plainly.
                        if game.mode == .offline {
                            ForEach(2...3, id: \.self) { t in
                                if let reason = game.local.tierLockReason(tier: t) {
                                    Text("\(theme.tierName(t)) locked — \(reason)")
                                        .font(.caption).foregroundColor(theme.gold)
                                        .accessibilityIdentifier("tier-lock-\(t)")
                                }
                            }
                        }
                        CounterLegendView()
                    }
                    .frame(maxWidth: .infinity)
                    VStack(spacing: 12) {
                        // MAP-SPEC §4: one Inferno uniform, every soldier
                        // different — the squad preview shows the variation.
                        HStack(spacing: 6) {
                            ForEach(0..<4, id: \.self) { i in TroopFigure(index: i) }
                            Text("One uniform, every soldier different")
                                .font(.caption).foregroundColor(theme.textDim)
                        }
                        .padding(8).background(theme.surface).cornerRadius(10)
                        ForEach(TroopType.allCases, id: \.self) { type in
                            let def = theme.troop(type)
                            HStack {
                                // The role silhouette (review §6(h)): a
                                // soldier in the Inferno uniform, not an
                                // SF Symbol.
                                TroopFigure(index: (TroopType.allCases.firstIndex(of: type) ?? 0) + tier * 10,
                                            role: type, scale: 1.6)
                                    .frame(width: 26, height: 40, alignment: .bottom)
                                VStack(alignment: .leading) {
                                    Text(def.name).foregroundColor(theme.text)
                                    Text(def.description).font(.caption).foregroundColor(theme.textDim)
                                }
                                Spacer()
                                Stepper("", value: Binding(
                                    get: { counts[type] ?? 0 },
                                    set: { counts[type] = max(0, min(500, $0)) }
                                ), in: 0...500, step: 5)
                                .labelsHidden()
                                .accessibilityLabel("Train \(type.rawValue)")
                                .accessibilityIdentifier("train-\(type.rawValue)")
                                Text("\(counts[type] ?? 0)").font(.headline)
                                    .foregroundColor(theme.text).frame(width: 44)
                            }
                            .padding(8)
                            .background(theme.surface)
                            .cornerRadius(10)
                        }
                        ThemedButton(title: "Train (\(troopCountLabel(total)))") {
                            Task {
                                if await game.train(troops: counts.filter { $0.value > 0 }, tier: tier) {
                                    SoundManager.shared.play(.march)
                                    dismiss()
                                }
                            }
                        }
                        .disabled(total == 0)
                    }
                    .frame(maxWidth: .infinity)
                }
                .padding()
            }
            .navigationTitle("Train Troops")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
    }

    private var total: Int { counts.values.reduce(0, +) }
}

// MARK: - Research sheet

struct ResearchSheet: View {
    @EnvironmentObject var game: GameState
    @Environment(\.dismiss) var dismiss
    var body: some View {
        let theme = ThemePack.active
        NavigationStack {
            List {
                if game.mode == .online {
                    Text("Academy research is available in your offline realm. This server does not yet provide online research.")
                }
                ForEach(game.mode == .offline ? theme.research : [], id: \.key) { def in
                    let done = game.snapshot?.research.contains(def.key) ?? false
                    let active = game.local.state.researchQueue?.refId == def.key
                    HStack {
                        Image(systemName: def.icon)
                            .foregroundColor(done ? theme.success : theme.primary)
                            .frame(width: 28)
                        VStack(alignment: .leading) {
                            Text(def.name).foregroundColor(theme.text)
                            Text(def.description).font(.caption).foregroundColor(theme.textDim)
                            if let cost = game.local.researchCost(key: def.key), !done, !active {
                                CostLine(cost: cost)
                            }
                            if active, let q = game.local.state.researchQueue {
                                Text(fmtCountdown(to: q.endsAt)).font(.caption)
                                    .foregroundColor(theme.gold).monospacedDigit()
                            }
                        }
                        Spacer()
                        if done {
                            Image(systemName: "checkmark.circle.fill").foregroundColor(theme.success)
                        } else if !active {
                            Button("Research") {
                                Task {
                                    if await game.startResearch(key: def.key) {
                                        SoundManager.shared.play(.coin)
                                    }
                                }
                            }
                            .font(.caption).bold()
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(theme.primary).foregroundColor(.white)
                            .cornerRadius(8)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle("Academy Research")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
    }
}

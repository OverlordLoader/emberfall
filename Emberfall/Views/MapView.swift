import SwiftUI

/// Loot keys read as names, not inventory ids (tome drops,
/// kingdom slice 1). File-level: ReportsView uses it too.
func lootName(_ key: String) -> String {
    if key.hasPrefix("tome_") {
        return key.dropFirst(5).replacingOccurrences(of: "-", with: " ").capitalized + " Tome"
    }
    return key.capitalized
}

/// One loot line, precomputed outside the view builder (the inline
/// sorted/map/joined chain timed out the type checker).
func lootLine(_ loot: [String: Int]) -> String {
    let parts: [String] = loot.sorted { $0.key < $1.key }
        .map { "\(lootName($0.key)) +\($0.value)" }
    return "Loot: " + parts.joined(separator: ", ")
}

/// The World Map tab: the city district inside a scrollable, zoomable
/// world — wilds beyond it (frost dens, marches), alliance territory,
/// Frostfront, Thaw War. The camera is the point: pinch out to see the
/// whole world, zoom in to the city. The city is ONE district of the
/// map, not the whole screen. Online the map shows the shared world;
/// offline it shows your local wilds.
///
/// Camera (Codex v2 Priority 1): ONE deterministic camera — centre
/// (canvas coords) + zoom + mode + generation — the shared
/// WorldCameraModel owned by RootView (Claude A1.4). The canvas is
/// positioned by MapCamera.offset inside a GeometryReader; pan and
/// pinch write this state; presets set it directly. No
/// ScrollViewReader, no delayed scrollTo, no scroll animation until
/// geometry is ready. Round 4: the map is FULL-BLEED (the whole
/// frame) with a slim floating top band and a slim floating bottom
/// bar — the old 48/294/48 letterbox is gone. HUD sits on the EDGES
/// as overlays sized to their content: one quest chip (top-left),
/// preset pills (top-right), +/- controls (right edge), region
/// labels tracking their regions, and the march toast (bottom-right).
/// The middle of the world stays tappable: district, buildings, dens.
struct MapView: View {
    @EnvironmentObject var game: GameState
    /// The shared world camera (Claude A1.4), owned by RootView.
    @ObservedObject var camera: WorldCameraModel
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
    /// Opens the Settings tab (the gear in the top band — the native
    /// tab bar is hidden on the City/World tabs, v2 Priority 1).
    var onOpenSettings: () -> Void = {}
    /// Opens the Quests tab (the bottom bar's Quests action).
    var onOpenQuests: () -> Void = {}

    /// One deterministic camera (v2 Priority 1): centre + zoom +
    /// mode, on the shared model. The receipt generation bumps on
    /// every camera move.
    /// The map viewport's size, for camera clamping and the receipt.
    @State private var mapViewportSize: CGSize = .zero
    /// The settled visible world rect (quantized to chunk boundaries
    /// + a one-chunk prefetch ring) — terrain detail is culled to it.
    @State private var visibleWorldRect: CGRect = CGRect(x: 0, y: 0, width: 8192, height: 4096)
    /// Focus node ids for the Frost Dens receipt (the cluster the
    /// camera is centred on); empty = all undefeated nodes.
    @State private var focusNodeIDs: Set<String> = []
    /// The scene/render receipt (v2 Priority 2): the canvas writes
    /// draw facts; the timer below evaluates readiness.
    @StateObject private var receipt = SceneReceipt()
    /// Drag anchor (the centre when the drag started — the gesture's
    /// translation is total, not incremental).
    @State private var dragAnchor: CGPoint? = nil
    /// Pinch base zoom (the zoom when the pinch started).
    @State private var pinchBaseZoom: Double? = nil
    /// The world point under the fingers when the pinch started
    /// (MagnifyGesture startAnchor) — it stays under them.
    @State private var pinchAnchorWorld: (x: Double, y: Double)? = nil

    /// The first den that can still be marched on — the March bar
    /// action's target, and the March button's enabled state.
    private var firstUndefeatedDen: NodeView? { game.nodes.first { !$0.defeated } }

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

    var body: some View {
        let theme = ThemePack.active
        // Round 4, full-bleed: the map fills the whole frame and the
        // HUD floats over it — one slim top band, one slim bottom
        // bar, nothing over the map's middle. The old VStack (48pt
        // band + 294pt letterboxed map + 48pt bar) is gone: the
        // district could not show open ground in a 294pt strip.
        // No NavigationStack: its nav bar broke the 48pt top band.
        ZStack(alignment: .topLeading) {
            mapViewport(theme)
            // The band runs full-bleed like the canvas (and like the
            // City tab's band — the two tabs must not show different
            // band widths); its content keeps the safe-area inset.
            GeometryReader { bandGeo in
                TopBandView(theme: theme, onOpenWardens: onOpenWardens,
                            onOpenReports: { showReports = true },
                            onOpenSettings: onOpenSettings,
                            contentInsets: bandGeo.safeAreaInsets)
                    .frame(maxWidth: .infinity)
            }
            .ignoresSafeArea(.all, edges: .horizontal)
            .frame(height: 36)
            VStack {
                Spacer()
                BottomActionBar(marchAvailable: firstUndefeatedDen != nil, idleBadges: game.idleQueueKinds,
                                onCity: onOpenCity,
                                onWorld: { zoomToWorld() },
                                onBuild: { onCityAction(.build) },
                                onTrain: { onCityAction(.train) },
                                onMarch: { selectedNode = firstUndefeatedDen },
                                onWardens: onOpenWardens,
                                onAlliance: { zoomToRegion() },
                                onQuests: onOpenQuests)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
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
        .task {
            // Scene receipt evaluation (v2 Priority 2): 0.25s cycles.
            // evaluate() re-dispatches to main when called off-main.
            while !Task.isCancelled {
                receipt.evaluate(contentHash: SceneReceipt.contentHash(for: game))
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
        .onChange(of: game.nodes.count) { _, _ in tryAutoOpenMarch() }
        .onChange(of: game.marches.count) { _, _ in tryAutoOpenMarch() }
        .sheet(item: $selectedNode) { node in
            MarchSheet(node: node)
        }
        .sheet(isPresented: $showReports) {
            ReportsView(onShowNode: { nodeId in
                showReports = false
                focusNode(id: nodeId)
            })
        }
    }

    // MARK: - Map viewport: deterministic offset camera
    //
    // The canvas is drawn at world size and positioned by
    // MapCamera.offset (screen = viewportCentre + zoom * (world -
    // centre)); the GeometryReader clips it to the viewport. HUD sits
    // on the EDGES as overlays sized to their content — never as a
    // full-size VStack over the canvas (a full-size overlay swallows
    // taps in its empty middle, CI run 48296964822). The middle of
    // the world stays tappable: district, buildings, dens.

    private func mapViewport(_ theme: ThemePack) -> some View {
        GeometryReader { geo in
            let offset = MapCamera.offset(center: (Double(camera.center.x), Double(camera.center.y)),
                                          zoom: Double(camera.zoom),
                                          viewport: (Double(geo.size.width), Double(geo.size.height)))
            ZStack(alignment: .topLeading) {
                WorldMapCanvas(selectedNode: $selectedNode, onOpenCity: onOpenCity,
                               zoomScale: CGFloat(camera.zoom), cameraCenter: CGPoint(x: camera.center.x, y: camera.center.y),
                               focusNodeIDs: focusNodeIDs,
                               visibleWorldRect: visibleWorldRect,
                               receipt: receipt,
                               debugGrid: ProcessInfo.processInfo.arguments.contains("--debug-grid"))
                    .frame(width: WorldMapGeometry.width, height: WorldMapGeometry.projectedHeight)
                    .scaleEffect(CGFloat(camera.zoom), anchor: .topLeading)
                    .offset(x: offset.x, y: offset.y)
                // Subtle corner vignette (round 4): the concept has
                // one, and it is the chosen world-edge treatment
                // (haze ring, not a cut). It sits over the map but
                // UNDER the HUD, and never eats taps.
                Rectangle()
                    .fill(RadialGradient(
                        gradient: Gradient(colors: [.clear, Color.black.opacity(0.12)]),
                        center: .center, startRadius: 0,
                        endRadius: max(geo.size.width, geo.size.height) * 0.7))
                    .frame(width: geo.size.width, height: geo.size.height)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                // No accessibilityIdentifier on the canvas itself: an
                // ancestor identifier hides the descendants' own ids
                // in the AX tree (buildings, nodes, region labels all
                // reported the canvas id, so no test could query them).
                // Scene receipt, exposed for the capture gates (v2 P2):
                // a 1x1 view, value "ready"/"not-ready", label = the
                // diagnostics string. It is never tapped, only read.
                Color.clear.frame(width: 1, height: 1)
                    .accessibilityIdentifier("worldmap-scene-receipt")
                    .accessibilityLabel(receipt.diagnostics)
                    .accessibilityValue(receipt.ready ? "ready" : "not-ready")
                // Round 4 overlays (screen coords; the map is
                // full-bleed now, so y is measured from the frame's
                // top, not from a 48pt band). One quest chip top-left
                // below the band, preset pills top-right below the
                // band, +/- controls at the right edge below them,
                // region labels tracking their regions, the march
                // toast bottom-right above the bar. Nothing over the
                // map's middle. The HUD keeps the safe-area inset
                // (geo.safeAreaInsets) — the canvas is full-bleed,
                // the controls are not under the sensor housing.
                questChip(theme)
                    .offset(x: 8 + geo.safeAreaInsets.leading, y: 56)
                presetPills(theme)
                    .frame(width: 200, alignment: .trailing)
                    .offset(x: geo.size.width - 208 - geo.safeAreaInsets.trailing, y: 56)
                cameraControls(theme)
                    .offset(x: geo.size.width - 52 - geo.safeAreaInsets.trailing, y: 140)
                // CAPITAL pill DELETED (world-zoom lane): its leader
                // line was the thin white line on the west wall run —
                // 52pt, 1pt thick, aimed at cell (56,64), one full
                // cell OUTSIDE the wall ring (ring starts at 57).
                // The district polygon is already the tap target.
                // Frost Dens region label — the map-native way to
                // focus the dens (v2 Priority 1: the expansion strip
                // is gone). A SIBLING of the canvas, not a child:
                // inside the canvas the canvas's highPriorityGesture
                // SpatialTap swallows the Button's tap (CI 48527379314
                // / 48535492096), and a highPriorityGesture on the
                // Button itself did not win over the ancestor's. As a
                // sibling it is a normal control and its tap fires
                // focusDens directly.
                frostDensLabel(theme, viewport: geo.size)
                regionLabel(for: .alliance, theme, viewport: geo.size)
                regionLabel(for: .frostfront, theme, viewport: geo.size)
                regionLabel(for: .thawWar, theme, viewport: geo.size)
                if !game.marches.isEmpty {
                    MarchStripView()
                        .padding(.trailing, 8 + geo.safeAreaInsets.trailing)
                        .padding(.bottom, 64)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                }
            }
            // The ZStack must be exactly the viewport: without this
            // frame it sizes to the 8192x4096 canvas and spills over
            // the top band and bottom bar. The clip cuts the canvas
            // to the viewport. alignment .topLeading is load-bearing:
            // .frame defaults to .center, which centres the 8192x4096
            // content in the viewport frame and shifts the whole
            // canvas off-screen by (-3721,-1857) (CI 48447443754:
            // black map, every canvas element at negative coords,
            // receipt at (-3659,-1857)). The canvas offset is computed
            // from the viewport's topLeading corner, so the content
            // must anchor there too.
            // No accessibilityIdentifier on this ZStack: an ancestor
            // identifier hides the descendants' own identifiers in the
            // AX tree (quest chip, preset pills, receipt, district,
            // region labels all reported 'worldmap-viewport'), so no
            // test could query them. Nothing queries the viewport id.
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .clipped()
            // Simultaneous, not .gesture(): a plain .gesture() on this
            // container competes with the canvas tap and the building
            // Buttons below it and swallows child taps (CI 48479468824).
            .simultaneousGesture(dragGesture.simultaneously(with: pinchGesture))
            .onAppear {
                mapViewportSize = geo.size
                camera.viewport = (Double(geo.size.width), Double(geo.size.height))
                // The World tab clamps to the whole world (no region).
                // It does NOT re-apply the World preset on appear —
                // RootView applies the initial preset once, and the
                // bar callbacks apply it on every switch.
                camera.clampRegion = nil
                // Seed the receipt on appear (same gen=0 trap as the
                // City tab: without a camera move nothing syncs it).
                syncCameraToReceipt()
            }
            .onChange(of: geo.size) { _, newSize in
                mapViewportSize = newSize
                camera.viewport = (Double(newSize.width), Double(newSize.height))
                camera.commit(mode: camera.mode)
            }
            // The shared camera also moves from outside this tab
            // (route switches from RootView / the City tab's bar) —
            // the receipt and the culled rect follow every move.
            .onChange(of: camera.center.x) { _, _ in syncCameraToReceipt() }
            .onChange(of: camera.center.y) { _, _ in syncCameraToReceipt() }
            .onChange(of: camera.zoom) { _, _ in syncCameraToReceipt() }
            .onChange(of: camera.generation) { _, _ in syncCameraToReceipt() }
        }
        // Full-bleed canvas (world-zoom lane, D1 — the highest-impact
        // single defect): the world canvas was confined to the
        // landscape safe area, leaving solid #141010 bars (14.2% of
        // every frame). The GeometryReader ignores the safe area
        // horizontally, so the canvas runs edge to edge like the
        // concept; the HUD keeps its inset via geo.safeAreaInsets.
        .ignoresSafeArea(.all, edges: .horizontal)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// One-finger pan: the centre moves by the negative screen delta
    /// over zoom (v2 Priority 1). A manual pan clears the preset
    /// state — the mode becomes Custom. minimumDistance 8: a tap
    /// (no movement) still reaches the canvas children. The drag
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

    // MARK: - Camera presets (all through applyCamera)

    /// "Whole world" = the World preset (0.30) centred on the
    /// district + surroundings (review §3.3). The old code scrolled
    /// to world-origin (0,0) — the empty corner of the world diamond
    /// (v2 Priority 1: fit the owned kingdom plus immediate
    /// wilds/route/objective bounds, not the empty bounding-box
    /// corner). The pill keeps its label; the framing is the World
    /// preset's established meaning.
    private func zoomToWorld() {
        focusNodeIDs = []
        applyCamera(center: capitalCenter, zoom: CGFloat(WorldCamera.worldPreset), mode: "Whole world")
    }

    private func zoomToCity() {
        focusNodeIDs = []
        applyCamera(center: capitalCenter, zoom: CGFloat(camera.cityZoom()), mode: "City")
    }

    /// HOME is gone in round 4 (the bottom bar's City action is the
    /// home control) — zoomHome is retired with it.

    /// Frost Dens focus (review §6(i), v2 Priority 1): the camera
    /// target comes from the LIVE DEN NODES — the densest cluster
    /// within 700 canvas points, fit against the unobstructed
    /// viewport (MapCamera.fitBounds, no legibility floor) — not
    /// from the biome's geometric centre (mostly empty snow). The
    /// cluster's node ids go to the canvas for the receipt.
    private func focusDens() {
        let live = game.nodes.filter { !$0.defeated }
        guard !live.isEmpty else {
            let c = WorldMapGeometry.project(CGPoint(x: WorldMapGeometry.frostDens.midX,
                                                     y: WorldMapGeometry.frostDens.midY))
            focusNodeIDs = []
            applyCamera(center: c, zoom: 0.45, mode: "Frost Dens")
            return
        }
        let grid = game.mode == .offline ? 24 : 64
        let ox = game.mode == .offline ? 0 : game.mapOriginX
        let oy = game.mode == .offline ? 0 : game.mapOriginY
        let projected: [(node: NodeView, point: CGPoint)] = live.map { n in
            (n, WorldMapGeometry.project(WorldMapGeometry.densPoint(gridX: n.x, gridY: n.y,
                                                                     grid: grid, originX: ox, originY: oy)))
        }
        let cluster = MapCamera.cluster(points: projected.map { (Double($0.point.x), Double($0.point.y)) },
                                        radius: 700)
        focusNodeIDs = Set(cluster.members.compactMap { m in
            projected.first { abs($0.point.x - CGFloat(m.x)) < 1 && abs($0.point.y - CGFloat(m.y)) < 1 }?.node.id
        })
        let bounds = WorldCamera.bounds(of: cluster.members, padding: 80)
        let fit = MapCamera.fitBounds((bounds.x, bounds.y, bounds.width, bounds.height),
                                      viewport: (Double(mapViewportSize.width), Double(mapViewportSize.height)))
        applyCamera(center: CGPoint(x: fit.centerX, y: fit.centerY), zoom: CGFloat(fit.zoom), mode: "Frost Dens")
    }

    /// Kingdom slice 4: a battle report leads back to where it
    /// happened — camera centred on that node, receipt naming it.
    private func focusNode(id: String) {
        guard let node = game.nodes.first(where: { $0.id == id }) else { return }
        let grid = game.mode == .offline ? 24 : 64
        let ox = game.mode == .offline ? 0 : game.mapOriginX
        let oy = game.mode == .offline ? 0 : game.mapOriginY
        let p = WorldMapGeometry.project(WorldMapGeometry.densPoint(
            gridX: node.x, gridY: node.y, grid: grid, originX: ox, originY: oy))
        focusNodeIDs = [node.id]
        applyCamera(center: p, zoom: 0.55, mode: node.holdingName ?? node.name)
    }

    /// Alliance territory: its centre at 0.45.
    private func zoomToRegion() {
        focusNodeIDs = []
        let c = WorldMapGeometry.project(CGPoint(x: WorldMapGeometry.alliance.midX,
                                                 y: WorldMapGeometry.alliance.midY))
        applyCamera(center: c, zoom: 0.45, mode: "Alliance Territory")
    }

    /// Focus a locked region (round 4): its centre at 0.45, so the
    /// player can see the region its label describes.
    private func focusRegion(_ stage: WorldMapExpansion.Stage) {
        focusNodeIDs = []
        let rect: CGRect
        switch stage {
        case .alliance: rect = WorldMapGeometry.alliance
        case .frostfront: rect = WorldMapGeometry.frostfront
        case .thawWar: rect = WorldMapGeometry.thawWar
        default: rect = WorldMapGeometry.alliance
        }
        let c = WorldMapGeometry.project(CGPoint(x: rect.midX, y: rect.midY))
        applyCamera(center: c, zoom: 0.45, mode: stage.title)
    }

    /// One on-screen +/− step, about the viewport centre.
    private func zoomStep(closer: Bool) {
        let z = CGFloat(WorldCamera.zoomed(Double(camera.zoom), closer: closer))
        applyCamera(center: CGPoint(x: camera.center.x, y: camera.center.y), zoom: z, mode: "Custom")
    }

    // MARK: - §5.4 overlays

    /// Compact quest chip (round 4): the active quest + progress,
    /// always visible on the map, styled like the concept's single
    /// chip (scroll icon, title, progress, gold hairline border).
    /// No "done/count" third counter — the concept has none.
    /// Tapping it opens Quests.
    private func questChip(_ theme: ThemePack) -> some View {
        // Kingdom slice 1: same QuestPill priority as the City strip
        // — claimable nags, running work counts down, never frozen.
        return Button(action: onOpenQuests) {
            HStack(spacing: 6) {
                Image(systemName: "scroll.fill").foregroundColor(theme.primary)
                switch game.questPillDisplay {
                case .claim(let q):
                    Text("Claim: \(q.title)").font(.caption).bold().foregroundColor(theme.gold).lineLimit(1)
                    Text("\(q.progress)/\(q.target)").font(.caption2).foregroundColor(theme.gold)
                case .inProgress(let q, let endsAt):
                    Text("\(q.title) — \(fmtCountdown(to: endsAt))")
                        .font(.caption).bold().foregroundColor(theme.text).lineLimit(1).monospacedDigit()
                    Text("\(q.progress)/\(q.target)").font(.caption2).foregroundColor(theme.textDim)
                case .next(let q):
                    Text(q.title).font(.caption).bold().foregroundColor(theme.text).lineLimit(1)
                    Text("\(q.progress)/\(q.target)").font(.caption2).foregroundColor(theme.textDim)
                case .allDone:
                    Text("All quests done").font(.caption).bold().foregroundColor(theme.success)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(theme.surface.opacity(0.94))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(theme.gold.opacity(0.6), lineWidth: 1))
            .cornerRadius(12)
        }
        .frame(maxWidth: 260, alignment: .leading)
        .accessibilityIdentifier("worldmap-quest-chip")
    }

    // Round 4: the next-unlock chip is DELETED — it duplicated the
    // quest chip (both opened Quests) and the concept has one chip.
    // The next unlock still shows in the quest strip's expanded
    // state on the City tab and in the Quests tab itself.

    /// Preset pills (review §6(e)): the active pill IS the mode
    /// indicator (highlighted + accessibility value "active"). The
    /// mode label returns only in free-pan/custom-zoom state.
    private func presetPills(_ theme: ThemePack) -> some View {
        HStack(spacing: 8) {
            presetPill(title: "Whole world", active: camera.mode == "Whole world",
                       id: "worldmap-zoom-world", theme: theme) { zoomToWorld() }
            presetPill(title: "City", active: camera.mode == "City",
                       id: "worldmap-zoom-city", theme: theme) { zoomToCity() }
            if camera.mode == "Custom" {
                Text("Custom zoom").font(.caption).foregroundColor(theme.textDim)
                    .accessibilityIdentifier("worldmap-zoom-label")
            }
        }
    }

    private func presetPill(title: String, active: Bool, id: String, theme: ThemePack,
                           action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.caption).bold()
            .padding(.horizontal, 10).padding(.vertical, 6)
            // The active pill IS the mode indicator (§6(e)): it must
            // read at a glance. The old primary-at-0.25 washed out
            // to pale peach on the pale map (CI 48505294011) — the
            // active pill is solid primary with white text now;
            // inactive is the dark surface with dim text.
            .background(active ? theme.primary : theme.surface)
            .foregroundColor(active ? .white : theme.textDim).cornerRadius(8)
            .accessibilityIdentifier(id)
            .accessibilityValue(active ? "active" : "not active")
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
    }

    /// Right camera controls (round 4): +/− only, at the right edge
    /// below the preset pills. HOME is gone — the bottom bar's City
    /// action is the home control (the test never asserted
    /// worldmap-zoom-home).
    private func cameraControls(_ theme: ThemePack) -> some View {
        VStack(spacing: 4) {
            controlButton("+", id: "worldmap-zoom-in", theme: theme) { zoomStep(closer: true) }
            controlButton("−", id: "worldmap-zoom-out", theme: theme) { zoomStep(closer: false) }
        }
    }

    private func controlButton(_ title: String, id: String, theme: ThemePack,
                               action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.caption).bold()
            .frame(width: 44, height: 44)
            .background(theme.surface).foregroundColor(theme.text).cornerRadius(8)
            .accessibilityIdentifier(id)
            .lineLimit(1)
    }

    /// (Deleted, world-zoom lane: the CAPITAL pill + leader line.
    /// The leader was the thin white line on the west wall run,
    /// aimed one cell outside the wall ring. The district polygon
    /// is the tap target.)
    /// The Frost Dens region label, in viewport coordinates — the
    /// map-native way to focus the dens (v2 Priority 1: the
    /// expansion strip is gone). Positioned from the region's
    /// projected bounds through MapCamera.screenPoint (the same
    /// transform as the canvas), anchored WEST of the region's west
    /// vertex so it clears the zoom controls (CI 48514743370).
    /// Verified: at World zoom it lands at absolute (611.6, 78.3),
    /// the same spot the canvas label occupied. No counter-scale: it
    /// is already in screen space, so it renders at a constant
    /// legible size at every zoom. It tracks the region as the camera
    /// moves and slides off-screen at City zoom, like any map label.
    /// Always rendered (never gated on being on screen): the test
    /// checks the button exists before any camera move, and an
    /// off-screen sibling still exists in the AX tree — it just is
    /// not hittable until the camera brings it on screen.
    /// CLAMPED when focused: with the camera centred on the den
    /// cluster, the west anchor lands off the left edge and the label
    /// reads as half a pill ("…ens / …ap", round-1 capture (c)). In
    /// Frost Dens mode the anchor is clamped to the viewport (8pt
    /// margins, 150x58 label) so the label is always fully on-screen;
    /// in other modes it tracks the region naturally.
    private func frostDensLabel(_ theme: ThemePack, viewport: CGSize) -> some View {
        let bounds = WorldMapGeometry.projectedRect(for: WorldMapGeometry.frostDens)
        let rawAnchor = MapCamera.screenPoint(world: (Double(bounds.minX - 186), Double(bounds.minY + 10)),
                                              center: (Double(camera.center.x), Double(camera.center.y)),
                                              zoom: Double(camera.zoom),
                                              viewport: (Double(viewport.width), Double(viewport.height)))
        // Dock clear of the top HUD strip in EVERY mode, not just
        // Frost Dens mode: at City zoom the undocked anchor lands on
        // the top-right preset pills and hides half of each (round-4
        // capture). The strip's bottom is ~96pt (48pt band + pills
        // row at y 56), and the +/- controls occupy the right 52pt
        // from y 140, so the label also stays left of that column.
        // Off-screen labels stay off-screen — only a label already
        // on screen is docked, so it still slides away with the
        // region like any map label. (The old round-2 rule docked
        // only in Frost Dens mode, which is how the regression
        // came back.)
        let w: CGFloat = 150, h: CGFloat = 58, m: CGFloat = 8
        let topClear: CGFloat = 96
        let rightClear: CGFloat = 60
        var ax = CGFloat(rawAnchor.x), ay = CGFloat(rawAnchor.y)
        if camera.mode == "Frost Dens" {
            ax = min(max(ax, m), viewport.width - w - rightClear)
            ay = min(max(ay, topClear), viewport.height - h - m)
        } else {
            if ax > -w && ax < viewport.width {
                ax = min(max(ax, m), viewport.width - w - rightClear)
            }
            if ay > -h && ay < viewport.height {
                ay = min(max(ay, topClear), viewport.height - h - m)
            }
        }
        let anchor = CGPoint(x: ax, y: ay)
        let count = game.nodes.filter { $0.kind == .campaign && !($0.campaignCleared || $0.defeated) }.count // remaining dens only; matches campaignCounts cleared predicate
        return Button(action: { focusDens() }) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Frost Dens").font(.headline).bold().foregroundColor(.white)
                // Short on purpose: the full "tap one to march"
                // subtitle ran off the right edge at World zoom
                // and under the zoom controls (CI 48514743370).
                Text("\(count) dens • tap").font(.caption).foregroundColor(.white.opacity(0.85))
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(Color(hex: "1F1812").opacity(0.88))
            .cornerRadius(10)
        }
        .buttonStyle(.plain)
        .offset(x: anchor.x, y: anchor.y)
        .accessibilityIdentifier("worldmap-region-frostDens")
    }

    /// A locked region's screen-space label (round 4): the region's
    /// name + its one-line requirement, in a small dark pill centred
    /// on the region's projected centre. It tracks the region as the
    /// camera moves and slides off-screen like any map label — but it
    /// is always rendered, so the title and requirement texts exist
    /// in the AX tree (the canvas used to paint them on a black
    /// diamond plate over the sprites; the plate is retired). Tapping
    /// it focuses the region.
    private func regionLabel(for stage: WorldMapExpansion.Stage, _ theme: ThemePack, viewport: CGSize) -> some View {
        let rect: CGRect
        switch stage {
        case .alliance: rect = WorldMapGeometry.alliance
        case .frostfront: rect = WorldMapGeometry.frostfront
        case .thawWar: rect = WorldMapGeometry.thawWar
        default: rect = WorldMapGeometry.alliance
        }
        let c = WorldMapGeometry.project(CGPoint(x: rect.midX, y: rect.midY))
        let s = MapCamera.screenPoint(world: (Double(c.x), Double(c.y)),
                                      center: (Double(camera.center.x), Double(camera.center.y)),
                                      zoom: Double(camera.zoom),
                                      viewport: (Double(viewport.width), Double(viewport.height)))
        // Same top-strip dock as the Frost Dens label: a region label
        // whose centre projects near the top-right would otherwise
        // land on the preset pills or the +/- controls. Off-screen
        // labels stay off-screen.
        let w: CGFloat = 150, h: CGFloat = 58, m: CGFloat = 8
        let topClear: CGFloat = 96
        let rightClear: CGFloat = 60
        var lx = CGFloat(s.x) - 75, ly = CGFloat(s.y) - 25
        if lx > -w && lx < viewport.width {
            lx = min(max(lx, m), viewport.width - w - rightClear)
        }
        if ly > -h && ly < viewport.height {
            ly = min(max(ly, topClear), viewport.height - h - m)
        }
        return Button(action: { focusRegion(stage) }) {
            VStack(alignment: .leading, spacing: 2) {
                Text(stage.title).font(.headline).bold().foregroundColor(.white)
                Text(stage.requirement).font(.caption2).foregroundColor(.white.opacity(0.85)).lineLimit(1)
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(Color(hex: "1F1812").opacity(0.88))
            .cornerRadius(10)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .contain)
        .offset(x: lx, y: ly)
        .accessibilityIdentifier("worldmap-region-\(stage.rawValue)")
    }

    /// Acceptance auto-open, retried whenever the node/march lists settle:
    /// the first undefeated den with no march already heading to it.
    private func tryAutoOpenMarch() {
        // Kingdom slice 4 acceptance: open the landmark composer.
        if !autoOpened,
           ProcessInfo.processInfo.arguments.contains("--show-frontier"),
           selectedNode == nil,
           let landmark = game.nodes.first(where: { $0.kind == .landmark }) {
            autoOpened = true
            selectedNode = landmark
            return
        }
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

    private func holdingSubtitle(_ theme: ThemePack) -> String {
        switch node.kind {
        case .landmark:
            return node.campaignCleared
                ? "Level \(node.level) frontier landmark — contract \(node.generation)"
                : "Level \(node.level) frontier landmark — first clear is permanent"
        case .renewable:
            return "Level \(node.level) \(node.role ?? "frontier") holding — contract \(node.generation)"
        case .relief:
            return "Level \(node.level) weakened pack"
        case .campaign:
            return "Level \(node.level) \(theme.enemy.plural.singularized()) den"
        }
    }

    private func rewardLine() -> String {
        let loot = FrontierEncounters.resourceLoot(kind: node.kind, role: node.role,
                                                   amount: node.amount ?? 0)
        let lootText = loot.sorted { $0.key < $1.key }
            .map { "\($0.value) \($0.key)" }.joined(separator: ", ")
        let tomes = FrontierEncounters.tomeReward(kind: node.kind, role: node.role)
        var line = "Victory pays \(lootText) + \(tomes.primary) tomes for the lead warden."
        if let interval = FrontierEncounters.respawnSeconds(kind: node.kind, holdingId: node.id) {
            line += " The holding renews \(Int(interval / 3600))h after a win."
        }
        return line
    }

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
                        Text(node.holdingName ?? node.name).font(.title3).bold().foregroundColor(theme.text)
                        Text(holdingSubtitle(theme))
                            .font(.caption).foregroundColor(theme.textDim)
                            .accessibilityIdentifier("march-node-kind")
                        // Kingdom slice 4: what this fight pays and
                        // whether it comes back, stated up front.
                        Text(rewardLine())
                            .font(.caption).foregroundColor(theme.success)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("march-reward-line")
                        // MATCH 3: the counter, stated before the player commits.
                        let counter = TroopCounters.weakAgainst(dominant)
                        Text("This pack fields mostly \(theme.troop(dominant).name) — \(theme.troop(counter).name) are strong against them.")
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
            // Dismiss FIRST, then launch the march in the background:
            // launchMarch -> refreshLocal re-renders the whole world
            // map, which stalls the main thread for 1-3s on the
            // simulator, so awaiting it before dismiss() left the sheet
            // fully up ~2.5s after the tap (CI 48548307076, 48555637507,
            // 48564727439 — testMarchScreenAP failed 3 of 4 runs on the
            // 3s march-go window). The dismiss does not depend on the
            // march result: launchMarch reports failures via lastError
            // on the map, which is still visible after the sheet closes.
            ThemedButton(title: "March! (\(troopCountLabel(total)))", enabled: total > 0 && game.actionPoints >= ActionPoints.marchCost) {
                dismiss()
                Task {
                    await game.launchMarch(troops: counts.filter { $0.value > 0 }, tier: tier, node: node,
                                           primaryCommanderId: primaryId, secondaryCommanderId: secondaryId)
                    SoundManager.shared.play(.march)
                    Haptics.heavy()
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
    /// Kingdom slice 4: report → map. Nil where no map is behind
    /// the sheet; the button simply doesn't render.
    var onShowNode: ((String) -> Void)? = nil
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
                                Text(lootLine(loot))
                                    .font(.caption).foregroundColor(theme.success)
                            }
                        }
                        if let losses = r.attackerLosses, !losses.isEmpty {
                            Text("Lost: " + losses.filter { $0.value > 0 }.map { "\($0.value)× \($0.key)" }.joined(separator: ", "))
                                .font(.caption).foregroundColor(theme.danger)
                        }
                        if let nodeId = r.nodeId, let onShowNode {
                            Button(action: { onShowNode(nodeId) }) {
                                Label("Show \(r.nodeName ?? "on map") on map",
                                      systemImage: "mappin.and.ellipse")
                                    .font(.caption).bold().foregroundColor(theme.gold)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("report-show-node-\(r.id)")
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

import SwiftUI

// MARK: - World map (tilted 2.5D camera)
//
// The city district sits inside a scrollable, zoomable world — wilds
// beyond it (resource nodes, frost dens, marches), alliance territory,
// Frostfront, Thaw War. The camera is pulled back and ANGLED: a slight
// isometric/tilted view, NOT top-down flat. Ground is drawn on a tilted
// plane (WorldMapGeometry.project); buildings, trees, troops and labels
// stand upright on it, with shadows and ground contact.
//
// Three connected camera scales share this one canvas:
//   1 close city view (City tab, default ~1.5 — the middle ground
//     between close and regional), 2 district/regional view,
//   3 world/alliance view (World Map tab, fit-to-screen).
//
// Built to TAKE the World Pack art (CHATGPT-WORLD-PACK-2026-12-09):
// terrain tiles, trees, props and water are drawn from the theme's
// art names (emberfall.json art.terrain / art.trees / art.props /
// art.water) at the asset sizes, with the placeholder geometry as
// the fallback when an image is missing — a missing asset never
// blanks the map. Batch 1 buildings wire in as the stage-1 sprites
// (MAP-SPEC 2026-12-09, Henry-approved) via theme.buildingSprite.
//
// World Pack drop-in contract (points; assets are 512/384/256px):
//   terrain tile 512px -> 128pt square    (WorldArt.tile)
//   tree 384px         -> 96pt square     (WorldArt.tree)
//   prop 256px         -> 64pt square     (WorldArt.prop)
//   brazier 384px      -> 96pt square
//   fence 512x256px    -> 128x64pt
//   water 512px        -> 128pt square
enum WorldArt {
    static let tile: CGFloat = 128
    static let tree: CGFloat = 96
    static let prop: CGFloat = 64
    static let brazier: CGFloat = 96
    static let fenceWidth: CGFloat = 128
    static let fenceHeight: CGFloat = 64
}

/// An image from the theme, or the placeholder geometry when the
/// asset is missing (same fallback pattern as themedImage in
/// UIHelpers — never blank, never a crash).
func worldImage<F: View>(_ assetName: String?, fallback: F, width: CGFloat, height: CGFloat) -> some View {
    Group {
        if let name = assetName, UIImage(named: name) != nil {
            Image(name).resizable().scaledToFit()
        } else {
            fallback
        }
    }
    .frame(width: width, height: height)
}

/// A pending City-tab action, set by the World Map tab's bottom bar
/// and consumed once by CityView (MAP-SPEC §5: the world map and the
/// kingdom are two views of one game — the bar works on both).
enum CityAction: Equatable {
    case none, train, research, build
}

/// The bottom action bar (design review): Build, Army, Research,
/// Alliance, World — the same bar on the City tab and the World Map
/// tab, so the player never hunts for the action. Build reads "Done"
/// while build mode is on.
struct BottomActionBar: View {
    var buildMode: Bool = false
    var onBuild: () -> Void = {}
    var onArmy: () -> Void = {}
    var onResearch: () -> Void = {}
    var onAlliance: () -> Void = {}
    var onWorld: () -> Void = {}

    var body: some View {
        let theme = ThemePack.active
        HStack(spacing: 8) {
            barButton(theme, icon: "hammer.fill", label: buildMode ? "Done" : "Build",
                      id: "city-bar-build", action: onBuild)
            barButton(theme, icon: "shield.fill", label: "Army",
                      id: "city-bar-army", accessibilityLabel: "Train", action: onArmy)
            barButton(theme, icon: "book.fill", label: "Research",
                      id: "city-bar-research", action: onResearch)
            barButton(theme, icon: "person.3.fill", label: "Alliance",
                      id: "city-bar-alliance", action: onAlliance)
            barButton(theme, icon: "map.fill", label: "World",
                      id: "city-bar-world", action: onWorld)
        }
        .padding(6)
        .background(theme.surface.opacity(0.94))
        .cornerRadius(14)
    }

    private func barButton(_ theme: ThemePack, icon: String, label: String, id: String,
                           accessibilityLabel: String? = nil,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: icon).font(.title3).foregroundColor(theme.primary)
                Text(label).font(.caption2).bold().foregroundColor(theme.text)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
        }
        .accessibilityIdentifier(id)
        // The GameFlow journey (separate lane) taps a "Train" button;
        // the bar's visible label stays "Army" per the MAP-SPEC — the
        // accessibility label keeps that journey working. 0a7520d broke
        // it by removing the old "Train" button (CI run 48290609287:
        // GameFlow line 20).
        .accessibilityLabel(accessibilityLabel ?? label)
    }
}

/// Fixed world geometry (points). The mock is 1920x1080 landscape;
/// the map keeps that frame so the mock and the running screen agree.
/// The camera tilt is a projection, not a view transform, so hit
/// testing, scrolling and the depth sort all see the same coordinates
/// the eye does.
enum WorldMapGeometry {
    static let width: CGFloat = 1920
    static let height: CGFloat = 1080
    /// Ground-plane tilt: 1.0 is top-down flat, 0 is edge-on. 0.62 is
    /// the slight three-quarter angle the design review calls for.
    static let tilt: CGFloat = 0.62
    /// Vertical margin so tall buildings at the top of the world
    /// don't clip the canvas edge.
    static let horizon: CGFloat = 120

    /// Project a world point onto the tilted screen plane.
    static func project(_ p: CGPoint) -> CGPoint {
        CGPoint(x: p.x, y: p.y * tilt + horizon)
    }

    /// Projected height of the world frame (the canvas frame height).
    static var projectedHeight: CGFloat { height * tilt + horizon + 40 }

    /// 0 Capital district — the city grid, one district of the map.
    static let capital = CGRect(x: 120, y: 340, width: 640, height: 480)
    /// 2 Frost dens — the PvE march targets (live nodes from the sim).
    static let frostDens = CGRect(x: 880, y: 100, width: 560, height: 420)
    /// 3 Alliance territory — locked until Alliance (Package B).
    static let alliance = CGRect(x: 880, y: 600, width: 560, height: 400)
    /// 4 Frostfront expedition — locked until the near wilds are cleared.
    static let frostfront = CGRect(x: 1500, y: 100, width: 360, height: 420)
    /// 5 Thaw War / KvK — endgame, locked.
    static let thawWar = CGRect(x: 1500, y: 600, width: 360, height: 400)
    /// The river runs along the bottom edge of the world.
    static let riverBand = CGRect(x: 0, y: 1020, width: 1920, height: 60)
    /// Capital east gate — where marches and the patrol leave the city.
    static var capitalGate: CGPoint { CGPoint(x: capital.maxX, y: capital.midY) }

    /// The district is an 8x8 grid of plots (the build grid shows
    /// these borders, and only in build/move mode). Buildings sit in
    /// their slot's cell; the Citadel's footprint spans two cells.
    static let cellWidth: CGFloat = 80   // capital.width / 8
    static let cellHeight: CGFloat = 60  // capital.height / 8

    /// Center of a plot cell, in world coordinates.
    static func cellCenter(slot: Int) -> CGPoint {
        CGPoint(x: capital.minX + CGFloat(slot % 8) * cellWidth + cellWidth / 2,
                y: capital.minY + CGFloat(slot / 8) * cellHeight + cellHeight / 2)
    }

    /// Where a building stands: the bottom-center of its cell, so the
    /// block rises out of its plot with ground contact.
    static func cellGround(slot: Int) -> CGPoint {
        let c = cellCenter(slot: slot)
        return CGPoint(x: c.x, y: c.y + 14)
    }

    /// Display size of a building block: the Citadel is multi-tile,
    /// and every building grows a little with each level — upgrades
    /// are visible, not just a number (MAP-SPEC §3). The sprite is
    /// drawn at this size, its bottom at the ground point.
    static func displaySize(type: BuildingKey, level: Int) -> CGFloat {
        let base: CGFloat = type == .citadel ? 130 : 76
        return base * (1 + 0.05 * CGFloat(max(0, level - 1)))
    }
}

/// The world map canvas: terrain, regions, city district, nodes,
/// roads, scatter and the animated life layer. Rendered at world
/// size on the tilted plane; the parent (CityView / MapView) scales
/// it for the camera.
struct WorldMapCanvas: View {
    @EnvironmentObject var game: GameState
    @Binding var selectedNode: NodeView?
    /// Tap the district to open the City tab (World Map tab only).
    var onOpenCity: () -> Void = {}
    /// Tap a building to select it — contextual info, only after
    /// selection (City tab only). When nil the district is one button.
    var onSelectBuilding: ((BuildingView) -> Void)? = nil
    /// Tap a plot in build mode (City tab only).
    var onSelectSlot: ((Int) -> Void)? = nil
    /// Camera scale, for level of detail (fine detail hides zoomed out).
    var zoomScale: CGFloat = 1
    /// Build mode: the plot grid shows, and only then.
    var buildMode: Bool = false

    /// Fine detail (pebbles, grass tufts) only reads up close.
    private var showDetail: Bool { zoomScale >= 0.45 }

    /// Buildings in the district, from the live snapshot (8 in the
    /// acceptance realm). Falls back to the 8 types at Lv 1 so the map
    /// still draws before a snapshot exists.
    private var districtBuildings: [BuildingView] {
        if let snap = game.snapshot, !snap.buildings.isEmpty { return snap.buildings }
        return BuildingKey.allCases.filter { $0 != .watchtower }.enumerated().map { i, key in
            BuildingView(id: "fallback-\(key.rawValue)", type: key, level: 1,
                         slot: key == .citadel ? 27 : i, state: "active", endsAt: nil)
        }
    }

    /// Where a frost-den node (grid x/y) sits inside the dens region.
    /// Offline the wilds are 24x24; online the fetched bbox is 64x64.
    func densPoint(gridX: Int, gridY: Int) -> CGPoint {
        let grid = game.mode == .offline ? 24 : 64
        let ox = game.mode == .offline ? 0 : game.mapOriginX
        let oy = game.mode == .offline ? 0 : game.mapOriginY
        let nx = CGFloat(gridX - ox) / CGFloat(max(1, grid - 1))
        let ny = CGFloat(gridY - oy) / CGFloat(max(1, grid - 1))
        let r = WorldMapGeometry.frostDens
        return CGPoint(x: r.minX + 44 + nx * (r.width - 88),
                       y: r.minY + 64 + ny * (r.height - 128))
    }

    private var undefeatedNodes: [NodeView] { game.nodes.filter { !$0.defeated } }

    /// Ground points (projected) for the life layer, keyed by building.
    private func groundPoint(for type: BuildingKey) -> CGPoint? {
        guard let b = districtBuildings.first(where: { $0.type == type }) else { return nil }
        return WorldMapGeometry.project(WorldMapGeometry.cellGround(slot: b.slot))
    }

    private var constructionPoint: CGPoint? {
        guard let b = districtBuildings.first(where: { $0.state == "building" }) else { return nil }
        return WorldMapGeometry.project(WorldMapGeometry.cellGround(slot: b.slot))
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            terrainLayer
            waterLayer
            roadLayer
            scatterLayer
            regionLabelsLayer
            resourceNodesLayer
            districtLayer
            brazierProp
            densNodesLayer
            // Animated life sits above the static world and never eats
            // taps: smoke, flags, windmill, saw blade, brazier flame,
            // dust, workers, patrols, marching dots, drifting clouds,
            // river shimmer and pond glint.
            // A static frame proves nothing — this layer is what moves.
            TimelineView(.animation(minimumInterval: 1 / 30)) { timeline in
                WorldMapLife(t: timeline.date.timeIntervalSinceReferenceDate,
                             chimneys: chimneyPoints, windmill: windmillPoint,
                             flags: flagPoints, brazier: brazierPoint,
                             dust: constructionPoint, scaffold: constructionPoint,
                             farm: groundPoint(for: .farm), lumber: groundPoint(for: .lumber),
                             quarry: groundPoint(for: .quarry), goldmint: groundPoint(for: .goldmint),
                             barracks: groundPoint(for: .barracks), academy: groundPoint(for: .academy),
                             citadel: groundPoint(for: .citadel),
                             patrolRoad: patrolRoad, fencePatrol: fencePatrol,
                             marches: marchDots,
                             river: riverBand, pond: pondPoint)
            }
            .allowsHitTesting(false)
            dayTint
            anchorViews
        }
        .frame(width: WorldMapGeometry.width, height: WorldMapGeometry.projectedHeight)
        .background(Color(hex: "E2EDF4"))
    }

    // MARK: - Anchors for the camera (ScrollViewReader targets)

    private var anchorViews: some View {
        ZStack(alignment: .topLeading) {
            Color.clear.frame(width: 1, height: 1).id("world-origin")
                .offset(x: 0, y: 0)
            Color.clear.frame(width: 1, height: 1).id("region-capital")
                .offset(x: WorldMapGeometry.project(CGPoint(x: WorldMapGeometry.capital.midX,
                                                            y: WorldMapGeometry.capital.midY)).x,
                        y: WorldMapGeometry.project(CGPoint(x: WorldMapGeometry.capital.midX,
                                                            y: WorldMapGeometry.capital.midY)).y)
            Color.clear.frame(width: 1, height: 1).id("region-dens")
                .offset(x: WorldMapGeometry.project(CGPoint(x: WorldMapGeometry.frostDens.midX,
                                                            y: WorldMapGeometry.frostDens.midY)).x,
                        y: WorldMapGeometry.project(CGPoint(x: WorldMapGeometry.frostDens.midX,
                                                            y: WorldMapGeometry.frostDens.midY)).y)
            Color.clear.frame(width: 1, height: 1).id("region-alliance")
                .offset(x: WorldMapGeometry.project(CGPoint(x: WorldMapGeometry.alliance.midX,
                                                            y: WorldMapGeometry.alliance.midY)).x,
                        y: WorldMapGeometry.project(CGPoint(x: WorldMapGeometry.alliance.midX,
                                                            y: WorldMapGeometry.alliance.midY)).y)
        }
        .frame(width: WorldMapGeometry.width, height: WorldMapGeometry.projectedHeight)
    }

    // MARK: - Day tint (subtle seasonal/day-night warmth)

    private var dayTint: some View {
        let hour = Calendar.current.component(.hour, from: Date())
        let dusk = hour >= 17 || hour < 7
        return Color(hex: "E9AD51").opacity(dusk ? 0.10 : 0.04)
            .frame(width: WorldMapGeometry.width, height: WorldMapGeometry.projectedHeight)
            .allowsHitTesting(false)
    }

    // MARK: - Terrain (placeholder tiles at the World Pack sizes)
    //
    // Warm terrain, not black dirt: grassland + farmland in the city
    // (Ember palette #65754C / #70442E), frost snow/ice in the wilds
    // (Frost palette #E2EDF4 / #A4C6D6). The dark grid is gone.

    private var terrainLayer: some View {
        let theme = ThemePack.active
        return ZStack(alignment: .topLeading) {
            // Wilds snow under everything (terrain-wilds-snow.png).
            terrainTiles(in: CGRect(x: 0, y: 0, width: WorldMapGeometry.width, height: WorldMapGeometry.height),
                         image: theme.terrain("wildsSnow"),
                         colors: [Color(hex: "E2EDF4"), Color(hex: "D8E5F0")])
            // City ground: warm grassland (terrain-city-ground.png +
            // variant, alternating so the grid does not look stamped).
            terrainTiles(in: WorldMapGeometry.capital,
                         image: theme.terrain("city"), altImage: theme.terrain("cityAlt"),
                         colors: [Color(hex: "65754C"), Color(hex: "5E6E46")])
            // Dirt patches in the district (terrain-city-ground-variant).
            terrainTiles(in: CGRect(x: WorldMapGeometry.capital.minX + 80,
                                    y: WorldMapGeometry.capital.minY + 240,
                                    width: 480, height: 180),
                         image: theme.terrain("cityAlt"),
                         colors: [Color(hex: "70442E"), Color(hex: "7A4E33")])
            // Ice in the Frostfront (terrain-wilds-ice.png).
            terrainTiles(in: WorldMapGeometry.frostfront,
                         image: theme.terrain("wildsIce"),
                         colors: [Color(hex: "A4C6D6"), Color(hex: "9ABED2")])
            // Grassland in the alliance territory (city ground + variant).
            terrainTiles(in: WorldMapGeometry.alliance,
                         image: theme.terrain("city"), altImage: theme.terrain("cityAlt"),
                         colors: [Color(hex: "5E6E46"), Color(hex: "65754C")])
            // Plaza stone around the Citadel (terrain-plaza-stone.png).
            plazaStone
            // Farm crops: growing rows south of the Farm's plot.
            cropRows
        }
    }

    /// Plaza stone around the Citadel's cell: a 2x2 run of plaza tiles
    /// centred on the Citadel.
    private var plazaStone: some View {
        let c = WorldMapGeometry.cellCenter(slot: 27)
        return terrainTiles(in: CGRect(x: c.x - WorldArt.tile, y: c.y - WorldArt.tile,
                                       width: WorldArt.tile * 2, height: WorldArt.tile * 2),
                            image: ThemePack.active.terrain("plaza"),
                            colors: [Color(hex: "30231D"), Color(hex: "2A2018")])
    }

    /// Crop rows: alternating green/gold strips, the farm's fields.
    private var cropRows: some View {
        guard let farm = districtBuildings.first(where: { $0.type == .farm }) else { return AnyView(EmptyView()) }
        let g = WorldMapGeometry.cellGround(slot: farm.slot)
        return AnyView(ZStack(alignment: .topLeading) {
            ForEach(0..<4, id: \.self) { r in
                RoundedRectangle(cornerRadius: 4)
                    .fill(r % 2 == 0 ? Color(hex: "7A9159") : Color(hex: "E9AD51").opacity(0.8))
                    .frame(width: 200, height: 10)
                    .offset(x: WorldMapGeometry.project(CGPoint(x: g.x - 100, y: g.y + 46 + CGFloat(r) * 16)).x,
                            y: WorldMapGeometry.project(CGPoint(x: g.x - 100, y: g.y + 46 + CGFloat(r) * 16)).y)
            }
        })
    }

    /// A grid of terrain tiles at WorldArt.tile size, squashed by the
    /// camera tilt. The real 512px tiles drop into these frames; when
    /// the theme has no image for the key, the warm colour + pebbles
    /// fallback draws instead so the ground never blanks. The tile's
    /// own art carries the texture — the diamond pattern inside is
    /// squashed by the tilt exactly like the placeholder was, and the
    /// opposite edges match (pixel check, Dec 9), so the grid tiles
    /// seamlessly. The in-engine screenshot is the proof.
    private func terrainTiles(in rect: CGRect, image: String? = nil, altImage: String? = nil,
                              colors: [Color]) -> some View {
        let cols = Int(ceil(rect.width / WorldArt.tile))
        let rows = Int(ceil(rect.height / WorldArt.tile))
        let tileH = WorldArt.tile * WorldMapGeometry.tilt
        let hasImage = image.map { UIImage(named: $0) != nil } ?? false
        return ZStack(alignment: .topLeading) {
            ForEach(0..<rows, id: \.self) { r in
                ForEach(0..<cols, id: \.self) { c in
                    let origin = WorldMapGeometry.project(CGPoint(
                        x: rect.minX + CGFloat(c) * WorldArt.tile,
                        y: rect.minY + CGFloat(r) * WorldArt.tile))
                    if hasImage {
                        let name = ((r + c) % 2 == 0 ? image : (altImage ?? image)) ?? ""
                        Image(name).resizable()
                            .frame(width: WorldArt.tile, height: tileH)
                            .offset(x: origin.x, y: origin.y)
                    } else {
                        Rectangle()
                            .fill(colors[(r + c) % colors.count])
                            .frame(width: WorldArt.tile, height: tileH)
                            .offset(x: origin.x, y: origin.y)
                        // Two pebbles per tile, hashed positions (up close only).
                        if showDetail {
                            ForEach(0..<2, id: \.self) { k in
                                let p = scatterHash(r * 31 + c * 7 + k * 13, in: CGRect(
                                    x: rect.minX + CGFloat(c) * WorldArt.tile,
                                    y: rect.minY + CGFloat(r) * WorldArt.tile,
                                    width: WorldArt.tile, height: WorldArt.tile))
                                let pp = WorldMapGeometry.project(p)
                                Circle()
                                    .fill(Color.white.opacity(0.05))
                                    .frame(width: 7, height: 7)
                                    .offset(x: pp.x, y: pp.y)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Water

    private var waterLayer: some View {
        let theme = ThemePack.active
        return ZStack(alignment: .topLeading) {
            // River along the bottom edge (water-river.png): the tile
            // is a vertical strip, rotated 90° so the water runs along
            // the band. A second, unrotated run forms the river on the
            // east edge. Falls back to the solid band if the art is out.
            if let river = theme.worldWater("river"), UIImage(named: river) != nil {
                riverTiles(river)
                riverEast(river)
            } else {
                riverPath.fill(Color(hex: "587A98"))
            }
            // Frozen pond in the Frostfront (water-frozen-pond.png):
            // the PNG is a diamond with transparent corners, so it
            // composites straight onto the ice — no ellipse needed.
            let pond = WorldMapGeometry.project(CGPoint(x: WorldMapGeometry.frostfront.midX,
                                                        y: WorldMapGeometry.frostfront.midY + 60))
            if let pondName = theme.worldWater("pond"), UIImage(named: pondName) != nil {
                Image(pondName).resizable()
                    .frame(width: 200, height: 68)
                    .offset(x: pond.x - 100, y: pond.y - 34)
            } else {
                Ellipse()
                    .fill(Color(hex: "A4C6D6"))
                    .frame(width: 200, height: 68)
                    .offset(x: pond.x - 100, y: pond.y - 34)
                    .overlay(
                        Ellipse().stroke(Color.white.opacity(0.7), lineWidth: 3)
                            .frame(width: 200, height: 68)
                            .offset(x: pond.x - 100, y: pond.y - 34)
                    )
                // Pond cracks.
                Path { p in
                    let a = WorldMapGeometry.project(CGPoint(x: WorldMapGeometry.frostfront.midX - 60,
                                                             y: WorldMapGeometry.frostfront.midY + 100))
                    let b = WorldMapGeometry.project(CGPoint(x: WorldMapGeometry.frostfront.midX + 10,
                                                             y: WorldMapGeometry.frostfront.midY + 120))
                    let c = WorldMapGeometry.project(CGPoint(x: WorldMapGeometry.frostfront.midX + 70,
                                                             y: WorldMapGeometry.frostfront.midY + 105))
                    p.move(to: a); p.addLine(to: b); p.addLine(to: c)
                }
                .stroke(Color(hex: "587A98"), lineWidth: 2)
            }
        }
    }

    /// The bottom river band: four rotated river tiles side by side.
    /// The tile is a vertical strip (water top-to-bottom, transparent
    /// sides); rotated 90° the water runs left-to-right and the
    /// transparent sides become the soft banks. The band is 60 world
    /// points tall, so the squashed tile is 60 * tilt tall on the
    /// tilted plane. The seam between tiles is the tile's original
    /// top/bottom edge — the screenshot is the check for it.
    private func riverTiles(_ name: String) -> some View {
        let y = WorldMapGeometry.project(CGPoint(x: 0, y: 1020)).y
        let h = 60.0 * WorldMapGeometry.tilt
        return ZStack(alignment: .topLeading) {
            ForEach(0..<4, id: \.self) { i in
                Image(name).resizable()
                    .frame(width: 512, height: 512)
                    .rotationEffect(.degrees(90))
                    .scaleEffect(x: 1, y: h / 512.0)
                    .frame(width: 512, height: h)
                    .offset(x: CGFloat(i) * 512, y: y)
            }
        }
    }

    /// The river on the east edge, unrotated as the tile intends:
    /// two 512-tall tiles stacked down the world's y axis, each
    /// squashed by the tilt so they tile on the ground plane.
    private func riverEast(_ name: String) -> some View {
        let h = 512.0 * WorldMapGeometry.tilt
        return ZStack(alignment: .topLeading) {
            ForEach(0..<2, id: \.self) { i in
                Image(name).resizable()
                    .frame(width: 60, height: h)
                    .offset(x: WorldMapGeometry.width - 60,
                            y: WorldMapGeometry.project(CGPoint(x: 0, y: CGFloat(i) * 512)).y)
            }
        }
    }

    private var riverPath: Path {
        var p = Path()
        let top: (CGFloat) -> CGPoint = { x in
            WorldMapGeometry.project(CGPoint(x: x, y: 1040 + 10 * sin(x / 240)))
        }
        p.move(to: top(0))
        p.addLine(to: top(1920))
        p.addLine(to: CGPoint(x: 1920, y: WorldMapGeometry.projectedHeight))
        p.addLine(to: CGPoint(x: 0, y: WorldMapGeometry.projectedHeight))
        p.closeSubpath()
        return p
    }

    // MARK: - Roads (terrain-road-dirt.png strips)
    //
    // Roads are L-shaped (horizontal + vertical legs) so the square
    // dirt tiles lay flat along them: a dirt bed stroke under, road
    // tiles on top every 64 world points. The tiles tile along both
    // axes (opposite edges match on disk); the screenshot is the
    // visual check for the 3.9 left-right edge variation.

    private var roadLayer: some View {
        let theme = ThemePack.active
        return ZStack(alignment: .topLeading) {
            ForEach(Array(roadPolylines.enumerated()), id: \.offset) { _, line in
                roadPath(line, width: 26, color: Color(hex: "70442E"))
                if let road = theme.terrain("road"), UIImage(named: road) != nil {
                    roadTiles(along: line, image: road)
                }
            }
        }
    }

    private var roadPolylines: [[CGPoint]] {
        [
            // Capital east gate -> Frost dens (L-shaped: east, then north).
            [WorldMapGeometry.capitalGate, CGPoint(x: 880, y: 580),
             CGPoint(x: 880, y: 310), CGPoint(x: 1160, y: 310)],
            // Capital south gate -> Alliance territory (south, then east).
            [CGPoint(x: WorldMapGeometry.capital.midX, y: WorldMapGeometry.capital.maxY),
             CGPoint(x: 440, y: 900), CGPoint(x: 1160, y: 900),
             CGPoint(x: 1160, y: 800)],
            // Frost dens -> Frostfront.
            [CGPoint(x: WorldMapGeometry.frostDens.maxX, y: WorldMapGeometry.frostDens.midY),
             CGPoint(x: WorldMapGeometry.frostfront.midX, y: WorldMapGeometry.frostfront.midY)],
            // Alliance territory -> Thaw War.
            [CGPoint(x: WorldMapGeometry.alliance.maxX, y: 800),
             CGPoint(x: WorldMapGeometry.thawWar.midX, y: 800)],
        ]
    }

    /// Road tiles along a polyline, one 64pt tile per 64 world points,
    /// centred on the path and squashed by the tilt like the terrain.
    private func roadTiles(along points: [CGPoint], image: String) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(roadTilePoints(along: points).enumerated()), id: \.offset) { _, p in
                let pp = WorldMapGeometry.project(p)
                Image(image).resizable()
                    .frame(width: 64, height: 64 * WorldMapGeometry.tilt)
                    .offset(x: pp.x - 32, y: pp.y - 32 * WorldMapGeometry.tilt)
            }
        }
    }

    /// Centres for the road tiles: walk each leg in 64pt steps.
    private func roadTilePoints(along points: [CGPoint]) -> [CGPoint] {
        var out: [CGPoint] = []
        for i in 0..<(points.count - 1) {
            let a = points[i], b = points[i + 1]
            let len = hypot(b.x - a.x, b.y - a.y)
            var d: CGFloat = 0
            while d < len {
                let f = len > 0 ? d / len : 0
                out.append(CGPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f))
                d += 64
            }
        }
        return out
    }

    private func roadPath(_ points: [CGPoint], width: CGFloat, color: Color, dashed: Bool = false) -> some View {
        Path { p in
            guard let first = points.first else { return }
            p.move(to: WorldMapGeometry.project(first))
            for pt in points.dropFirst() { p.addLine(to: WorldMapGeometry.project(pt)) }
        }
        .stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round,
                                          dash: dashed ? [10, 8] : []))
    }

    // MARK: - Scatter (trees / props at World Pack sizes)

    /// Deterministic scatter point: same index always lands in the
    /// same place, so the world does not reshuffle on every render.
    private func scatterHash(_ i: Int, in rect: CGRect) -> CGPoint {
        var h = UInt64(i &* 2654435761) ^ 0x9E3779B97F4A7C15
        h ^= h >> 29; h &*= 0xBF58476D1CE4E5B9; h ^= h >> 32
        let fx = CGFloat(h % 1000) / 1000
        let fy = CGFloat((h >> 10) % 1000) / 1000
        return CGPoint(x: rect.minX + fx * rect.width, y: rect.minY + fy * rect.height)
    }

    private var scatterLayer: some View {
        ZStack(alignment: .topLeading) {
            // Frost pines + snow rocks along the dens border (kept out
            // of the middle so they never cover a march node).
            scatterRing(in: WorldMapGeometry.frostDens, count: 12, kinds: [.pine, .snowRock])
            // Frostfront: pines and snow rocks everywhere.
            scatterFull(in: WorldMapGeometry.frostfront, count: 10, kinds: [.pine, .snowRock])
            // Alliance territory: ember oaks, blossom, fences, bushes.
            scatterFull(in: WorldMapGeometry.alliance, count: 10, kinds: [.oak, .blossom, .bush, .fence])
            // Thaw War: burnt trees and basalt rock.
            scatterFull(in: WorldMapGeometry.thawWar, count: 10, kinds: [.burnt, .basalt])
            // Wilds band between districts: mixed.
            scatterFull(in: CGRect(x: 780, y: 540, width: 80, height: 420), count: 6, kinds: [.pine, .bush, .grass])
            scatterFull(in: CGRect(x: 60, y: 60, width: 700, height: 220), count: 8, kinds: [.pine, .oak, .bush])
        }
    }

    private enum ScatterKind { case pine, oak, burnt, blossom, basalt, snowRock, bush, grass, fence }

    /// Props only in the border band of the rect (middle stays clear
    /// for tappable content).
    private func scatterRing(in rect: CGRect, count: Int, kinds: [ScatterKind]) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(0..<count, id: \.self) { i in
                let p = scatterHash(i * 17 + 3, in: rect)
                // Keep the middle clear: push border-band points outward.
                let cx = rect.midX, cy = rect.midY
                let dx = (p.x - cx) / max(1, rect.width / 2), dy = (p.y - cy) / max(1, rect.height / 2)
                let m = max(abs(dx), abs(dy))
                let q: CGPoint = m > 0.55 ? p : CGPoint(
                    x: cx + dx * rect.width * 0.48, y: cy + dy * rect.height * 0.48)
                scatterProp(kinds[i % kinds.count], at: q)
            }
        }
    }

    private func scatterFull(in rect: CGRect, count: Int, kinds: [ScatterKind]) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(0..<count, id: \.self) { i in
                scatterProp(kinds[i % kinds.count], at: scatterHash(i * 29 + 11, in: rect))
            }
        }
    }

    @ViewBuilder
    private func scatterProp(_ kind: ScatterKind, at point: CGPoint) -> some View {
        let p = WorldMapGeometry.project(point)
        let theme = ThemePack.active
        switch kind {
        case .pine:
            worldImage(theme.worldTree("pine"), fallback: PineProp(size: WorldArt.tree),
                       width: WorldArt.tree, height: WorldArt.tree)
                .offset(x: p.x - WorldArt.tree / 2, y: p.y - WorldArt.tree)
        case .oak:
            worldImage(theme.worldTree("oak"), fallback: OakProp(size: WorldArt.tree),
                       width: WorldArt.tree, height: WorldArt.tree)
                .offset(x: p.x - WorldArt.tree / 2, y: p.y - WorldArt.tree)
        case .burnt:
            worldImage(theme.worldTree("burnt"), fallback: BurntProp(size: WorldArt.tree),
                       width: WorldArt.tree, height: WorldArt.tree)
                .offset(x: p.x - WorldArt.tree / 2, y: p.y - WorldArt.tree)
        case .blossom:
            worldImage(theme.worldTree("blossom"), fallback: BlossomProp(size: WorldArt.tree),
                       width: WorldArt.tree, height: WorldArt.tree)
                .offset(x: p.x - WorldArt.tree / 2, y: p.y - WorldArt.tree)
        case .basalt:
            worldImage(theme.worldProp("basalt"), fallback: BasaltProp(size: WorldArt.prop),
                       width: WorldArt.prop, height: WorldArt.prop)
                .offset(x: p.x - WorldArt.prop / 2, y: p.y - WorldArt.prop)
        case .snowRock:
            worldImage(theme.worldProp("snowRock"), fallback: SnowRockProp(size: WorldArt.prop),
                       width: WorldArt.prop, height: WorldArt.prop)
                .offset(x: p.x - WorldArt.prop / 2, y: p.y - WorldArt.prop)
        case .bush:
            worldImage(theme.worldProp("bush"), fallback: BushProp(size: WorldArt.prop),
                       width: WorldArt.prop, height: WorldArt.prop)
                .offset(x: p.x - WorldArt.prop / 2, y: p.y - WorldArt.prop)
        case .grass:
            if showDetail {
                worldImage(theme.worldProp("grass"), fallback: GrassProp(size: WorldArt.prop),
                           width: WorldArt.prop, height: WorldArt.prop)
                    .offset(x: p.x - WorldArt.prop / 2, y: p.y - WorldArt.prop)
            }
        case .fence:
            worldImage(theme.worldProp("fence"), fallback: FenceProp(),
                       width: WorldArt.fenceWidth, height: WorldArt.fenceHeight)
                .offset(x: p.x - WorldArt.fenceWidth / 2, y: p.y - WorldArt.fenceHeight)
        }
    }

    // MARK: - Region labels + locks

    private var regionLabelsLayer: some View {
        ZStack(alignment: .topLeading) {
            regionLabel(for: .frostDens, at: WorldMapGeometry.frostDens,
                        subtitle: "\(undefeatedNodes.count) dens • tap one to march")
            lockedRegion(for: .alliance, in: WorldMapGeometry.alliance)
            lockedRegion(for: .frostfront, in: WorldMapGeometry.frostfront)
            lockedRegion(for: .thawWar, in: WorldMapGeometry.thawWar)
        }
    }

    private func regionLabel(for stage: WorldMapExpansion.Stage, at rect: CGRect, subtitle: String) -> some View {
        let p = WorldMapGeometry.project(CGPoint(x: rect.minX + 14, y: rect.minY + 10))
        return VStack(alignment: .leading, spacing: 2) {
            Text(stage.title).font(.headline).bold().foregroundColor(.white)
                .shadow(color: .black.opacity(0.6), radius: 2)
            Text(subtitle).font(.caption).foregroundColor(.white.opacity(0.85))
                .shadow(color: .black.opacity(0.6), radius: 2)
        }
        .offset(x: p.x, y: p.y)
        .accessibilityIdentifier("worldmap-region-\(stage.rawValue)")
    }

    /// A locked region: greyed out, lock icon, requirement — never a
    /// dead button, just the expansion order stated on the map.
    private func lockedRegion(for stage: WorldMapExpansion.Stage, in rect: CGRect) -> some View {
        let top = WorldMapGeometry.project(CGPoint(x: rect.minX, y: rect.minY))
        let h = rect.height * WorldMapGeometry.tilt
        return ZStack {
            RoundedRectangle(cornerRadius: 16)
                .fill(Color.black.opacity(0.45))
                .frame(width: rect.width, height: h)
            VStack(spacing: 6) {
                Image(systemName: "lock.fill").font(.title2).foregroundColor(.white.opacity(0.9))
                Text(stage.title).font(.headline).bold().foregroundColor(.white)
                Text(stage.requirement).font(.caption).foregroundColor(.white.opacity(0.85))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12)
            }
            .frame(width: rect.width, height: h)
        }
        .offset(x: top.x, y: top.y)
        .accessibilityIdentifier("worldmap-region-\(stage.rawValue)")
    }

    // MARK: - Near-wilds resource nodes (markers, not buttons)

    private var resourceNodesLayer: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(resourceNodes.enumerated()), id: \.offset) { _, node in
                let p = WorldMapGeometry.project(node.point)
                VStack(spacing: 2) {
                    ZStack {
                        Circle().fill(node.color).frame(width: 52, height: 52)
                            .overlay(Circle().stroke(Color(hex: "2E1B0E"), lineWidth: 3))
                        Image(systemName: node.icon).font(.title3).foregroundColor(.white)
                    }
                    Text(node.name).font(.caption2).bold().foregroundColor(.white)
                        .shadow(color: .black.opacity(0.7), radius: 2)
                }
                .offset(x: p.x - 26, y: p.y - 52)
            }
        }
    }

    private var resourceNodes: [(name: String, icon: String, color: Color, point: CGPoint)] {
        [
            ("Lumber Camp", "tree.fill", Color(hex: "7A5A2E"), CGPoint(x: 64, y: 260)),
            ("Lumber Camp", "tree.fill", Color(hex: "7A5A2E"), CGPoint(x: 64, y: 640)),
            ("Quarry", "mountain.2.fill", Color(hex: "6B7280"), CGPoint(x: 64, y: 920)),
            ("Farmstead", "leaf.fill", Color(hex: "4ADE80"), CGPoint(x: 816, y: 170)),
            ("Gold Vein", "dollarsign.circle.fill", Color(hex: "FBBF24"), CGPoint(x: 816, y: 560)),
            ("Quarry", "mountain.2.fill", Color(hex: "6B7280"), CGPoint(x: 816, y: 780)),
            ("Farmstead", "leaf.fill", Color(hex: "4ADE80"), CGPoint(x: 816, y: 960)),
            ("Gold Vein", "dollarsign.circle.fill", Color(hex: "FBBF24"), CGPoint(x: 820, y: 60)),
        ]
    }

    // MARK: - Capital district

    /// The district is one button (open the City tab) on the World Map
    /// tab, and a set of selectable buildings on the City tab — where
    /// building info is contextual, only after selection.
    ///
    /// The district's tap target is a SMALL "Capital" marker at the
    /// district center — NOT the whole district. A button the size of
    /// the whole district (640x480) has its center off-screen whenever
    /// the camera is zoomed in, and XCTest taps the center, so the tap
    /// misses (CI runs 48302943892 + 48310048123: hit point y 455,
    /// off-screen, twice). A small central target scrolls fully into
    /// view, so its center is always tappable.
    private var districtLayer: some View {
        ZStack(alignment: .topLeading) {
            districtContent
            if onSelectBuilding == nil {
                Button(action: onOpenCity) {
                    Text("Capital")
                        .font(.caption).bold()
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Color.black.opacity(0.55))
                        .foregroundColor(.white)
                        .cornerRadius(8)
                }
                .buttonStyle(.plain)
                .frame(width: 160, height: 64)
                .contentShape(Rectangle())
                .accessibilityIdentifier("worldmap-city-district")
                .accessibilityLabel("Capital district — open your city")
                .position(x: WorldMapGeometry.project(CGPoint(x: WorldMapGeometry.capital.midX,
                                                              y: WorldMapGeometry.capital.midY)).x,
                          y: WorldMapGeometry.project(CGPoint(x: WorldMapGeometry.capital.midX,
                                                              y: WorldMapGeometry.capital.midY)).y)
            }
        }
    }

    private var districtContent: some View {
        ZStack(alignment: .topLeading) {
            districtBase
            districtObjectsLayer
            if buildMode { buildGridLayer }
        }
    }

    /// The Walls are the fence around the district edge (prop-fence.png).
    private var districtBase: some View {
        let r = WorldMapGeometry.capital
        return ZStack(alignment: .topLeading) {
            ForEach(0..<4, id: \.self) { i in
                scatterProp(.fence, at: CGPoint(x: r.minX + 40 + CGFloat(i) * (WorldArt.fenceWidth + 8),
                                                y: r.minY + 2))
            }
            ForEach(0..<4, id: \.self) { i in
                scatterProp(.fence, at: CGPoint(x: r.minX + 40 + CGFloat(i) * (WorldArt.fenceWidth + 8),
                                                y: r.maxY - 2))
            }
        }
    }

    /// Depth sorting: district objects (buildings + border props) draw
    /// in ascending ground-y order, so nearer objects overlap farther
    /// ones — the painter's algorithm for the tilted plane.
    private struct DistrictObject: Identifiable {
        let id: String
        let groundY: CGFloat
        let building: (view: BuildingView, ground: CGPoint, size: CGFloat)?
        let prop: (kind: ScatterKind, point: CGPoint)?
    }

    private var districtObjects: [DistrictObject] {
        var objs: [DistrictObject] = []
        for b in districtBuildings {
            let g = WorldMapGeometry.project(WorldMapGeometry.cellGround(slot: b.slot))
            let size = WorldMapGeometry.displaySize(type: b.type, level: b.level)
            objs.append(DistrictObject(id: "b-\(b.id)", groundY: g.y,
                                       building: (b, g, size), prop: nil))
        }
        let kinds: [ScatterKind] = [.oak, .blossom, .bush, .grass]
        for i in 0..<10 {
            let p = scatterHash(i * 17 + 3, in: WorldMapGeometry.capital)
            let cx = WorldMapGeometry.capital.midX, cy = WorldMapGeometry.capital.midY
            let dx = (p.x - cx) / max(1, WorldMapGeometry.capital.width / 2)
            let dy = (p.y - cy) / max(1, WorldMapGeometry.capital.height / 2)
            let m = max(abs(dx), abs(dy))
            let q: CGPoint = m > 0.55 ? p : CGPoint(
                x: cx + dx * WorldMapGeometry.capital.width * 0.48,
                y: cy + dy * WorldMapGeometry.capital.height * 0.48)
            let kind = kinds[i % kinds.count]
            if kind == .grass && !showDetail { continue }
            objs.append(DistrictObject(id: "p-\(i)", groundY: WorldMapGeometry.project(q).y,
                                       building: nil, prop: (kind, q)))
        }
        return objs.sorted { $0.groundY < $1.groundY }
    }

    private var districtObjectsLayer: some View {
        ZStack(alignment: .topLeading) {
            ForEach(districtObjects) { obj in
                if let b = obj.building {
                    buildingView(b.view, ground: b.ground, size: b.size)
                } else if let pr = obj.prop {
                    scatterProp(pr.kind, at: pr.point)
                }
            }
        }
    }

    @ViewBuilder
    private func buildingView(_ b: BuildingView, ground: CGPoint, size: CGFloat) -> some View {
        let block = BuildingBlock(key: b.type, level: b.level, size: size, showLevel: showDetail)
            .offset(x: ground.x - size / 2, y: ground.y - size)
        if let select = onSelectBuilding {
            Button(action: { select(b) }) { block }
                .buttonStyle(.plain)
                .accessibilityIdentifier("worldmap-building-\(b.type.rawValue)")
                .accessibilityLabel("\(ThemePack.active.building(b.type).name), level \(b.level)")
        } else {
            block
        }
    }

    /// The build grid: plot borders show ONLY in build/move mode.
    /// Tapping a plot selects its building, or offers to build on it.
    private var buildGridLayer: some View {
        ZStack(alignment: .topLeading) {
            ForEach(0..<64, id: \.self) { slot in
                let col = slot % 8, row = slot / 8
                let origin = WorldMapGeometry.project(CGPoint(
                    x: WorldMapGeometry.capital.minX + CGFloat(col) * WorldMapGeometry.cellWidth,
                    y: WorldMapGeometry.capital.minY + CGFloat(row) * WorldMapGeometry.cellHeight))
                let building = districtBuildings.first { $0.slot == slot }
                Button(action: {
                    if let b = building { onSelectBuilding?(b) } else { onSelectSlot?(slot) }
                }) {
                    Rectangle()
                        .fill((building != nil ? Color(hex: "E9AD51") : Color.white)
                            .opacity(building != nil ? 0.18 : 0.06))
                        .overlay(Rectangle().stroke(Color.white.opacity(0.45), lineWidth: 1))
                        .frame(width: WorldMapGeometry.cellWidth,
                               height: WorldMapGeometry.cellHeight * WorldMapGeometry.tilt)
                }
                .buttonStyle(.plain)
                .offset(x: origin.x, y: origin.y)
                .accessibilityIdentifier("city-plot-\(slot)")
                .accessibilityLabel(building.map {
                    "\(ThemePack.active.building($0.type).name), level \($0.level)"
                } ?? "Empty plot")
            }
        }
        // The ZStack-level identifier hid the per-plot identifiers:
        // every plot button reported 'city-build-grid' instead of
        // 'city-plot-<slot>' (CI run 48296964822). The grid needs no
        // identifier — the plot buttons carry their own.
    }

    // MARK: - Frost dens nodes (live march targets)

    private var densNodesLayer: some View {
        ZStack(alignment: .topLeading) {
            ForEach(game.nodes) { node in
                let point = WorldMapGeometry.project(densPoint(gridX: node.x, gridY: node.y))
                Button(action: { selectedNode = node }) {
                    ZStack {
                        Circle()
                            .fill(node.defeated ? Color.gray : Color(hex: "7DD3FC"))
                            .frame(width: 44, height: 44)
                            .overlay(Circle().stroke(Color(hex: "2E1B0E"), lineWidth: 3))
                        Image(systemName: node.defeated ? "checkmark" : "snowflake")
                            .font(.system(size: 20)).foregroundColor(.white)
                        Text("Lv \(node.level)")
                            .font(.caption2).bold().foregroundColor(.white)
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(Color(hex: "0C4A6E")).cornerRadius(6)
                            .offset(x: 14, y: -18)
                    }
                    .frame(width: 56, height: 56)
                }
                .buttonStyle(.plain)
                .disabled(node.defeated)
                .opacity(node.defeated ? 0.5 : 1)
                .offset(x: point.x - 28, y: point.y - 28)
                .accessibilityIdentifier("worldmap-node-\(node.id)")
                .accessibilityLabel("\(node.name), level \(node.level)\(node.defeated ? ", cleared" : "")")
            }
        }
    }

    // MARK: - Animated life (positions, fed to the TimelineView layer)

    /// Every building with a chimney smokes (MAP-SPEC §6): every
    /// building in the district gets a slight, continuous smoke puff
    /// from its roof. The life layer keeps the puffs slight.
    private var chimneyPoints: [CGPoint] {
        districtBuildings.map { b in
            let g = WorldMapGeometry.project(WorldMapGeometry.cellGround(slot: b.slot))
            let size = WorldMapGeometry.displaySize(type: b.type, level: b.level)
            return CGPoint(x: g.x + 12, y: g.y - size - 4)
        }
    }

    private var windmillPoint: CGPoint {
        guard let g = groundPoint(for: .lumber),
              let lumber = districtBuildings.first(where: { $0.type == .lumber }) else {
            return CGPoint(x: 458, y: 428)
        }
        return CGPoint(x: g.x, y: g.y - WorldMapGeometry.displaySize(type: .lumber, level: lumber.level) - 8)
    }

    /// Flags fly from the Citadel, Barracks and Academy roofs, and
    /// from the two north district corners. The points are the pole
    /// bases (roof / ground); the life layer draws the pole up from
    /// there with the pennant at the top. Every flag waves.
    private var flagPoints: [CGPoint] {
        var points: [CGPoint] = []
        for type in [BuildingKey.citadel, .barracks, .academy] {
            if let b = districtBuildings.first(where: { $0.type == type }) {
                let g = WorldMapGeometry.project(WorldMapGeometry.cellGround(slot: b.slot))
                points.append(CGPoint(x: g.x,
                                      y: g.y - WorldMapGeometry.displaySize(type: type, level: b.level)))
            }
        }
        points.append(WorldMapGeometry.project(CGPoint(x: WorldMapGeometry.capital.minX + 20,
                                                       y: WorldMapGeometry.capital.minY + 20)))
        points.append(WorldMapGeometry.project(CGPoint(x: WorldMapGeometry.capital.maxX - 20,
                                                       y: WorldMapGeometry.capital.minY + 20)))
        return points
    }

    private var brazierPoint: CGPoint {
        let c = groundPoint(for: .citadel) ?? CGPoint(x: 440, y: 530)
        return CGPoint(x: c.x, y: c.y + 42)
    }

    /// The brazier in front of the Citadel (prop-brazier.png); the
    /// life layer's flame flickers above its bowl.
    private var brazierProp: some View {
        let p = brazierPoint
        return worldImage(ThemePack.active.worldProp("brazier"),
                          fallback: Color.clear,
                          width: WorldArt.brazier, height: WorldArt.brazier)
            .offset(x: p.x - WorldArt.brazier / 2, y: p.y - WorldArt.brazier)
    }

    /// The river band on the tilted plane (for the moving shimmer).
    private var riverBand: CGRect {
        let y = WorldMapGeometry.project(CGPoint(x: 0, y: 1020)).y
        return CGRect(x: 0, y: y, width: WorldMapGeometry.width, height: 60 * WorldMapGeometry.tilt)
    }

    /// The frozen pond's centre on the tilted plane (for the glint).
    private var pondPoint: CGPoint {
        WorldMapGeometry.project(CGPoint(x: WorldMapGeometry.frostfront.midX,
                                         y: WorldMapGeometry.frostfront.midY + 60))
    }

    /// The patrol marches the capital road to the dens and back.
    private var patrolRoad: [CGPoint] {
        [WorldMapGeometry.capitalGate, CGPoint(x: 880, y: 580),
         CGPoint(x: 880, y: 310), CGPoint(x: 1160, y: 310)]
            .map { WorldMapGeometry.project($0) }
    }

    /// Walls patrol: guards walking the north fence line.
    private var fencePatrol: (from: CGPoint, to: CGPoint) {
        (WorldMapGeometry.project(CGPoint(x: WorldMapGeometry.capital.minX + 60,
                                          y: WorldMapGeometry.capital.minY + 8)),
         WorldMapGeometry.project(CGPoint(x: WorldMapGeometry.capital.maxX - 60,
                                          y: WorldMapGeometry.capital.minY + 8)))
    }

    /// Active marches as (road waypoints, progress, troops) for the dots.
    private var marchDots: [(path: [CGPoint], progress: Double, troops: Int)] {
        let now = Date()
        return game.marches.compactMap { m in
            let total = m.arrivesAt.timeIntervalSince(m.departsAt)
            guard total > 0 else { return nil }
            let progress = min(1, max(0, now.timeIntervalSince(m.departsAt) / total))
            let target = WorldMapGeometry.project(densPoint(gridX: m.tx, gridY: m.ty))
            return ([WorldMapGeometry.project(WorldMapGeometry.capitalGate),
                     WorldMapGeometry.project(CGPoint(x: 880, y: 580)),
                     WorldMapGeometry.project(CGPoint(x: 880, y: 310)),
                     target], progress, m.troops.values.reduce(0, +))
        }
    }
}

// MARK: - Polyline movement (marches walk the roads, not straight lines)

/// Point at `distance` along a polyline (0 = first waypoint).
func pointAlongPolyline(_ points: [CGPoint], _ distance: CGFloat) -> CGPoint {
    var remaining = max(0, distance)
    for i in 0..<(points.count - 1) {
        let a = points[i], b = points[i + 1]
        let seg = hypot(b.x - a.x, b.y - a.y)
        if remaining <= seg {
            let f = seg > 0 ? remaining / seg : 0
            return CGPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f)
        }
        remaining -= seg
    }
    return points.last ?? .zero
}

func polylineLength(_ points: [CGPoint]) -> CGFloat {
    zip(points, points.dropFirst()).map { hypot($1.x - $0.x, $1.y - $0.y) }.reduce(0, +)
}

// MARK: - Animated life layer (TimelineView-driven, no taps)

/// Everything on the map that moves: chimney smoke, waving flags, the
/// windmill turning, the saw blade, the brazier flame, construction
/// dust and scaffolding, per-building activity (harvesters, cart,
/// furnace, drills, runes, guards, patrols), the patrol marching the
/// capital road, the dots of marches in flight, and drifting clouds.
/// Driven by wall-clock time so two screenshots seconds apart differ.
struct WorldMapLife: View {
    let t: Double
    let chimneys: [CGPoint]
    let windmill: CGPoint
    let flags: [CGPoint]
    let brazier: CGPoint
    let dust: CGPoint?
    let scaffold: CGPoint?
    let farm: CGPoint?
    let lumber: CGPoint?
    let quarry: CGPoint?
    let goldmint: CGPoint?
    let barracks: CGPoint?
    let academy: CGPoint?
    let citadel: CGPoint?
    let patrolRoad: [CGPoint]
    let fencePatrol: (from: CGPoint, to: CGPoint)
    let marches: [(path: [CGPoint], progress: Double, troops: Int)]
    /// The river band on the tilted plane (for the moving shimmer).
    let river: CGRect
    /// The frozen pond's centre (for the glint).
    let pond: CGPoint

    var body: some View {
        ZStack(alignment: .topLeading) {
            clouds
            riverShimmer
            pondGlint
            // Chimney smoke: slight, continuous — three small puffs
            // rising and fading per chimney (MAP-SPEC §6).
            ForEach(Array(chimneys.enumerated()), id: \.offset) { _, chimney in
                ForEach(0..<3, id: \.self) { i in
                    let phase = (t * 0.2 + Double(i) * 0.33).truncatingRemainder(dividingBy: 1)
                    Circle()
                        .fill(Color.white.opacity(Double(1 - phase) * 0.55))
                        .frame(width: 8 + phase * 10, height: 8 + phase * 10)
                        .offset(x: chimney.x - 4 - phase * 5, y: chimney.y - phase * 40)
                }
            }
            // Flags waving: the pennant flies at the top of its pole
            // and waves from the pole; the pole's base sits on the roof
            // (the flag point). Every flag moves.
            ForEach(Array(flags.enumerated()), id: \.offset) { idx, flag in
                VStack(alignment: .leading, spacing: 0) {
                    Triangle()
                        .fill(Color(hex: "FF7A29"))
                        .frame(width: 20, height: 13)
                        .rotationEffect(.degrees(sin(t * 2 + Double(idx)) * 14), anchor: .leading)
                    Rectangle().fill(Color(hex: "8A6A45")).frame(width: 3, height: 26)
                }
                .offset(x: flag.x, y: flag.y - 39)
            }
            // Windmill turning over the Lumber Mill: one rev per 6s.
            // Each blade is offset up from the hub and rotated around
            // its own bottom edge — the hub — so it sweeps a circle.
            ZStack {
                ForEach(0..<4, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color(hex: "F5EFE6"))
                        .frame(width: 8, height: 44)
                        .offset(y: -22)
                        .rotationEffect(.degrees(t * 60 + Double(i) * 90), anchor: .bottom)
                }
                Circle().fill(Color(hex: "8A6A45")).frame(width: 14, height: 14)
            }
            .offset(x: windmill.x - 7, y: windmill.y - 7)
            // Saw blade spinning at the Mill (lumber), with logs.
            if let lumber {
                ZStack {
                    Circle().fill(Color(hex: "9AA3AD")).frame(width: 26, height: 26)
                    ForEach(0..<4, id: \.self) { i in
                        Rectangle().fill(Color(hex: "6B7280")).frame(width: 3, height: 26)
                            .rotationEffect(.degrees(t * 180 + Double(i) * 45))
                    }
                    Circle().fill(Color(hex: "5A3A22")).frame(width: 8, height: 8)
                }
                .offset(x: lumber.x - 13, y: lumber.y - 96)
                Rectangle().fill(Color(hex: "8A6A45")).frame(width: 30, height: 8)
                    .offset(x: lumber.x - 40, y: lumber.y - 14)
            }
            // Brazier flame flickering above the bowl (prop-brazier.png
            // flame shape): the bowl sits near the top of the 96pt
            // brazier image, so the flame overlays it there.
            ZStack {
                Ellipse().fill(Color(hex: "FF7A29"))
                    .frame(width: 14, height: 20)
                    .scaleEffect(x: 1, y: 1 + 0.18 * sin(t * 7), anchor: .bottom)
                Ellipse().fill(Color(hex: "FBBF24"))
                    .frame(width: 8, height: 12)
                    .scaleEffect(x: 1, y: 1 + 0.25 * sin(t * 11 + 1), anchor: .bottom)
                    .opacity(0.85 + 0.15 * sin(t * 13))
            }
            .offset(x: brazier.x - 7, y: brazier.y - 84)
            // Construction: scaffolding + dust over the build in progress.
            if let scaffold {
                ZStack {
                    Rectangle().fill(Color(hex: "8A6A45")).frame(width: 4, height: 70)
                        .rotationEffect(.degrees(45))
                    Rectangle().fill(Color(hex: "8A6A45")).frame(width: 4, height: 70)
                        .rotationEffect(.degrees(-45))
                    Rectangle().fill(Color(hex: "8A6A45")).frame(width: 60, height: 4)
                }
                .offset(x: scaffold.x - 30, y: scaffold.y - 70)
            }
            if let dust {
                ForEach(0..<3, id: \.self) { i in
                    Circle()
                        .fill(Color(hex: "D9C7A7").opacity(0.55))
                        .frame(width: 14, height: 14)
                        .scaleEffect(0.7 + 0.3 * sin(t * 3 + Double(i) * 2))
                        .offset(x: dust.x - 20 + CGFloat(i) * 20, y: dust.y - 7)
                }
            }
            // Farm harvesters working the crop rows.
            if let farm {
                ForEach(0..<2, id: \.self) { i in
                    Circle().fill(Color(hex: "FF7A29")).frame(width: 10, height: 10)
                        .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                        .offset(x: farm.x - 60 + CGFloat(i) * 40 + 24 * CGFloat(sin(t * 0.5 + Double(i) * 2)),
                                y: farm.y + 52 + CGFloat(i) * 16)
                }
            }
            // Quarry cart rolling back and forth on its track.
            if let quarry {
                ZStack {
                    Rectangle().fill(Color(hex: "6B7280")).frame(width: 22, height: 12)
                    Circle().fill(Color(hex: "2E1B0E")).frame(width: 7, height: 7).offset(x: -6, y: 8)
                    Circle().fill(Color(hex: "2E1B0E")).frame(width: 7, height: 7).offset(x: 6, y: 8)
                }
                .offset(x: quarry.x + 50 * CGFloat(sin(t * 0.4)) - 11, y: quarry.y - 8)
            }
            // Mint furnace glow, breathing.
            if let goldmint {
                Ellipse().fill(Color(hex: "FF7A29"))
                    .opacity(0.35 + 0.25 * sin(t * 3))
                    .frame(width: 44, height: 20)
                    .offset(x: goldmint.x - 22, y: goldmint.y - 34)
            }
            // Barracks troops drilling in place (MAP-SPEC §4: one
            // uniform, every soldier different).
            if let barracks {
                ForEach(0..<3, id: \.self) { i in
                    TroopFigure(index: i)
                        .offset(x: barracks.x - 25 + CGFloat(i) * 18,
                                y: barracks.y - 18 - abs(sin(t * 4 + Double(i))) * 6)
                }
            }
            // Academy runes orbiting the tower.
            if let academy {
                ForEach(0..<2, id: \.self) { i in
                    Image(systemName: "sparkle").font(.system(size: 12))
                        .foregroundColor(Color(hex: "A4C6D6"))
                        .rotationEffect(.degrees(t * 40 + Double(i) * 180))
                        .offset(x: academy.x - 6 + 24 * CGFloat(cos(t * 0.8 + Double(i) * 3.14)),
                                y: academy.y - 88 + 10 * CGFloat(sin(t * 0.8 + Double(i) * 3.14)))
                }
            }
            // Citadel guards at the lit entrance.
            if let citadel {
                Ellipse().fill(Color(hex: "E9AD51"))
                    .opacity(0.5 + 0.2 * sin(t * 2))
                    .frame(width: 40, height: 14)
                    .offset(x: citadel.x - 20, y: citadel.y - 8)
                ForEach(0..<2, id: \.self) { i in
                    TroopFigure(index: 10 + i)
                        .offset(x: citadel.x - 31 + CGFloat(i) * 48 + 14 * CGFloat(sin(t * 0.3 + Double(i) * 2)),
                                y: citadel.y - 20)
                }
            }
            // Walls patrol: guards walking the north fence line.
            wallsPatrol
            // The patrol marching the capital road, there and back.
            patrolView
            // March arrows + a soldier leading each march in flight.
            ForEach(Array(marches.enumerated()), id: \.offset) { _, m in
                Path { p in
                    guard let first = m.path.first else { return }
                    p.move(to: first)
                    for pt in m.path.dropFirst() { p.addLine(to: pt) }
                }
                .stroke(Color(hex: "FF7A29"), style: StrokeStyle(lineWidth: 3, dash: [8, 6]))
                let pos = pointAlongPolyline(m.path, m.progress * polylineLength(m.path))
                ZStack {
                    TroopFigure(index: 40)
                    Text("\(m.troops)").font(.caption2).bold().foregroundColor(.white)
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(Color(hex: "2E1B0E").opacity(0.8)).cornerRadius(6)
                        .offset(y: -16)
                }
                .offset(x: pos.x - 7, y: pos.y - 18)
            }
        }
    }

    /// Water moving (MAP-SPEC §6): sparkles drifting down the river.
    private var riverShimmer: some View {
        ZStack(alignment: .topLeading) {
            ForEach(0..<3, id: \.self) { i in
                let x = (CGFloat(t * 24) + CGFloat(i) * 640)
                    .truncatingRemainder(dividingBy: river.width + 200) - 100
                Ellipse().fill(Color.white.opacity(0.5 + 0.3 * sin(t * 2 + Double(i) * 2)))
                    .frame(width: 26, height: 6)
                    .offset(x: river.minX + x, y: river.minY + river.height / 2 - 3)
            }
        }
    }

    /// A slow glint on the frozen pond.
    private var pondGlint: some View {
        Ellipse().fill(Color.white.opacity(0.25 + 0.15 * sin(t * 1.5)))
            .frame(width: 120, height: 26)
            .offset(x: pond.x - 60, y: pond.y - 13)
    }

    /// Clouds drifting across the sky, slow and subtle.
    private var clouds: some View {
        ZStack(alignment: .topLeading) {
            ForEach(0..<3, id: \.self) { i in
                let baseX: CGFloat = [300, 950, 1550][i]
                let y: CGFloat = [56, 96, 70][i]
                let x = (baseX + CGFloat(t * 6)).truncatingRemainder(dividingBy: 2300) - 200
                HStack(spacing: -14) {
                    Ellipse().fill(Color.white.opacity(0.85)).frame(width: 70, height: 26)
                    Ellipse().fill(Color.white.opacity(0.85)).frame(width: 90, height: 34)
                    Ellipse().fill(Color.white.opacity(0.85)).frame(width: 60, height: 24)
                }
                .offset(x: x, y: y)
            }
        }
    }

    private var wallsPatrol: some View {
        // There and back along the north fence, one round trip per 20s.
        let p = (t.truncatingRemainder(dividingBy: 20)) / 20
        let pp = p < 0.5 ? p * 2 : 2 - p * 2
        let pos = CGPoint(x: fencePatrol.from.x + (fencePatrol.to.x - fencePatrol.from.x) * pp,
                          y: fencePatrol.from.y)
        return HStack(spacing: 4) {
            ForEach(0..<2, id: \.self) { i in
                TroopFigure(index: 20 + i)
            }
        }
        .offset(x: pos.x - 16, y: pos.y - 18)
    }

    private var patrolView: some View {
        // There and back along the road, one round trip per 16s.
        let total = polylineLength(patrolRoad)
        let p = (t.truncatingRemainder(dividingBy: 16)) / 16
        let pp = p < 0.5 ? p * 2 : 2 - p * 2
        let pos = pointAlongPolyline(patrolRoad, pp * total)
        return HStack(spacing: 2) {
            ForEach(0..<3, id: \.self) { i in
                TroopFigure(index: 30 + i)
            }
        }
        .offset(x: pos.x - 22, y: pos.y - 18)
        .accessibilityIdentifier("worldmap-patrol")
    }
}

// MARK: - Troop figure (variation inside one uniform)
//
// MAP-SPEC §4: train troops; units look partially different from
// each other (faces, builds, gear details) but all wear the SAME
// uniform matching the theme/faction (Inferno fire). The pattern is
// Rise of Kingdoms': one uniform per faction — same silhouette, same
// palette — with per-soldier variation in height/build, helmet plume,
// shield shape and skin tone, hashed from the soldier's index so a
// squad reads as individuals, not clones. (Clash of Clans clones its
// troops identically; this follows RoK, per Henry's examples.)
struct TroopFigure: View {
    let index: Int

    var body: some View {
        let h = UInt64(index &* 2654435761) ^ 0x9E3779B97F4A7C15
        let plume = [Color(hex: "FF7A29"), Color(hex: "FBBF24"),
                     Color(hex: "E9AD51"), Color(hex: "BD6332")][Int(h >> 4) % 4]
        let skin = [Color(hex: "E8B98A"), Color(hex: "C98A5A"),
                    Color(hex: "8A5A3B")][Int(h >> 8) % 3]
        let roundShield = (h >> 12) % 2 == 0
        return ZStack(alignment: .top) {
            // Tunic: the Inferno uniform, same on every soldier.
            RoundedRectangle(cornerRadius: 2)
                .fill(Color(hex: "FF7A29"))
                .frame(width: 10, height: 10).offset(y: 8)
            // Head.
            Circle().fill(skin).frame(width: 7, height: 7).offset(y: 2)
            // Helmet plume: the per-soldier variation.
            Triangle().fill(plume).frame(width: 5, height: 5).offset(y: -2)
            // Shield: round or square, gold-trimmed.
            if roundShield {
                Circle().fill(Color(hex: "FBBF24")).frame(width: 6, height: 6)
                    .offset(x: -7, y: 10)
            } else {
                RoundedRectangle(cornerRadius: 1).fill(Color(hex: "FBBF24"))
                    .frame(width: 6, height: 7).offset(x: -7, y: 10)
            }
        }
        .frame(width: 14, height: 18)
        .scaleEffect(0.9 + 0.1 * CGFloat(h % 3))
    }
}

// MARK: - Building block (Batch 1 sprite, stage 1)
//
// A building with shadows, height and a roofline — it reads as a
// structure standing on the land, not an icon in a slot. MAP-SPEC
// §2/§3: the Batch 1 sprite IS the stage-1 building. The sprite
// changes at Lv 3 and Lv 5 (buildingSprite maps level -> stage 1..3)
// and the block grows with level, so an upgrade is visible on the
// map. The sprite carries its own ground shadow (art brief), so no
// extra shadow is drawn when it loads; the flat geometry below is
// the fallback when the art is missing. The roof colour in the
// fallback marks the same milestones: wood (Lv 1-2), ember (Lv 3-4),
// gold (Lv 5). The Citadel is bigger: a multi-tile footprint.
// No name is printed under the block in normal play — building info
// is contextual, only after selection.

struct BuildingBlock: View {
    let key: BuildingKey
    let level: Int
    let size: CGFloat
    /// The level pip only reads up close (level of detail).
    var showLevel: Bool = true

    var body: some View {
        let theme = ThemePack.active
        if let sprite = theme.buildingSprite(key, level: level),
           UIImage(named: sprite) != nil {
            ZStack(alignment: .topLeading) {
                Image(sprite).resizable().scaledToFit()
                    .frame(width: size, height: size)
                // Tiny level pip (up close only — no large names in play).
                if showLevel && level > 1 {
                    Text("Lv \(level)")
                        .font(.caption2).bold().foregroundColor(.white)
                        .padding(.horizontal, 4).padding(.vertical, 1)
                        .background(Color(hex: "2E1B0E").opacity(0.8)).cornerRadius(5)
                        .offset(x: size * 0.62, y: 0)
                }
            }
            .frame(width: size, height: size)
        } else {
            fallbackBlock(theme: theme)
        }
    }

    private func fallbackBlock(theme: ThemePack) -> some View {
        let def = theme.building(key)
        // Roof color marks upgrade milestones.
        let roof: Color = level >= 5 ? Color(hex: "E9AD51")
            : level >= 3 ? Color(hex: "BD6332") : Color(hex: "70442E")
        return ZStack(alignment: .topLeading) {
            // Ground contact shadow.
            Ellipse().fill(Color.black.opacity(0.35))
                .frame(width: size * 1.05, height: size * 0.24)
                .offset(x: -size * 0.025, y: size * 0.86)
            // Body: warm stone/wood front face.
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(hex: "70442E"))
                .overlay(RoundedRectangle(cornerRadius: 8)
                    .stroke(Color(hex: "2E1B0E"), lineWidth: 3))
                .frame(width: size * 0.86, height: size * 0.55)
                .offset(x: size * 0.07, y: size * 0.32)
            // Pitched roofline.
            Triangle().fill(roof)
                .overlay(Triangle().stroke(Color(hex: "2E1B0E"), lineWidth: 2))
                .frame(width: size * 0.98, height: size * 0.38)
                .offset(x: size * 0.01, y: -size * 0.02)
            // Gold trim at high level.
            if level >= 4 {
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color(hex: "E9AD51"), lineWidth: 2)
                    .frame(width: size * 0.86, height: size * 0.55)
                    .offset(x: size * 0.07, y: size * 0.32)
            }
            // Building glyph on the front face.
            Image(systemName: key == .citadel ? "crown.fill" : def.icon)
                .font(.system(size: size * 0.30))
                .foregroundColor(key == .citadel ? Color(hex: "E9AD51") : .white)
                .frame(width: size * 0.30, height: size * 0.30)
                .offset(x: size * 0.35, y: size * 0.45)
            // Tiny level pip (up close only — no large names in play).
            if showLevel && level > 1 {
                Text("Lv \(level)")
                    .font(.caption2).bold().foregroundColor(.white)
                    .padding(.horizontal, 4).padding(.vertical, 1)
                    .background(Color(hex: "2E1B0E").opacity(0.8)).cornerRadius(5)
                    .offset(x: size * 0.62, y: -size * 0.04)
            }
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Placeholder props (World Pack assets at their sizes)

/// A triangle shape for pine trees and flags.
struct Triangle: Shape {
    func path(in rect: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: rect.midX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            p.closeSubpath()
        }
    }
}

/// tree-pine-frost.png (384x384): snow-capped pine, cool rim.
struct PineProp: View {
    let size: CGFloat
    var body: some View {
        ZStack(alignment: .top) {
            Rectangle().fill(Color(hex: "5A3A22")).frame(width: 10, height: size * 0.25)
                .offset(y: size * 0.72)
            Triangle().fill(Color(hex: "2F6B4F")).frame(width: size * 0.85, height: size * 0.4)
                .offset(y: size * 0.42)
            Triangle().fill(Color(hex: "357A59")).frame(width: size * 0.65, height: size * 0.35)
                .offset(y: size * 0.2)
            Triangle().fill(Color(hex: "3E8A66")).frame(width: size * 0.45, height: size * 0.3)
                .offset(y: size * 0.02)
            Triangle().fill(Color.white).frame(width: size * 0.2, height: size * 0.12)
                .offset(y: size * 0.02)
        }
        .frame(width: size, height: size)
    }
}

/// tree-oak-ember.png (384x384): chunky oak, ember-orange leaves.
struct OakProp: View {
    let size: CGFloat
    var body: some View {
        ZStack {
            Rectangle().fill(Color(hex: "5A3A22")).frame(width: 12, height: size * 0.4)
                .offset(y: size * 0.22)
            Circle().fill(Color(hex: "E07830")).frame(width: size * 0.55, height: size * 0.55)
                .offset(x: -size * 0.16, y: -size * 0.08)
            Circle().fill(Color(hex: "F08A3C")).frame(width: size * 0.5, height: size * 0.5)
                .offset(x: size * 0.16, y: -size * 0.05)
            Circle().fill(Color(hex: "D96A24")).frame(width: size * 0.45, height: size * 0.45)
                .offset(y: -size * 0.22)
        }
        .frame(width: size, height: size)
    }
}

/// tree-burnt.png (384x384): charred tree, ember cracks.
struct BurntProp: View {
    let size: CGFloat
    var body: some View {
        ZStack {
            Rectangle().fill(Color(hex: "2A2018")).frame(width: 12, height: size * 0.7)
                .offset(y: size * 0.12)
            Rectangle().fill(Color(hex: "2A2018")).frame(width: 8, height: size * 0.35)
                .rotationEffect(.degrees(-35)).offset(x: -size * 0.16, y: -size * 0.12)
            Rectangle().fill(Color(hex: "2A2018")).frame(width: 8, height: size * 0.3)
                .rotationEffect(.degrees(30)).offset(x: size * 0.14, y: -size * 0.08)
            Rectangle().fill(Color(hex: "FF7A29")).frame(width: 3, height: size * 0.3)
                .offset(y: size * 0.15)
        }
        .frame(width: size, height: size)
    }
}

/// tree-blossom.png (384x384): small flowering tree, pink-white.
struct BlossomProp: View {
    let size: CGFloat
    var body: some View {
        ZStack {
            Rectangle().fill(Color(hex: "5A3A22")).frame(width: 10, height: size * 0.4)
                .offset(y: size * 0.22)
            Circle().fill(Color(hex: "F2A7C3")).frame(width: size * 0.5, height: size * 0.5)
                .offset(x: -size * 0.14, y: -size * 0.06)
            Circle().fill(Color(hex: "F7C6D9")).frame(width: size * 0.45, height: size * 0.45)
                .offset(x: size * 0.14, y: -size * 0.04)
            Circle().fill(Color(hex: "F2A7C3")).frame(width: size * 0.4, height: size * 0.4)
                .offset(y: -size * 0.2)
        }
        .frame(width: size, height: size)
    }
}

/// prop-rock-basalt.png (256x256): basalt boulder, ember crack glow.
struct BasaltProp: View {
    let size: CGFloat
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10)
                .fill(Color(hex: "4A4A52")).frame(width: size * 0.85, height: size * 0.6)
                .rotationEffect(.degrees(-6))
            Rectangle().fill(Color(hex: "FF7A29")).frame(width: 3, height: size * 0.45)
                .rotationEffect(.degrees(18))
        }
        .frame(width: size, height: size)
    }
}

/// prop-rock-snow.png (256x256): snow-capped rock, cool rim.
struct SnowRockProp: View {
    let size: CGFloat
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10)
                .fill(Color(hex: "9FB3C8")).frame(width: size * 0.85, height: size * 0.6)
                .rotationEffect(.degrees(5))
            Ellipse().fill(Color.white).frame(width: size * 0.6, height: size * 0.22)
                .offset(y: -size * 0.18)
        }
        .frame(width: size, height: size)
    }
}

/// prop-bush.png (256x256): round dark-green bush with berries.
struct BushProp: View {
    let size: CGFloat
    var body: some View {
        ZStack {
            Circle().fill(Color(hex: "2E5B34")).frame(width: size * 0.6, height: size * 0.6)
                .offset(x: -size * 0.14)
            Circle().fill(Color(hex: "357A3E")).frame(width: size * 0.55, height: size * 0.55)
                .offset(x: size * 0.14)
            Circle().fill(Color(hex: "E5484D")).frame(width: 6, height: 6).offset(x: -8, y: -6)
            Circle().fill(Color(hex: "E5484D")).frame(width: 6, height: 6).offset(x: 10, y: 4)
            Circle().fill(Color(hex: "E5484D")).frame(width: 6, height: 6).offset(x: 0, y: 10)
        }
        .frame(width: size, height: size)
    }
}

/// prop-grass-tuft.png (256x256): small grass tuft cluster.
struct GrassProp: View {
    let size: CGFloat
    var body: some View {
        HStack(spacing: 2) {
            Triangle().fill(Color(hex: "4ADE80")).frame(width: 10, height: size * 0.5)
            Triangle().fill(Color(hex: "22C55E")).frame(width: 12, height: size * 0.65)
            Triangle().fill(Color(hex: "4ADE80")).frame(width: 10, height: size * 0.45)
        }
        .frame(width: size, height: size)
    }
}

/// prop-fence.png (512x256): short wooden fence segment, chunky posts.
struct FenceProp: View {
    var body: some View {
        ZStack {
            Rectangle().fill(Color(hex: "7A5A2E")).frame(width: WorldArt.fenceWidth, height: 8)
                .offset(y: -12)
            Rectangle().fill(Color(hex: "7A5A2E")).frame(width: WorldArt.fenceWidth, height: 8)
                .offset(y: 10)
            Rectangle().fill(Color(hex: "5A3A22")).frame(width: 12, height: WorldArt.fenceHeight)
                .offset(x: -WorldArt.fenceWidth / 2 + 8)
            Rectangle().fill(Color(hex: "5A3A22")).frame(width: 12, height: WorldArt.fenceHeight)
                .offset(x: WorldArt.fenceWidth / 2 - 8)
            Rectangle().fill(Color(hex: "5A3A22")).frame(width: 12, height: WorldArt.fenceHeight)
        }
        .frame(width: WorldArt.fenceWidth, height: WorldArt.fenceHeight)
    }
}

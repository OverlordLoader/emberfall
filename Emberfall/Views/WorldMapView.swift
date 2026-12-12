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
//   terrain tile 512px -> 64x32 diamond   (WorldMapGeometry.tileW/tileH)
//   tree 384px         -> 50pt square     (WorldArt.tree)
//   prop 256px         -> 64pt square     (WorldArt.prop)
//   brazier 384px      -> 96pt square
//   fence 512x256px    -> 128x64pt
//   water 512px        -> diamond tile (river) / 4x4-cell diamond (pond)
enum WorldArt {
    /// A tree is ~0.6x a building (round 4): the locked concept
    /// shows modest trees around the district, not giants taller
    /// than the buildings. Was 96.
    static let tree: CGFloat = 64 // slice12: ~0.54x 118 building (was 50, unrescaled)
    static let prop: CGFloat = 72 // slice12 rescale with buildings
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
            // Decorative: sprite art is never an accessibility
            // element. Plain Image(name) put ~430 labelled images
            // in the AX tree and every XCUITest query re-resolved
            // them (testWorldMap gate, CI 48748655341);
            // accessibilityHidden on ancestors did not remove them.
            Image(decorative: name).resizable().scaledToFit()
        } else {
            fallback
        }
    }
    .frame(width: width, height: height)
}

/// Deterministic hash jitter in [-1, 1) for wobble (same seed → same
/// offset, so the field never reshuffles).
private func wobbleHash(_ seed: Int, _ i: Int) -> CGFloat {
    CGFloat(TerrainField.variationHash(seed, i, 0) * 2 - 1)
}

/// A smooth closed curve through the given points (quadratic
/// segments through edge midpoints, so wobbled masks read as organic
/// land, not low-poly facets — the old straight segments every 64pt
/// were the large angular facets in CI 48505294011).
private func smoothClosedPath(_ pts: [CGPoint]) -> Path {
    guard pts.count >= 3 else { return Path() }
    let n = pts.count
    func mid(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
        CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
    }
    var p = Path()
    p.move(to: mid(pts[0], pts[1]))
    for i in 1..<n {
        p.addQuadCurve(to: mid(pts[i], pts[(i + 1) % n]), control: pts[i])
    }
    // The final segment (through pts[0]) is a quad too — a straight
    // closeSubpath would put one visible flat edge in the mask.
    p.addQuadCurve(to: mid(pts[0], pts[1]), control: pts[0])
    p.closeSubpath()
    return p
}

/// One terrain draw operation: a path + how it is painted. The
/// terrain field is rendered as SwiftUI Path views (one normal-sized
/// layer per op, sized to the path's bounding box), not as one giant
/// 8192x4096 Canvas — the giant Canvas did not rasterize its material
/// field at World zoom (CI 48505294011: blank in the zoomed-out
/// capture, half-drawn in the wilds capture, fine up close), while
/// the sprites (normal SwiftUI layers) rendered at every zoom. The
/// Canvas stays only for the chunk-culled detail + the receipt hook.
private struct TerrainDrawOp {
    enum Paint {
        case fill(Color)
        case stroke(Color, CGFloat, [CGFloat]) // color, lineWidth, dash (empty = solid)
        case fillGradient(Gradient, CGPoint, CGPoint) // gradient, start, end (canvas coords)
        /// Radial fade: a soft tonal blob — full colour at the centre,
        /// fading to transparent at `radius` (canvas points), so tonal
        /// variation never ends in a hard edge. The old flat tonal
        /// blobs read as large angular low-poly facets up close
        /// (round-1 capture (b)).
        case fillRadial(Gradient, CGPoint, CGFloat) // gradient, center (canvas coords), end radius
    }
    var path: Path
    var paint: Paint
    /// Padding around the path's bounding box, so strokes (which
    /// extend past the path) are not clipped by the view's frame.
    var pad: CGFloat = 40
}

/// A closed path through cell-space points, wobbled so biome masks
/// read as organic land: each edge is sampled every ~24 canvas points
/// (was 64 — the coarse sampling was the large angular facets) and
/// offset perpendicular by a deterministic hash jitter (amplitude in
/// canvas points), then smoothed through the sample points.
private func wobbledCellPath(cells: [CGPoint], amplitude: CGFloat, seed: Int) -> Path {
    guard cells.count >= 3 else { return Path() }
    var pts: [CGPoint] = []
    for i in 0..<cells.count {
        let a = WorldMapGeometry.project(cells[i])
        let b = WorldMapGeometry.project(cells[(i + 1) % cells.count])
        let len = hypot(b.x - a.x, b.y - a.y)
        let steps = max(1, Int(len / 24))
        let nx = -(b.y - a.y) / max(1, len), ny = (b.x - a.x) / max(1, len)
        for s in 0..<steps {
            let f = CGFloat(s) / CGFloat(steps)
            let j = wobbleHash(seed, i * 100 + s) * amplitude
            pts.append(CGPoint(x: a.x + (b.x - a.x) * f + nx * j, y: a.y + (b.y - a.y) * f + ny * j))
        }
    }
    return smoothClosedPath(pts)
}

/// A wobbled blob (an ellipse in CELL space, so it follows the
/// isometric plane) centred at a cell point, radii in cells.
/// 32 sample points, smoothed — the old 16 straight segments read as
/// a faceted polygon up close.
private func wobbledCellEllipse(at cell: CGPoint, radiusX: CGFloat, radiusY: CGFloat, seed: Int) -> Path {
    var pts: [CGPoint] = []
    let n = 32
    for i in 0..<n {
        let a = CGFloat(i) / CGFloat(n) * 2 * .pi
        let r = 1 + wobbleHash(seed, i) * 0.18
        let c = CGPoint(x: cell.x + cos(a) * radiusX * r, y: cell.y + sin(a) * radiusY * r)
        pts.append(WorldMapGeometry.project(c))
    }
    return smoothClosedPath(pts)
}

/// Procedural ground grain (world-zoom lane): a seamless 1024x1024
/// tile of fBm value noise mapped to the field's olive ramp, with
/// per-channel grain and dirt/dark speckles, generated once at
/// first use, repeated into a 4096x2048 canvas-aspect image with
/// the radial fade toward the frost north-east baked into its
/// alpha — one plain image layer, no per-frame mask or tiling.
///
/// Why: the measured defect was a flat field (200x200px patch:
/// std 0.95, 63 colours vs concept 34.6 / 17,189). Tier A canvas
/// marks (~80/chunk) only reached std ~1.2 / ~200 colours — at
/// ~1% ground coverage they cannot texture a field, however many
/// families they have. Shipped kingdom games texture ground with
/// a repeating painted tile (Tiles Survive: scalloped tonal
/// patchwork + specks); this is that tile, generated in code so
/// it is deterministic and needs no art dependency. Prototype
/// measured std 9-15 / 11k-15k colours per open-field patch.
enum GroundGrain {
    static let tileSize = 1024
    static let image: UIImage = makeImage()

    private struct SplitMix64 {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
        mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
    }

    private static func makeImage() -> UIImage {
        let s = tileSize
        var rng = SplitMix64(state: 61)
        // Value-noise lattices, wrapped for seamless tiling.
        let octaves: [(cells: Int, weight: Double)] = [(5, 0.40), (11, 0.27), (23, 0.19), (47, 0.14)]
        var lattices: [[Double]] = []
        for oct in octaves {
            lattices.append((0..<(oct.cells * oct.cells)).map { _ in rng.unit() })
        }
        func sample(_ lattice: [Double], cells: Int, x: Double, y: Double) -> Double {
            let gx = x / Double(s) * Double(cells)
            let gy = y / Double(s) * Double(cells)
            let x0 = Int(gx.rounded(.down)) % cells
            let y0 = Int(gy.rounded(.down)) % cells
            let x1 = (x0 + 1) % cells
            let y1 = (y0 + 1) % cells
            var fx = gx - gx.rounded(.down)
            var fy = gy - gy.rounded(.down)
            fx = fx * fx * (3 - 2 * fx)
            fy = fy * fy * (3 - 2 * fy)
            let top = lattice[y0 * cells + x0] * (1 - fx) + lattice[y0 * cells + x1] * fx
            let bot = lattice[y1 * cells + x0] * (1 - fx) + lattice[y1 * cells + x1] * fx
            return top * (1 - fy) + bot * fy
        }
        // Palette ramp: dark moss -> field olive -> dry light.
        let dark = (52.0, 66.0, 36.0)
        let mid = (112.0, 126.0, 66.0)
        let light = (176.0, 188.0, 112.0)
        var px = [UInt8](repeating: 255, count: s * s * 4)
        // First pass: noise range for normalisation.
        var noise = [Double](repeating: 0, count: s * s)
        var lo = Double.greatestFiniteMagnitude
        var hi = -Double.greatestFiniteMagnitude
        for y in 0..<s {
            for x in 0..<s {
                var n = 0.0
                for (i, oct) in octaves.enumerated() {
                    n += oct.weight * sample(lattices[i], cells: oct.cells, x: Double(x), y: Double(y))
                }
                noise[y * s + x] = n
                if n < lo { lo = n }
                if n > hi { hi = n }
            }
        }
        let span = max(hi - lo, 0.0001)
        for i in 0..<(s * s) {
            let n = (noise[i] - lo) / span
            let r: Double, g: Double, b: Double
            if n < 0.5 {
                let t = n * 2
                r = dark.0 + (mid.0 - dark.0) * t
                g = dark.1 + (mid.1 - dark.1) * t
                b = dark.2 + (mid.2 - dark.2) * t
            } else {
                let t = (n - 0.5) * 2
                r = mid.0 + (light.0 - mid.0) * t
                g = mid.1 + (light.1 - mid.1) * t
                b = mid.2 + (light.2 - mid.2) * t
            }
            px[i * 4] = UInt8(min(255, max(0, r + (rng.unit() - 0.5) * 16)))
            px[i * 4 + 1] = UInt8(min(255, max(0, g + (rng.unit() - 0.5) * 16)))
            px[i * 4 + 2] = UInt8(min(255, max(0, b + (rng.unit() - 0.5) * 16)))
            px[i * 4 + 3] = 255
        }
        // Dirt / dark-moss speckles, wrapped.
        // Speckles stay small and soft: at display scale one tile
        // pixel is ~2.2 screen px, and the first version's r2-7
        // alpha-0.5 discs read as brown polka dots (CI 48748655341).
        for _ in 0..<1800 {
            let cx = Int(rng.unit() * Double(s))
            let cy = Int(rng.unit() * Double(s))
            let rad = 1 + Int(rng.unit() * 3)
            let dirt = rng.unit() < 0.6
            let c = dirt ? (150.0, 118.0, 80.0) : (84.0, 100.0, 60.0)
            let a = 0.10 + rng.unit() * 0.16
            for dy in -rad...rad {
                for dx in -rad...rad where dx * dx + dy * dy <= rad * rad {
                    let xx = (cx + dx + s) % s
                    let yy = (cy + dy + s) % s
                    let i = (yy * s + xx) * 4
                    px[i] = UInt8(Double(px[i]) * (1 - a) + c.0 * a)
                    px[i + 1] = UInt8(Double(px[i + 1]) * (1 - a) + c.1 * a)
                    px[i + 2] = UInt8(Double(px[i + 2]) * (1 - a) + c.2 * a)
                }
            }
        }
        let tileCtx = CGContext(data: &px, width: s, height: s, bitsPerComponent: 8,
                                bytesPerRow: s * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let tile = tileCtx?.makeImage() else { return UIImage() }
        // Repeat the tile into a canvas-aspect image (4096x2048,
        // 2 canvas pt per pixel) and bake the radial fade: full
        // texture across the temperate field the camera frames,
        // fading out toward the frost north-east so olive grain
        // never sits on snow. Centre = district (canvas 4096,2048
        // -> image 2048,1024); fade 2232 -> 3600 canvas pt.
        let w = 4096, h = 2048
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return UIImage(cgImage: tile, scale: 1, orientation: .up) }
        for ty in 0..<2 {
            for tx in 0..<4 {
                ctx.draw(tile, in: CGRect(x: tx * s, y: ty * s, width: s, height: s))
            }
        }
        ctx.setBlendMode(.destinationIn)
        let fade = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                              colors: [UIColor.black.cgColor,
                                       UIColor.black.cgColor,
                                       UIColor.clear.cgColor] as CFArray,
                              locations: [0, 0.62, 1])
        if let fade {
            ctx.drawRadialGradient(fade, startCenter: CGPoint(x: 2048, y: 1024), startRadius: 0,
                                   endCenter: CGPoint(x: 2048, y: 1024), endRadius: 1800,
                                   options: [.drawsAfterEndLocation])
        }
        if let cg = ctx.makeImage() {
            return UIImage(cgImage: cg, scale: 1, orientation: .up)
        }
        return UIImage(cgImage: tile, scale: 1, orientation: .up)
    }
}

/// A static subtree wrapper: SwiftUI skips re-evaluating the content
/// while the key is unchanged. The canvas body re-evaluates on every
/// camera-animation frame (zoomScale changes), and diffing ~500
/// static views per frame in the simulator's software renderer
/// stretched preset animations to seconds and failed the render
/// gates (CI 48737659745 / 48742729132). Layers wrapped here are
/// verified input-free (static geometry + art) or keyed on the one
/// input they read.
struct KeyedStaticLayer<Key: Equatable, Content: View>: View, Equatable {
    let key: Key
    let content: Content
    init(key: Key, @ViewBuilder content: () -> Content) {
        self.key = key
        self.content = content()
    }
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.key == rhs.key }
    var body: some View { content }
}

/// A pending City-tab action, set by the World Map tab's bottom bar
/// and consumed once by CityView (MAP-SPEC §5: the world map and the
/// kingdom are two views of one game — the bar works on both).
enum CityAction: Equatable {
    case none, train, research, build, alliance
}

/// The §5.4 eight-action bottom bar (round 4): City, World, Build,
/// Train, March, Wardens, Alliance, Quests — the same bar on the
/// City and World Map tabs (MAP-SPEC §5: the bar works on both).
/// Research is NOT one of the eight (review §5.4): it is reachable by
/// Academy selection and Build detail. Build reads "Done" while build
/// mode is on. March is disabled, with a reason, when no den is left
/// to march on.
/// Round 4: a slim floating PILL, icon+label (slice 11), centred — not a
/// full-width labelled bar. The labels live on as accessibility
/// labels (the GameFlow journey taps a "Train" button by label, CI
/// run 48290609287, and every bar button keeps its id), so the bar
/// is still fully reachable and testable. The concept has no bottom
/// bar at all; the pill is the compromise that keeps all eight
/// actions one tap away without eating the map.
struct BottomActionBar: View {
    var buildMode: Bool = false
    var marchAvailable: Bool = true
    /// Kingdom slice 1 (trimmed per other-guys r2): amber idle
    /// badges on EXISTING bar icons — no new permanent chrome
    /// (City already ~33% vs concept 5.9%; the left-edge slot
    /// column is deferred; the queue pill landed in slice 6).
    /// Keys are QueueSlots.Kind rawValues. Research has no bar
    /// icon, so its badge rides the City icon (the Academy is
    /// in the city).
    var idleBadges: Set<String> = []
    var onCity: () -> Void = {}
    var onWorld: () -> Void = {}
    var onBuild: () -> Void = {}
    var onTrain: () -> Void = {}
    var onMarch: () -> Void = {}
    var onWardens: () -> Void = {}
    var onAlliance: () -> Void = {}
    var onQuests: () -> Void = {}

    var body: some View {
        let theme = ThemePack.active
        HStack(spacing: 4) { // slice14: mock separate cards, gaps between (r15: 482pt total)
            barButton(theme, icon: "crown.fill", label: "City",
                      id: "city-bar-city", card: "8A5A12", badge: idleBadges.contains("research") ? "research" : nil,
                      action: onCity)
            barButton(theme, icon: "map.fill", label: "World",
                      id: "city-bar-world", card: "4E7A3A", action: onWorld)
            barButton(theme, icon: "hammer.fill", label: buildMode ? "Done" : "Build",
                      id: "city-bar-build", card: "54687A", badge: idleBadges.contains("build") ? "build" : nil,
                      action: onBuild)
            barButton(theme, icon: "shield.fill", label: "Train",
                      id: "city-bar-train", card: "A34E4E", badge: idleBadges.contains("train") ? "train" : nil,
                      action: onTrain)
            barButton(theme, icon: "flag.fill", label: "March",
                      id: "city-bar-march", card: "3E6FA3", enabled: marchAvailable, action: onMarch)
            barButton(theme, icon: "sparkles", label: "Wardens",
                      id: "city-bar-wardens", card: "356B6B", action: onWardens)
            barButton(theme, icon: "person.3.fill", label: "Alliance",
                      id: "city-bar-alliance", card: "7A4E9E", action: onAlliance)
            barButton(theme, icon: "scroll.fill", label: "Quests",
                      id: "city-bar-quests", card: "54687A", action: onQuests)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        // Slice 14: mock bottom actions are separate wide
        // coloured cards with gaps, not one capsule. Eight
        // destinations stay (mock shows five); each is a card.
        .frame(height: 52)
        .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
    }

    private func barButton(_ theme: ThemePack, icon: String, label: String, id: String,
                           card: String = "3E6FA3",
                           accessibilityLabel: String? = nil, enabled: Bool = true,
                           badge: String? = nil,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 1) {
                Image(systemName: icon).font(.caption).bold().foregroundColor(.white)
                Text(label.uppercased()).font(.caption2).bold().minimumScaleFactor(0.6) // r16 floor 6.6pt.foregroundColor(.white) // slice15 WARDENS/ALLIANCE fit
                    .lineLimit(1)
            }
                .frame(width: 56, height: 48)
                .background(Color(hex: card).opacity(0.92)) // r15: no double-dim
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(theme.gold.opacity(0.5), lineWidth: 1))
                .cornerRadius(10)
                .opacity(enabled ? 1 : 0.45)
                .overlay(alignment: .topTrailing) {
                    if let badge {
                        Circle().fill(Color.orange)
                            .frame(width: 10, height: 10)
                            .overlay(Circle().stroke(Color.white.opacity(0.85), lineWidth: 1.5))
                            .offset(x: -4, y: 4)
                            .accessibilityElement(children: .ignore)
                            .accessibilityIdentifier("city-bar-badge-\(badge)")
                            .accessibilityLabel("\(badge.capitalized) queue idle")
                    }
                }
        }
        .accessibilityIdentifier(id)
        .accessibilityLabel(accessibilityLabel ?? label)
        .disabled(!enabled)
    }
}

/// Fixed world geometry (points). The mock is 1920x1080 landscape;
/// the map keeps that frame so the mock and the running screen agree.
/// The camera tilt is a projection, not a view transform, so hit
/// testing, scrolling and the depth sort all see the same coordinates
/// the eye does.
/// 2:1 isometric world geometry (review §3.3). The world is a grid of
/// logical cells in (u,v); the ground plane projects to a diamond:
///   P(u,v) = (32*(u-v) + 4096, 16*(u+v))
/// At zoom 1.0 a ground tile is 64x32 projected points. The world is
/// 128x128 cells (review: "at least 128x128"), so the projected canvas
/// is 8192x4096. All world positions are cell coordinates; `project`
/// turns them into canvas points. The inverse is `unproject`.
enum WorldMapGeometry {
    /// World extent, in logical cells per side.
    static let cells: CGFloat = 128
    /// Projected tile size at zoom 1.0 (2:1 isometric, 64x32).
    static let tileW: CGFloat = 64
    static let tileH: CGFloat = 32
    /// X offset so the diamond's west corner sits at x=0.
    static let xOffset: CGFloat = 4096

    /// Projected canvas width (the diamond spans u-v in (-128,128)).
    static let width: CGFloat = 8192
    /// Projected canvas height (u+v in [0,256)).
    static var projectedHeight: CGFloat { 4096 }

    /// Project a cell coordinate (u,v) onto the isometric canvas.
    static func project(_ p: CGPoint) -> CGPoint {
        CGPoint(x: 32 * (p.x - p.y) + xOffset, y: 16 * (p.x + p.y))
    }

    /// Inverse of `project`: a canvas point back to cell coordinates.
    /// DistrictGrid.unproject is the single source of truth (the
    /// pure pick in Commit E uses the same math offline).
    static func unproject(_ p: CGPoint) -> CGPoint {
        let c = DistrictGrid.unproject(canvasPoint: (Double(p.x), Double(p.y)))
        return CGPoint(x: c.x, y: c.y)
    }

    /// Projected bounding box of a cell rect (its four corners).
    static func projectedRect(for cellRect: CGRect) -> CGRect {
        let corners = [
            project(CGPoint(x: cellRect.minX, y: cellRect.minY)),
            project(CGPoint(x: cellRect.maxX, y: cellRect.minY)),
            project(CGPoint(x: cellRect.maxX, y: cellRect.maxY)),
            project(CGPoint(x: cellRect.minX, y: cellRect.maxY)),
        ]
        let xs = corners.map(\.x), ys = corners.map(\.y)
        return CGRect(x: xs.min()!, y: ys.min()!,
                      width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }

    /// 0 Capital district — 16x16 cells centred on the world (64,64).
    /// Region rects alias TerrainField (the single source of truth,
    /// Codex v2 Priority 3) so the render field and the picking
    /// geometry can never drift apart.
    static let capital = CGRect(x: TerrainField.capital.x, y: TerrainField.capital.y, width: TerrainField.capital.w, height: TerrainField.capital.h)
    /// 1 Near wilds — north of the capital (resource nodes, gathering).
    static let nearWilds = CGRect(x: TerrainField.nearWilds.x, y: TerrainField.nearWilds.y, width: TerrainField.nearWilds.w, height: TerrainField.nearWilds.h)
    /// 2 Frost dens — the PvE march targets (live nodes from the sim).
    static let frostDens = CGRect(x: TerrainField.frostDens.x, y: TerrainField.frostDens.y, width: TerrainField.frostDens.w, height: TerrainField.frostDens.h)

    /// Den node position in world cells for a grid point (review §6(i)):
    /// the offline grid is 24 cells, online 64 with a map origin offset.
    /// Static so the map view can compute the same focus target as the
    /// canvas anchor — one source of truth for where the dens are.
    static func densPoint(gridX: Int, gridY: Int, grid: Int, originX: Int, originY: Int) -> CGPoint {
        let nx = CGFloat(gridX - originX) / CGFloat(max(1, grid - 1))
        let ny = CGFloat(gridY - originY) / CGFloat(max(1, grid - 1))
        let r = frostDens
        return CGPoint(x: r.minX + 2 + nx * (r.width - 4), y: r.minY + 2 + ny * (r.height - 4))
    }

    /// 3 Alliance territory — locked until Alliance (Package B).
    static let alliance = CGRect(x: TerrainField.alliance.x, y: TerrainField.alliance.y, width: TerrainField.alliance.w, height: TerrainField.alliance.h)
    /// 4 Frostfront expedition — locked until the near wilds are cleared.
    static let frostfront = CGRect(x: TerrainField.frostfront.x, y: TerrainField.frostfront.y, width: TerrainField.frostfront.w, height: TerrainField.frostfront.h)
    /// 5 Thaw War / KvK — endgame, locked.
    static let thawWar = CGRect(x: TerrainField.thawWar.x, y: TerrainField.thawWar.y, width: TerrainField.thawWar.w, height: TerrainField.thawWar.h)
    /// The river runs as a diagonal band (u+v in [200,204)) across the
    /// lower wilds; this is its projected bounding box, for the life
    /// layer's shimmer. P.x in [2304,5888], P.y in [3200,3264].
    static let riverBand = CGRect(x: 2304, y: 3200, width: 3584, height: 64)
    /// Frozen pond, in the southeast wilds (cell 100,100).
    static var pondCell: CGPoint { CGPoint(x: 100, y: 100) }
    /// Capital east gate (the district's east edge midpoint, cell
    /// 72,64) — CLOSED since round 4: the stone wall runs
    /// continuously there and marches/patrols leave by the south
    /// gate (see densApproachCells). Kept as the geometric east
    /// midpoint for the wall ring.
    static var capitalGateCell: CGPoint { CGPoint(x: 72, y: 64) }
    /// Capital south gate (the district's south corner, cell 64,72).
    static var capitalSouthGateCell: CGPoint { CGPoint(x: 64, y: 72) }
    /// Projected points for the gates (callers that need canvas points).
    static var capitalGate: CGPoint { project(capitalGateCell) }
    static var capitalSouthGate: CGPoint { project(capitalSouthGateCell) }

    /// Where a building stands, in CELL coordinates (project it to
    /// draw): the footprint's centre shifted half a cell toward the
    /// front (south) corner, so the block rises out of its plot with
    /// ground contact. DistrictGrid.groundCell is the single source
    /// of truth — the old slot lattice is gone (Claude A2.7).
    static func groundPoint(cell: CGPoint, footprint: CGSize) -> CGPoint {
        let g = DistrictGrid.groundCell(cell: (Double(cell.x), Double(cell.y)),
                                        footprint: (Double(footprint.width), Double(footprint.height)))
        return CGPoint(x: g.x, y: g.y)
    }

    /// Ground point for a building view (cell + footprint).
    static func groundPoint(for b: BuildingView) -> CGPoint {
        groundPoint(cell: b.cell, footprint: b.footprint)
    }

    /// Display size of a building block: the Citadel is multi-tile,
    /// and every building grows a little with each level — upgrades
    /// are visible, not just a number (MAP-SPEC §3). The sprite is
    /// drawn at this size, its bottom at the ground point.
    /// Slice 7 density: 76/130 read sparse inside the 16-cell wall
    /// (district mostly empty grass in captures); 118/196 keeps
    /// the mock hierarchy (~1.66x, slice 11) and fills the plots. Existing
    /// reviewed in-game sprites only — no unreviewed capitals.
    static func displaySize(type: BuildingKey, level: Int) -> CGFloat {
        let base: CGFloat = type == .citadel ? 196 : 118
        return base * (1 + 0.05 * CGFloat(max(0, level - 1)))
    }
}

/// Scene/render receipt (Codex v2 Priority 2): the app-side proof
/// that the world actually rendered for the CURRENT camera target —
/// not an accessibility poll. The canvas writes draw facts into it
/// (terrain chunks drawn, required entity bounds); the parent tab's
/// timer evaluates readiness and publishes it. A capture gate waits
/// on this receipt, then on hittable entities with stable frames.
///
/// The note* methods write plain vars only (never @Published) so
/// they are safe to call from the Canvas draw closure and from view
/// body evaluation; only evaluate() touches the published `ready`,
/// and it re-dispatches to the main thread when called off-main.
final class SceneReceipt: ObservableObject {
    enum Mode: String { case city, world, dens, custom }

    /// Published readiness: true only after the required content is
    /// present, the target bounds intersect the unobstructed map area,
    /// and two completed stable evaluation cycles used the same
    /// target/snapshot.
    @Published private(set) var ready = false
    @Published private(set) var generation = 0

    private(set) var mode: Mode = .city
    private(set) var terrainDrawnRevision = -1
    private(set) var chunkIDs: [String] = []
    private(set) var entityBounds: [String: CGRect] = [:]
    private(set) var assetsLoaded = false
    private(set) var cameraCenter = CGPoint(x: 4096, y: 2048)
    private(set) var cameraZoom: CGFloat = 0.65
    private(set) var viewport = CGRect.zero
    private var stableCycles = 0
    private var lastKey = ""

    /// A content revision for the world (buildings + nodes + marches)
    /// — the canvas and the parent compute the same value from the
    /// same GameState, so the receipt can tell a stale draw from a
    /// current one.
    /// Main-actor: GameState's snapshot/nodes/marches are @Published
    /// on the main actor (CI run 48434868273: four "main
    /// actor-isolated property" errors from the nonisolated static).
    @MainActor static func contentHash(for game: GameState) -> Int {
        var h = 0
        for b in game.snapshot?.buildings ?? [] { h = h &* 31 &+ b.level &+ Int(b.cell.x) &+ Int(b.cell.y) }
        h = h &* 31 &+ game.nodes.count
        h = h &* 31 &+ game.nodes.filter { $0.defeated }.count
        h = h &* 31 &+ game.marches.count
        return h
    }

    /// The parent calls this on every camera move (preset, pinch end,
    /// drag end): a new generation resets readiness.
    func noteCamera(center: CGPoint, zoom: CGFloat, viewport: CGRect, mode: Mode) {
        generation += 1
        cameraCenter = center; cameraZoom = zoom; self.viewport = viewport
        self.mode = mode
        stableCycles = 0
        if ready { ready = false }
    }

    func noteTerrainDrawn(chunkIDs: [String], revision: Int, assetsLoaded: Bool) {
        self.chunkIDs = chunkIDs; terrainDrawnRevision = revision; self.assetsLoaded = assetsLoaded
    }

    func noteEntities(_ bounds: [String: CGRect]) { entityBounds = bounds }

    /// Unobstructed map area, screen coords (round 4): the viewport
    /// minus the floating HUD — the slim top band (48) + the quest
    /// chip row (~40) above, the floating bottom bar (48+8) below,
    /// and the right +/- column (60). The old 56pt top inset was
    /// the letterboxed band's chrome; the full-bleed HUD sits
    /// higher and the map must be clear of it.
    var unobstructed: CGRect {
        viewport.inset(by: UIEdgeInsets(top: 96, left: 0, bottom: 56, right: 60))
    }

    /// Screen rect for a canvas-space bounds rect at the current camera.
    func screenRect(for canvasRect: CGRect) -> CGRect {
        let o = MapCamera.offset(center: (Double(cameraCenter.x), Double(cameraCenter.y)), zoom: Double(cameraZoom),
                                 viewport: (Double(viewport.width), Double(viewport.height)))
        return CGRect(x: Double(canvasRect.minX) * Double(cameraZoom) + o.x,
                      y: Double(canvasRect.minY) * Double(cameraZoom) + o.y,
                      width: Double(canvasRect.width) * Double(cameraZoom),
                      height: Double(canvasRect.height) * Double(cameraZoom))
    }

    /// Required entity ids for the current mode. City needs the actual
    /// Citadel AND a neighboring structure on terrain; Dens needs the
    /// focused den cluster plus a marker and a reachable route; World
    /// needs the district plus a wilds marker in context.
    var requiredIDs: [String] {
        switch mode {
        case .city: return ["citadel", "neighbor", "district"]
        case .world: return ["district", "wilds-marker"]
        case .dens: return ["dens", "dens-marker", "dens-route"]
        case .custom: return []
        }
    }

    /// The ids evaluate() actually demands. A fresh city has only the
    /// Citadel — there is no neighbor to prove, so the City receipt
    /// cannot demand one or it can never become ready (CI 48489847671:
    /// GameFlow's fresh realm has exactly one building, so
    /// entityBounds never contains "neighbor" and the scene gate
    /// timed out). When a neighbor exists the canvas reports it, and
    /// then it IS required — the gate is only relaxed when there is
    /// genuinely nothing to show.
    private var effectiveRequiredIDs: [String] {
        var ids = requiredIDs
        if mode == .city && entityBounds["neighbor"] == nil {
            ids.removeAll { $0 == "neighbor" }
        }
        return ids
    }

    /// One evaluation cycle (called by the parent's 0.25s timer):
    /// ready only after two consecutive cycles with the same key
    /// (generation + content hash + terrain revision) and all required
    /// entities intersecting the unobstructed area. The 2s scene-ready
    /// budget (addendum §6(i)) is the timer's 0.5s for two cycles plus
    /// the canvas redraw — far inside it when the scene is healthy.
    func evaluate(contentHash: Int) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { self.evaluate(contentHash: contentHash) }
            return
        }
        let key = "\(generation)-\(contentHash)-\(terrainDrawnRevision)"
        guard assetsLoaded, terrainDrawnRevision == contentHash else {
            stableCycles = 0
            if ready { ready = false }
            return
        }
        let unob = unobstructed
        let ok = effectiveRequiredIDs.allSatisfy { id in
            guard let b = entityBounds[id] else { return false }
            return screenRect(for: b).intersects(unob)
        }
        guard ok else {
            stableCycles = 0
            if ready { ready = false }
            return
        }
        if key == lastKey { stableCycles += 1 } else { stableCycles = 1; lastKey = key }
        let newReady = stableCycles >= 2
        if newReady != ready { ready = newReady }
    }

    /// Diagnostics for a timed-out gate (v2: report centre/zoom,
    /// viewport/exclusions, target generation, chunk counts, asset
    /// failures, snapshot id, entity bounds, culling status).
    var diagnostics: String {
        "gen=\(generation) mode=\(mode.rawValue) zoom=\(String(format: "%.2f", cameraZoom)) " +
        "center=(\(Int(cameraCenter.x)),\(Int(cameraCenter.y))) viewport=\(viewport) " +
        "terrainRev=\(terrainDrawnRevision) assets=\(assetsLoaded) " +
        "chunks=\(chunkIDs.count) entities=\(entityBounds.keys.sorted())"
    }
}

/// The world map canvas: terrain, regions, city district, nodes,
/// The terrain detail Canvas as its own view (see WorldMapCanvas
/// terrainLayer): its only inputs are the values the detail actually
/// depends on, so camera-animation frames (zoomScale/cameraCenter
/// changing every frame) do not re-invoke the draw closure. The dots
/// branch takes a precomputed Bool, not the zoom — it flips once when
/// the animation crosses 0.45 instead of redrawing every frame.
struct TerrainDetailCanvas: View {
    var visibleWorldRect: CGRect
    var showDots: Bool
    var debugGrid: Bool
    var receipt: SceneReceipt?
    var contentRevision: Int
    var assetsLoaded: Bool

    var body: some View {
        Canvas { context, _ in
            // Terrain detail, culled to the settled visible rect + a
            // one-chunk prefetch ring.
            let drawnChunks = drawTerrainDetail(&context)
            // Debug grid overlay only (launch arg --debug-grid).
            if debugGrid { drawDebugGrid(&context) }
            // Scene receipt: which chunks were drawn, for this content.
            receipt?.noteTerrainDrawn(chunkIDs: drawnChunks, revision: contentRevision,
                                      assetsLoaded: assetsLoaded)
        }
        .frame(width: WorldMapGeometry.width, height: WorldMapGeometry.projectedHeight)
    }

    private func drawTerrainDetail(_ context: inout GraphicsContext) -> [String] {
        let chunks = TerrainField.chunksIntersecting(canvasRect: (
            x: Double(visibleWorldRect.minX), y: Double(visibleWorldRect.minY),
            width: Double(visibleWorldRect.width), height: Double(visibleWorldRect.height)))
        for id in chunks {
            let parts = id.dropFirst().split(separator: "-")
            guard parts.count == 2, let cx = Int(parts[0]), let cy = Int(parts[1]) else { continue }
            // Tier A ground texture (Codex+Claude world-zoom lane):
            // ~80 small Canvas marks per 16x16 chunk in four
            // families, all deterministic hashes of the chunk — zero
            // new views. The old 2 broad wobbled ellipses/chunk are
            // gone: two big soft patches per chunk is what made the
            // field read as flat painted paper (a 200x200 patch
            // measured 63 unique colours vs the concept's 17,189).
            // Family by index: 0-35 grass tufts, 36-51 flower
            // specks, 52-69 dirt/wear patches, 70-79 rock stipple.
            // Marks batch into compound paths by (colour, opacity
            // step): one fill per batch instead of 80 fills per
            // chunk. Same marks, same places — the CI simulator
            // rasterises in software and per-mark fills taxed every
            // camera settle (suite 25m -> 35m, march test flaked).
            var batches: [String: Path] = [:]
            var batchPaint: [String: Color] = [:]
            for i in 0..<80 {
                let hx = TerrainField.variationHash(cx, cy, 300 + i * 3)
                let hy = TerrainField.variationHash(cx, cy, 301 + i * 3)
                let hv = TerrainField.variationHash(cx, cy, 302 + i * 3)
                let cell = CGPoint(x: CGFloat(cx * 16) + CGFloat(hx * 16),
                                   y: CGFloat(cy * 16) + CGFloat(hy * 16))
                let biome = TerrainField.biomeAt(u: Int(cell.x), v: Int(cell.y))
                let frost = (biome == .ice || biome == .snow)
                let (w, h, color, opacity): (CGFloat, CGFloat, String, Double) = {
                    switch i {
                    case 0..<36: // grass tuft: 3x2, dark/light green
                        return (3, 2, frost ? "C9D8E8" : (hv < 0.5 ? "5E6E46" : "7A8F57"),
                                0.22 + 0.12 * hv)
                    case 36..<52: // flower speck: 2x2, pale gold
                        return (2, 2, frost ? "FFFFFF" : (hv < 0.5 ? "D9C45A" : "E8E0A0"),
                                0.35 + 0.15 * hv)
                    case 52..<70: // dirt/wear patch: 10-22 x 6-12
                        return (10 + CGFloat(hv * 12), 6 + CGFloat(hv * 6),
                                frost ? "B9C9DB" : (hv < 0.5 ? "A97E52" : "8A6F45"),
                                0.10 + 0.08 * hv)
                    default: // rock stipple: 4-8 x 3-5, cool grey
                        return (4 + CGFloat(hv * 4), 3 + CGFloat(hv * 2),
                                hv < 0.5 ? "9AA09A" : "6F7570",
                                0.20 + 0.10 * hv)
                    }
                }()
                let p = WorldMapGeometry.project(cell)
                let step = (opacity / 0.04).rounded() * 0.04
                let key = "\(color)-\(step)"
                batches[key, default: Path()].addEllipse(
                    in: CGRect(x: p.x - w / 2, y: p.y - h / 2, width: w, height: h))
                batchPaint[key] = Color(hex: color).opacity(step)
            }
            if showDots {
                for k in 0..<6 {
                    let hx = TerrainField.variationHash(cx, cy, 100 + k)
                    let hy = TerrainField.variationHash(cx, cy, 120 + k)
                    let cell = CGPoint(x: CGFloat(cx * 16) + CGFloat(hx * 16),
                                       y: CGFloat(cy * 16) + CGFloat(hy * 16))
                    let p = WorldMapGeometry.project(cell)
                    let dotColor: String = {
                        switch TerrainField.biomeAt(u: Int(cell.x), v: Int(cell.y)) {
                        case .earth: return "6B4E36"
                        case .grass: return "5E6E46"
                        case .ice: return "FFFFFF"
                        case .snow: return "B9C9DB"
                        }
                    }()
                    let key = "\(dotColor)-0.5"
                    batches[key, default: Path()].addEllipse(
                        in: CGRect(x: p.x - 2, y: p.y - 1, width: 4, height: 2))
                    batchPaint[key] = Color(hex: dotColor).opacity(0.5)
                }
            }
            for (key, path) in batches {
                if let paint = batchPaint[key] {
                    context.fill(path, with: .color(paint))
                }
            }
        }
        return chunks
    }

    /// Debug grid overlay (launch arg --debug-grid): diamond outlines
    /// for the visible cells only. Never in normal play.
    private func drawDebugGrid(_ context: inout GraphicsContext) {
        let corners = [
            WorldMapGeometry.unproject(CGPoint(x: visibleWorldRect.minX, y: visibleWorldRect.minY)),
            WorldMapGeometry.unproject(CGPoint(x: visibleWorldRect.maxX, y: visibleWorldRect.minY)),
            WorldMapGeometry.unproject(CGPoint(x: visibleWorldRect.maxX, y: visibleWorldRect.maxY)),
            WorldMapGeometry.unproject(CGPoint(x: visibleWorldRect.minX, y: visibleWorldRect.maxY)),
        ]
        let us = corners.map(\.x), vs = corners.map(\.y)
        let u0 = max(0, Int(us.min()!.rounded(.down))), u1 = min(127, Int(us.max()!.rounded(.up)))
        let v0 = max(0, Int(vs.min()!.rounded(.down))), v1 = min(127, Int(vs.max()!.rounded(.up)))
        guard u0 <= u1, v0 <= v1 else { return }
        for v in v0...v1 {
            for u in u0...u1 {
                let top = WorldMapGeometry.project(CGPoint(x: CGFloat(u), y: CGFloat(v)))
                var diamond = Path()
                diamond.move(to: top)
                diamond.addLine(to: CGPoint(x: top.x + 32, y: top.y + 16))
                diamond.addLine(to: CGPoint(x: top.x, y: top.y + 32))
                diamond.addLine(to: CGPoint(x: top.x - 32, y: top.y + 16))
                diamond.closeSubpath()
                context.stroke(diamond, with: .color(.white.opacity(0.35)), lineWidth: 1)
            }
        }
    }
}

/// roads, scatter and the animated life layer. Rendered at world
/// size on the tilted plane; the parent (CityView / MapView) scales
/// it for the camera.
struct WorldMapCanvas: View {
    @EnvironmentObject var game: GameState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var selectedNode: NodeView?
    /// Tap the district to open the City tab (World Map tab only).
    var onOpenCity: () -> Void = {}
    /// Tap a building to select it — contextual info, only after
    /// selection (City tab only). When nil the district is one button.
    var onSelectBuilding: ((BuildingView) -> Void)? = nil
    /// Tap an empty cell in build mode (City tab only).
    var onSelectCell: ((CGPoint) -> Void)? = nil
    /// Camera scale, for level of detail (fine detail hides zoomed out).
    var zoomScale: CGFloat = 1
    /// Camera centre (canvas coords), for marker selection + the receipt.
    var cameraCenter: CGPoint = CGPoint(x: 4096, y: 2048)
    /// Focus node ids for the Frost Dens receipt (the cluster the
    /// camera is centred on); empty = all undefeated nodes.
    var focusNodeIDs: Set<String> = []
    /// The settled visible world rect (canvas coords, quantized to
    /// chunk boundaries + a one-chunk prefetch ring) — terrain detail
    /// is culled to this rect. Updated by the parent when the camera
    /// settles; the live transform applies immediately regardless.
    var visibleWorldRect: CGRect = CGRect(x: 0, y: 0, width: 8192, height: 4096)
    /// The scene receipt (v2 Priority 2): the canvas writes draw facts
    /// here; nil in previews / non-test use.
    var receipt: SceneReceipt? = nil
    /// Debug grid overlay (launch arg --debug-grid): diamond outlines
    /// only as a developer overlay, never in normal play.
    var debugGrid: Bool = false
    /// Build mode: the plot grid shows, and only then.
    var buildMode: Bool = false

    /// Fine detail (pebbles, grass tufts) only reads up close.
    private var showDetail: Bool { zoomScale >= 0.45 }

    /// Terrain stipple dots have their OWN gate, decoupled from
    /// showDetail (world-zoom lane): the dots are the ground's fine
    /// grain and must read at World zoom (0.36), where showDetail is
    /// off. Life layer 30fps gate is past City preset (slice12).
    private var showTerrainDots: Bool { zoomScale >= 0.28 }

    /// Static terrain accents (grass scatter props) have their own
    /// gate for the same reason: grass is hidden while zoomScale <
    /// 0.45, so at World zoom (0.36) the field reads bare. Selected
    /// accents draw through this gate instead of showDetail.
    private var showTerrainAccents: Bool { zoomScale >= 0.28 }

    /// The world content revision (same value the parent computes from
    /// the same GameState) — the receipt's staleness check.
    private var contentRevision: Int { SceneReceipt.contentHash(for: game) }

    /// The required building sprites actually resolve — a broken
    /// catalog must fail the scene receipt, not silently fall back.
    private var requiredAssetsLoaded: Bool {
        districtBuildings.allSatisfy { b in
            ThemePack.active.buildingSprite(b.type, level: b.level)
                .flatMap { UIImage(named: $0) } != nil
        }
    }

    /// Buildings in the district, from the live snapshot (8 in the
    /// acceptance realm). Falls back to the 8 types at Lv 1 so the map
    /// still draws before a snapshot exists — same spread cells as
    /// the acceptance seed (Claude A2.7).
    private var districtBuildings: [BuildingView] {
        if let snap = game.snapshot, !snap.buildings.isEmpty { return snap.buildings }
        let fallbackCells: [BuildingKey: CGPoint] = [
            .citadel: CGPoint(x: 62, y: 62), .farm: CGPoint(x: 57, y: 61),
            .lumber: CGPoint(x: 61, y: 57), .quarry: CGPoint(x: 68, y: 56),
            .goldmint: CGPoint(x: 56, y: 68), .barracks: CGPoint(x: 62, y: 68),
            .academy: CGPoint(x: 68, y: 68), .walls: CGPoint(x: 68, y: 62),
        ]
        return BuildingKey.allCases.filter { $0 != .watchtower }.map { key in
            let fp = ThemePack.active.footprint(key)
            return BuildingView(id: "fallback-\(key.rawValue)", type: key, level: 1,
                                cell: fallbackCells[key] ?? CGPoint(x: 56, y: 56),
                                footprint: CGSize(width: fp.w, height: fp.h),
                                state: "active", endsAt: nil)
        }
    }

    /// Where a frost-den node (grid x/y) sits inside the dens region,
    /// in CELL coordinates (the layer projects it). Offline the wilds
    /// are 24x24; online the fetched bbox is 64x64.
    func densPoint(gridX: Int, gridY: Int) -> CGPoint {
        let grid = game.mode == .offline ? 24 : 64
        let ox = game.mode == .offline ? 0 : game.mapOriginX
        let oy = game.mode == .offline ? 0 : game.mapOriginY
        return WorldMapGeometry.densPoint(gridX: gridX, gridY: gridY, grid: grid, originX: ox, originY: oy)
    }

    private var undefeatedNodes: [NodeView] { game.nodes.filter { !$0.defeated } }

    /// Slice 12: 30fps only well past City preset (0.548) — slice11
    /// crossed old 0.45 gate, default screen ran 30fps, retention
    /// lost city-hud captures. City stays 6fps; pinch-in gets 30.
    private var lifeInterval: Double? {
        let vp = receipt?.viewport ?? CGRect(x: 0, y: 0, width: 844, height: 390)
        if zoomScale >= max(0.62, WorldCamera.cityZoom(viewportWidth: Double(vp.width), viewportHeight: Double(vp.height)) * 1.13) { return 1 / 30 }
        if zoomScale >= 0.25 { return 1 / 6 }
        return nil
    }

    /// Ground points (projected) for the life layer, keyed by building.
    private func groundPoint(for type: BuildingKey) -> CGPoint? {
        guard let b = districtBuildings.first(where: { $0.type == type }) else { return nil }
        return WorldMapGeometry.project(WorldMapGeometry.groundPoint(for: b))
    }

    private var constructionPoint: CGPoint? {
        guard let b = districtBuildings.first(where: { $0.state == "building" }) else { return nil }
        return WorldMapGeometry.project(WorldMapGeometry.groundPoint(for: b))
    }

    // MARK: - Timer chips + completion glow (kingdom slice 1)

    /// One floating countdown: anchored at a building's roof apex,
    /// counter-scaled so it reads at the same screen size at City
    /// and World zoom, gated with the terrain dots (below 0.28 the
    /// district is context, not a dashboard).
    private struct TimerChip: Identifiable {
        let id: String
        let apex: CGPoint
        let startsAt: Date?
        let endsAt: Date
        let icon: String
    }

    private var timerChips: [TimerChip] {
        guard zoomScale >= 0.28 else { return [] }
        var chips: [TimerChip] = []
        // Build queues ride on their building's endsAt.
        for b in districtBuildings where b.state == "building" {
            guard let endsAt = b.endsAt else { continue }
            let g = WorldMapGeometry.project(WorldMapGeometry.groundPoint(for: b))
            let size = WorldMapGeometry.displaySize(type: b.type, level: b.level)
            chips.append(TimerChip(id: "build-\(b.id)",
                                   apex: roofApexPoint(for: b.type, level: b.level, ground: g, size: size),
                                   // r11 M1: pair start with THIS building's
                                   // queue (refId), never queues.first —
                                   // endsAt fallback only for legacy rows
                                   // without a ref.
                                   startsAt: (game.snapshot?.buildQueues.first { $0.refId == b.id }
                                              ?? game.snapshot?.buildQueues.first { $0.refId == nil && $0.endsAt == endsAt })?.startsAt,
                                   endsAt: endsAt, icon: "hammer.fill"))
        }
        // Training counts down over the Barracks, research over the
        // Academy — the buildings doing the work.
        if let queue = game.snapshot?.trainQueues.min(by: { $0.endsAt < $1.endsAt }),
           let barracks = districtBuildings.first(where: { $0.type == .barracks }) {
            let endsAt = queue.endsAt
            let g = WorldMapGeometry.project(WorldMapGeometry.groundPoint(for: barracks))
            let size = WorldMapGeometry.displaySize(type: .barracks, level: barracks.level)
            chips.append(TimerChip(id: "train",
                                   apex: roofApexPoint(for: .barracks, level: barracks.level, ground: g, size: size),
                                   startsAt: queue.startsAt,
                                   endsAt: endsAt, icon: "shield.fill"))
        }
        if game.mode == .offline, let queue = game.local.state.researchQueue,
           let academy = districtBuildings.first(where: { $0.type == .academy }) {
            let endsAt = queue.endsAt
            let g = WorldMapGeometry.project(WorldMapGeometry.groundPoint(for: academy))
            let size = WorldMapGeometry.displaySize(type: .academy, level: academy.level)
            chips.append(TimerChip(id: "research",
                                   apex: roofApexPoint(for: .academy, level: academy.level, ground: g, size: size),
                                   startsAt: queue.startsAt,
                                   endsAt: endsAt, icon: "book.fill"))
        }
        // Soonest first: if more work ever runs than the cap, the
        // chips that survive are the ones about to land. The queue
        // pill/sheet remains the complete list.
        return chips.sorted { $0.endsAt < $1.endsAt }
    }

    /// Floating timer chips (kingdom slice 1, trimmed per
    /// other-guys r2): ALL chips in ONE Canvas, hard-capped at 4,
    /// driven by one shared 1s TimelineView clock that re-renders
    /// only this layer — never one SwiftUI view per building, and
    /// the scene Canvas sibling is untouched by the tick. Honest
    /// perf note (r3): GameState republishes per tick, so the
    /// parent body re-evaluates anyway; chip cost negligible,
    /// worldObjects signature-cached below.
    private var timerChipsLayer: some View {
        let chips = Array(timerChips.prefix(4))
        let inv = 1 / max(zoomScale, 0.18)
        return TimelineView(.periodic(from: .now, by: 1)) { _ in
            Canvas { ctx, _ in
                // De-collision (r3): chips clustered over the Citadel
                // overlapped each other and the brazier. Stagger any
                // chip whose rect intersects an already-placed one.
                var placed: [CGRect] = []
                for chip in chips {
                    let label = fmtCountdown(to: chip.endsAt)
                    let text = ctx.resolve(
                        Text(label).font(.system(size: 11 * inv, weight: .bold))
                            .foregroundColor(.white))
                    let icon = ctx.resolve(Image(systemName: chip.icon))
                    let tw = text.measure(in: CGSize(width: 200 * inv, height: 40 * inv)).width
                    let iw = 11 * inv
                    let ringD = 17 * inv
                    let padX = 6 * inv, h = 21 * inv
                    let w = padX * 2 + ringD + 4 * inv + tw
                    // Slice 10: pull the chip down onto the roofline
                    // (was 30 screen pt above the apex, so three or
                    // four chips read as a ring around the frame).
                    var rect = CGRect(x: chip.apex.x - w / 2,
                                      y: chip.apex.y - 25 * inv,
                                      width: w, height: h)
                    // Slice12: stagger down as well as up — upward-only
                    // pushed chips behind top chrome at City zoom.
                    rect = Self.placeChip(base: rect, placed: placed, inv: inv)
                    placed.append(rect)
                    let pill = Path(roundedRect: rect, cornerRadius: 8 * inv)
                    ctx.fill(pill, with: .color(Color.black.opacity(0.72)))
                    ctx.stroke(pill, with: .color(ThemePack.active.gold.opacity(0.7)),
                               lineWidth: max(1, inv))
                    // Countdown ring around the queue icon: track +
                    // elapsed arc from 12 o'clock. Progress math is
                    // pure (CountdownRing) and offline-tested; a
                    // missing start draws an empty ring.
                    let ringRect = CGRect(x: rect.minX + padX,
                                          y: rect.midY - ringD / 2,
                                          width: ringD, height: ringD)
                    ctx.stroke(Path(ellipseIn: ringRect),
                               with: .color(Color.white.opacity(0.28)),
                               lineWidth: 2 * inv)
                    let progress = CountdownRing.progress(startsAt: chip.startsAt,
                                                          endsAt: chip.endsAt)
                    if progress > 0 {
                        var arc = Path()
                        arc.addArc(center: CGPoint(x: ringRect.midX, y: ringRect.midY),
                                   radius: ringD / 2,
                                   startAngle: .degrees(-90),
                                   endAngle: .degrees(-90 + 360 * progress),
                                   clockwise: false)
                        ctx.stroke(arc, with: .color(ThemePack.active.gold),
                                   style: StrokeStyle(lineWidth: 2 * inv, lineCap: .round))
                    }
                    ctx.draw(icon, in: CGRect(x: ringRect.midX - iw / 2,
                                              y: rect.midY - iw / 2,
                                              width: iw, height: iw))
                    ctx.draw(text, at: CGPoint(x: rect.minX + padX + ringD + 4 * inv + tw / 2,
                                               y: rect.midY),
                             anchor: .center)
                }
            }
        }
        // Slice 7 (r8 blocker fix): the drawing Canvas must not
        // be a full-canvas AX element above the den nodes (that
        // made every den isHittable=false), but the chips keep
        // their VoiceOver/test contract as small bounded AX
        // elements at each chip's apex.
        .accessibilityHidden(true)
        .overlay(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                // r11 m5: AX anchors follow the Canvas de-collision
                // stagger (same rect math, nominal pill width).
                ForEach(Array(chips.enumerated()), id: \.element.id) { pair in
                    Color.clear
                        .frame(width: 96 * inv, height: 21 * inv)
                        .offset(x: pair.element.apex.x - 48 * inv,
                                y: Self.chipPlacedRects(chips: chips, inv: inv)[pair.offset].minY)
                        .accessibilityElement(children: .ignore)
                        // AX anchors must never block taps on the
                        // queue pill beneath them (GameFlow r11:
                        // Speed up read not-hittable, swipe opened
                        // Quests, journey failed twice).
                        .allowsHitTesting(false)
                        .accessibilityIdentifier("worldmap-timer-\(pair.element.id)")
                        .accessibilityLabel("Finishes in \(fmtCountdown(to: pair.element.endsAt))")
                }
            }
        }
    }

    /// Shared chip placement (r13): Canvas and AX anchors use the
    /// same search — offsets from base, never accumulating; fallback
    /// above all placed so separation is guaranteed.
    private static func placeChip(base: CGRect, placed: [CGRect], inv: CGFloat) -> CGRect {
        for dy in [0, -24, 24, -48, 48, -72, 72] as [CGFloat] {
            var cand = base; cand.origin.y = base.origin.y + dy * inv
            if !placed.contains(where: { $0.intersects(cand.insetBy(dx: -4 * inv, dy: -2 * inv)) }) { return cand }
        }
        var cand = base
        cand.origin.y = (placed.map(\.minY).min() ?? base.minY) - 24 * inv
        return cand
    }
    private static func chipPlacedRects(chips: [TimerChip], inv: CGFloat) -> [CGRect] {
        var placed: [CGRect] = []
        return chips.map { chip in
            let base = CGRect(x: chip.apex.x - 48 * inv, y: chip.apex.y - 25 * inv,
                              width: 96 * inv, height: 21 * inv)
            let rect = placeChip(base: base, placed: placed, inv: inv)
            placed.append(rect); return rect
        }
    }

    /// Gold ring + rising sparkle over a just-completed building
    /// (train → Barracks, research → Academy). Ages out with
    /// GameState.completions; the toast names it.
    @ViewBuilder
    private var completionGlowLayer: some View {
        // Own clock (r3): fade/rise animate, not 1s tick steps.
        // Gated on active completions (r4 D4): an unconditional
        // .animation schedule redrew this layer at 20 Hz forever,
        // including the near-always empty case.
        if !game.completions.isEmpty {
        TimelineView(.animation(minimumInterval: 1 / 20)) { timeline in
        ZStack(alignment: .topLeading) {
            ForEach(game.completions) { done in
                if let b = completionBuilding(for: done) {
                    let g = WorldMapGeometry.project(WorldMapGeometry.groundPoint(for: b))
                    let size = WorldMapGeometry.displaySize(type: b.type, level: b.level)
                    let age = max(0, timeline.date.timeIntervalSince(done.at))
                    let fade = max(0, 1 - age / 12)
                    ZStack(alignment: .topLeading) {
                        Ellipse()
                            .stroke(Color(hex: "E9AD51").opacity(0.9 * fade), lineWidth: 5)
                            .frame(width: size * 0.95, height: size * 0.42)
                            .offset(x: g.x - size * 0.475, y: g.y - size * 0.21)
                        Image(systemName: "sparkles")
                            .font(.system(size: 30)).foregroundColor(Color(hex: "E9AD51").opacity(fade))
                            .offset(x: g.x - 15, y: g.y - size * 0.92 - CGFloat(min(age, 4)) * 3.5)
                    }
                }
            }
        }
        }
        }
    }

    private func completionBuilding(for done: LocalSim.CompletionEvent) -> BuildingView? {
        if let id = done.buildingId {
            return districtBuildings.first { $0.id == id }
        }
        switch done.kind {
        case "train": return districtBuildings.first { $0.type == .barracks }
        case "research": return districtBuildings.first { $0.type == .academy }
        default: return nil
        }
    }

    var body: some View {
        // Decorative subtrees are accessibilityHidden: 340 scatter
        // images + terrain paths + backdrop panels in the AX tree
        // made every XCUITest query re-resolve ~500 elements
        // (testWorldMap stable-frame gate failed, CI 48737659745;
        // suite 25m -> 35m). VoiceOver should hear buildings, dens
        // and HUD, not every bush. Interactive/labelled elements
        // (buildings, den buttons, resource markers, tap diamond,
        // receipt) stay exposed.
        ZStack(alignment: .topLeading) {
            // Mist backdrop INSIDE the canvas (r5 N4): as a
            // .background it painted behind the opaque base-land
            // tiles and could never be seen where terrain covers;
            // as the first child it fills every canvas pixel the
            // terrain field leaves (diamond corners, raster holes)
            // with mist depth instead of flat matte.
            LinearGradient(
                colors: [Color(hex: "66754C"), Color(hex: "7A8F57"),
                         Color(hex: "4A5844"), Color(hex: "2E3B36")],
                startPoint: .top, endPoint: .bottom)
                .frame(width: WorldMapGeometry.width,
                       height: WorldMapGeometry.projectedHeight)
                .accessibilityHidden(true)
            // The terrain field (material, water, roads) as Path views
            // first, then the detail Canvas over it.
            KeyedStaticLayer(key: 0) { terrainFieldLayer }.equatable().accessibilityHidden(true)
            terrainLayer.accessibilityHidden(true)
            // Art wiring (Gap 2): the north-edge backdrop — sky +
            // mountains + clouds — above the terrain, below the
            // objects, so the den outposts sit IN FRONT of the
            // mountains.
            KeyedStaticLayer(key: 0) { northBackdrop }.equatable().accessibilityHidden(true)
            // Round 4: the locked-region wash + outline sits UNDER
            // the world objects (it used to paint black plates OVER
            // the sprites). The region name labels are MapView
            // siblings, not canvas children.
            // Keyed on the locked set so a region unlocking
            // actually clears its wash (r5 per-region filter).
            KeyedStaticLayer(key: lockedStages.map(\.rawValue).sorted().joined(separator: ","))
                { regionLabelsLayer }.equatable().accessibilityHidden(true)
            KeyedStaticLayer(key: 0) { districtBase }.equatable().accessibilityHidden(true)
            worldObjectsLayer
            KeyedStaticLayer(key: 0) { districtFront }.equatable().accessibilityHidden(true)            // Buildings whose footprint intersects the near wall ring
            // (goldmint, farm) render here, after the wall, so the
            // wall does not bisect them — they read as complete
            // objects against the wall's outer face.
            districtFrontObjects
            // Kingdom slice 5: the equipped earned banner flies
            // as pennants along the north wall — the preview in
            // Quests is this same cloth/trim on the real walls.
            equippedBannerPennants
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            // Kingdom slice 3: fog banks veil the locked frontier
            // (over ground and props, under chips/labels — labels
            // are MapView siblings and stay readable), and the
            // world-edge vignette ends the map in mist instead of a
            // hard matte cut. Neither eats taps.
            fogBanksLayer
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            worldEdgeVignette
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            // Kingdom slice 1: floating timer chips over the work
            // itself + completion glow. Above the objects, below
            // the tap diamond; never eat taps.
            timerChipsLayer
                .allowsHitTesting(false)
            completionGlowLayer
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            if buildMode { buildGridLayer }
            // The district anchor sits above the buildings: drawn
            // below them the Citadel sprite covers its centre and it
            // can never be hittable (CI 48454717194). It carries no
            // gesture, so taps still reach the canvas pick.
            districtTapDiamond
            // Animated life sits above the static world and never eats
            // taps: smoke, windmill, saw blade, brazier flame,
            // dust, patrols, marching dots, drifting clouds,
            // river shimmer and pond glint.
            // A static frame proves nothing — this layer is what moves.
            // Zoom gate (Claude A3.1): 30fps up close, 6fps mid-zoom,
            // off when zoomed out — the life layer must not burn
            // frames nobody can see.
            if let interval = lifeInterval {
                TimelineView(.animation(minimumInterval: interval)) { timeline in
                    WorldMapLife(t: timeline.date.timeIntervalSinceReferenceDate,
                                 chimneys: chimneyPoints, windmill: windmillPoint,
                                 brazier: brazierPoint,
                                 dust: constructionPoint, scaffold: constructionPoint,
                                 lumber: groundPoint(for: .lumber),
                                 barracks: groundPoint(for: .barracks), academy: groundPoint(for: .academy),
                                 citadel: groundPoint(for: .citadel),
                                 patrolRoad: patrolRoad, wallPatrol: wallPatrol,
                                 marches: marchDots,
                                 river: riverBand, pond: pondPoint)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            dayTint.accessibilityHidden(true)
        }
        .frame(width: WorldMapGeometry.width, height: WorldMapGeometry.projectedHeight)
        // Overscroll past the canvas edge reads as mist depth,
        // matching the in-canvas backdrop's south fall.
        .background(Color(hex: "2E3B36"))
        // ONE tap for the whole canvas (Claude #3): projection
        // picking, not per-building hit-testing. The location is in
        // the canvas's local 8192x4096 coords, so the pick unprojects
        // it straight to a cell. HUD buttons are siblings above the
        // canvas, so they never trigger this tap. High priority: the
        // parent's drag gesture otherwise swallows the tap before it
        // reaches the canvas (CI 48479468824).
        .highPriorityGesture(SpatialTapGesture().onEnded { value in
            handleCanvasTap(at: value.location)
        })
        // Scene receipt (v2 Priority 2): report the required entity
        // bounds on appear and whenever they change. Plain-var writes
        // only — no publish from the render path.
        .onAppear { receipt?.noteEntities(receiptEntityBounds) }
        .onChange(of: receiptEntityBounds) { _, new in receipt?.noteEntities(new) }
    }

    // MARK: - Scene receipt entities (v2 Priority 2)
    //
    // Bounds of the entities the receipt requires, in canvas
    // coordinates (the receipt converts them to screen space with the
    // current camera). The Citadel + its nearest neighbor are the
    // close-cluster proof for capture B; the focused den cluster +
    // marker + road are the proof for capture C; the district + the
    // nearest wilds marker are the context proof for capture A.

    /// Screen rect for a canvas-space bounds rect at the current camera
    /// (the same transform the receipt uses for its readiness gate).
    private func receiptScreenRect(for canvasRect: CGRect) -> CGRect {
        let vp = receipt?.viewport ?? CGRect(x: 0, y: 0, width: 750, height: 285)
        let o = MapCamera.offset(center: (Double(cameraCenter.x), Double(cameraCenter.y)),
                                 zoom: Double(zoomScale),
                                 viewport: (Double(vp.width), Double(vp.height)))
        return CGRect(x: Double(canvasRect.minX) * Double(zoomScale) + o.x,
                      y: Double(canvasRect.minY) * Double(zoomScale) + o.y,
                      width: Double(canvasRect.width) * Double(zoomScale),
                      height: Double(canvasRect.height) * Double(zoomScale))
    }

    /// The resource node nearest to a canvas point whose marker actually
    /// lands in the unobstructed map area. The receipt requires the
    /// marker to intersect that area — the nearest node can sit under
    /// the march strip / HUD and never count (CI 48452649555: the
    /// wilds-marker was the Farmstead at (72,80), screen y 242–258,
    /// below the unobstructed bottom 233, so world mode never became
    /// ready). Falls back to the nearest node overall when none is in
    /// view, so the receipt still reports a bound and fails honestly.
    private func markerNode(near point: CGPoint) -> (name: String, sprite: BuildingKey, point: CGPoint)? {
        let unob = receipt?.unobstructed ?? .zero
        func markerRect(_ p: CGPoint) -> CGRect {
            let q = WorldMapGeometry.project(p)
            return CGRect(x: q.x - 26, y: q.y - 52, width: 52, height: 52)
        }
        let inView = resourceNodes.filter { receiptScreenRect(for: markerRect($0.point)).intersects(unob) }
        let pool = inView.isEmpty ? resourceNodes : inView
        return pool.min(by: { a, b in
            let pa = WorldMapGeometry.project(a.point), pb = WorldMapGeometry.project(b.point)
            return hypot(pa.x - point.x, pa.y - point.y) < hypot(pb.x - point.x, pb.y - point.y)
        })
    }

    private var receiptEntityBounds: [String: CGRect] {
        var out: [String: CGRect] = [:]
        out["district"] = WorldMapGeometry.projectedRect(for: WorldMapGeometry.capital)
        if let citadel = districtBuildings.first(where: { $0.type == .citadel }) {
            let g = WorldMapGeometry.project(WorldMapGeometry.groundPoint(for: citadel))
            let size = WorldMapGeometry.displaySize(type: .citadel, level: citadel.level)
            out["citadel"] = CGRect(x: g.x - size / 2, y: g.y - size, width: size, height: size)
            let others = districtBuildings.filter { $0.type != .citadel }
            // The neighbor is the nearest other structure whose bounds
            // actually land in the unobstructed map area — the nearest
            // building overall can sit under the top HUD chips and
            // never count (CI 48456720609: the Farm, nearest to the
            // Citadel, is at screen y -16…49 at City zoom, above the
            // unobstructed top 56, so city mode never became ready).
            // Same filter as markerNode(near:), same fallback.
            func neighborBounds(_ b: BuildingView) -> CGRect {
                let ng = WorldMapGeometry.project(WorldMapGeometry.groundPoint(for: b))
                let nsize = WorldMapGeometry.displaySize(type: b.type, level: b.level)
                return CGRect(x: ng.x - nsize / 2, y: ng.y - nsize, width: nsize, height: nsize)
            }
            let unob = receipt?.unobstructed ?? .zero
            let inView = others.filter { receiptScreenRect(for: neighborBounds($0)).intersects(unob) }
            let pool = inView.isEmpty ? others : inView
            if let near = pool.min(by: { a, b in
                let ga = WorldMapGeometry.project(WorldMapGeometry.groundPoint(for: a))
                let gb = WorldMapGeometry.project(WorldMapGeometry.groundPoint(for: b))
                return hypot(ga.x - g.x, ga.y - g.y) < hypot(gb.x - g.x, gb.y - g.y)
            }) {
                out["neighbor"] = neighborBounds(near)
            }
        }
        if let nearest = markerNode(near: cameraCenter) {
            let p = WorldMapGeometry.project(nearest.point)
            out["wilds-marker"] = CGRect(x: p.x - 26, y: p.y - 52, width: 52, height: 52)
        }
        let focusNodes = undefeatedNodes.filter { focusNodeIDs.isEmpty || focusNodeIDs.contains($0.id) }
        let pts = focusNodes.map { WorldMapGeometry.project(densPoint(gridX: $0.x, gridY: $0.y)) }
        if !pts.isEmpty {
            let b = WorldCamera.bounds(of: pts.map { ($0.x, $0.y) }, padding: 60)
            out["dens"] = CGRect(x: b.x, y: b.y, width: b.width, height: b.height)
            let c = CGPoint(x: b.x + b.width / 2, y: b.y + b.height / 2)
            if let near = markerNode(near: c) {
                let p = WorldMapGeometry.project(near.point)
                out["dens-marker"] = CGRect(x: p.x - 26, y: p.y - 52, width: 52, height: 52)
            }
        }
        // The dens route follows the shared approach (round 4):
        // out the south gate, east, then north to the dens.
        let road = Self.densApproachCells
            .map { WorldMapGeometry.project($0) }
        let xs = road.map(\.x), ys = road.map(\.y)
        out["dens-route"] = CGRect(x: xs.min()! - 20, y: ys.min()! - 20,
                                   width: xs.max()! - xs.min()! + 40, height: ys.max()! - ys.min()! + 40)
        return out
    }

    // MARK: - Day tint (subtle seasonal/day-night warmth)

    private var dayTint: some View {
        let hour = Calendar.current.component(.hour, from: Date())
        let dusk = hour >= 17 || hour < 7
        return Color(hex: "E9AD51").opacity(dusk ? 0.10 : 0.04)
            .frame(width: WorldMapGeometry.width, height: WorldMapGeometry.projectedHeight)
            .allowsHitTesting(false)
    }

    // MARK: - Terrain (continuous material field, Codex v2 Priority 3)
    //
    // Henry's redirect (Dec 9): the diamond-per-cell terrain IS the
    // board look he hates — "a flash game with pictures slapped on
    // tiles... as cheap as a chessboard game or a minesweeper game."
    // The ground must read as SEAMLESS ORGANIC LAND in normal play.
    //
    // The old pass drew 16,384 separate diamonds, each stamping the
    // World Pack texture — and the city PNG itself has an isometric
    // diamond pavement grid BAKED IN (Codex v2 P07). No recolor or
    // caching fixes that: the tile image is RETIRED from the live
    // ground (it stays in the catalog and in the StageLab A/B as the
    // "before"). The ground is now one continuous world-coordinate
    // material field: a snow base, broad irregular earth/grass/ice
    // masks with wobbled edges and transition bands, seeded
    // low-frequency variation, and chunk-culled detail. The 128x128
    // grid stays the simulation/picking grid — it no longer draws.
    // Diamond outlines exist only under --debug-grid.

    /// The terrain Canvas now draws ONLY the chunk-culled detail
    /// (subtle variation blobs + fine dots) and the debug grid — and
    /// it is the scene receipt's draw hook. The material field,
    /// river, pond and roads live in `terrainFieldLayer` as SwiftUI
    /// Path views (one normal-sized layer per op): a single
    /// 8192x4096 Canvas did not rasterize its material field at World
    /// zoom (CI 48505294011), while the sprites (normal layers)
    /// rendered at every zoom. The base land tiles cover the whole
    /// world rect, so there is no snow background to show anywhere
    /// inside the canvas.
    /// The terrain detail Canvas, extracted into its own view so its
    /// inputs are only the values the detail actually depends on
    /// (visible rect, dots on/off, debug grid, receipt, revision).
    /// Before the extraction the Canvas closure captured the whole
    /// WorldMapCanvas (via `zoomScale` for the dots branch), so every
    /// camera-animation frame re-invoked the draw closure and redrew
    /// ~128 wobbled ellipses — stretching the 0.6s preset animation to
    /// many seconds on the simulator and failing the worldmap render
    /// gate (district frame never stable, CI 48555637507 and
    /// 48573558882 attempt 1). Now zoomScale changes during the
    /// animation do not invalidate the Canvas: it redraws only when
    /// the dots flip (one crossing of 0.45), the settled rect moves,
    /// or the content revision changes.
    private var terrainLayer: some View {
        TerrainDetailCanvas(visibleWorldRect: visibleWorldRect, showDots: showTerrainDots,
                            debugGrid: debugGrid, receipt: receipt,
                            contentRevision: contentRevision,
                            assetsLoaded: requiredAssetsLoaded)
    }

    /// Render one terrain op as a normal-sized layer: the path is
    /// drawn in a frame of its own bounding box (+ pad), translated
    /// so the box sits at (0,0), then offset back to the box's canvas
    /// position — so the layer is the size of the feature, never the
    /// whole world.
    @ViewBuilder
    private func terrainOpView(_ op: TerrainDrawOp) -> some View {
        let r = op.path.boundingRect.insetBy(dx: -op.pad, dy: -op.pad)
        if r.width > 0, r.height > 0 {
            let shifted = op.path.applying(CGAffineTransform(translationX: -r.minX, y: -r.minY))
            Group {
                switch op.paint {
                case .fill(let color):
                    shifted.fill(color)
                case .stroke(let color, let width, let dash):
                    shifted.stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round,
                                                             lineJoin: .round, dash: dash))
                case .fillGradient(let gradient, let start, let end):
                    shifted.fill(LinearGradient(
                        gradient: gradient,
                        startPoint: UnitPoint(x: (start.x - r.minX) / r.width,
                                              y: (start.y - r.minY) / r.height),
                        endPoint: UnitPoint(x: (end.x - r.minX) / r.width,
                                            y: (end.y - r.minY) / r.height)))
                case .fillRadial(let gradient, let center, let radius):
                    // The view's local space is the same scale as
                    // canvas points (the frame is the padded bounding
                    // box), so a canvas-space radius is a local radius.
                    shifted.fill(RadialGradient(
                        gradient: gradient,
                        center: UnitPoint(x: (center.x - r.minX) / r.width,
                                          y: (center.y - r.minY) / r.height),
                        startRadius: 0, endRadius: radius))
                }
            }
            .frame(width: r.width, height: r.height)
            .offset(x: r.minX, y: r.minY)
        }
    }

    /// The material field + water + roads as Path views (see
    /// TerrainDrawOp): grass and earth across the whole world, the
    /// warm-earth mask around the capital, the ice wash in the far
    /// north, the stone plaza, the river, the frozen ponds and the
    /// road ribbons with bridge decks. Drawn under the district and
    /// the depth-sorted objects, above the snow background. The ops
    /// are deterministic, so they are built once and cached — the
    /// canvas re-evaluates on every camera move and must not rebuild
    /// ~60 wobbled paths per frame.
    private static let cachedMaterialOps: [TerrainDrawOp] = materialFieldOps()
    private static let cachedRiverOps: [TerrainDrawOp] = riverOps()
    private static let cachedPondOps: [TerrainDrawOp] = pondOps()
    private static let cachedRoadOps: [TerrainDrawOp] = roadOps()

    private var terrainFieldLayer: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(Self.cachedMaterialOps.enumerated()), id: \.offset) { _, op in
                terrainOpView(op)
            }
            // Ground grain over the material base, under water and
            // roads (world-zoom lane — see GroundGrain; the radial
            // fade toward the frost is baked into the image alpha).
            Image(uiImage: GroundGrain.image)
                .resizable()
                .frame(width: WorldMapGeometry.width, height: WorldMapGeometry.projectedHeight)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            ForEach(Array(Self.cachedRiverOps.enumerated()), id: \.offset) { _, op in
                terrainOpView(op)
            }
            ForEach(Array(Self.cachedPondOps.enumerated()), id: \.offset) { _, op in
                terrainOpView(op)
            }
            ForEach(Array(Self.cachedRoadOps.enumerated()), id: \.offset) { _, op in
                terrainOpView(op)
            }
        }
    }

    /// Material tonal roles (v2 §3): the addendum's specified visible
    /// tones are the fills; the five requested values shape the
    /// variation within the earth material.
    ///   earth fill #76543C (addendum visible district midtone)
    ///   earth mid #A97E52 / highlight #C79A67 (variation blobs)
    ///   earth base #8A6B48 (outer transition ring)
    ///   earth shadow #6B4E36 (ground detail dots)
    ///   snow-neutral shadow #5B4A3C (wet banks, road shoulders)
    ///   grass #71864A, occlusion #493629, road #8A6F45 (dark dirt —
    ///   the old #B89762 was the wall's own tan, so wall vs road
    ///   did not read at a glance; follow-up),
    ///   paving #8A8C83, snow #DCE9F5, ice #92CFEB.

    // ROUND 4: the warm-earth mask is DELETED — the district floor
    // is grass now (the locked concept shows the stone-walled
    // district sitting in open green terrain; the brown mask was the
    // "one flat picture pasted on top of another" Claude named).
    // Roads and the stone plaza carry the dirt/stone; the mask's
    // fill, its four feather strokes and the 40pt ice stroke are
    // gone with it (5 ops removed). The wobbledCellPath helper
    // stays for the ice wash and ponds.

    /// Grass coverage (round 4): 8 broad irregular blobs across the
    /// whole world — the near wilds, the west plains, the south
    /// meadows and the east groves — never a rect fill. The base
    /// gradient is grass-family throughout now, so these are tonal
    /// variation, not the only green. Was 21 blobs; the base carries
    /// the green and the count cut keeps the suite fast.
    /// Follow-up: 12 blobs — the round-4 captures read as one flat
    /// olive field; the four new blobs push variation into the
    /// far south-west, far south, east and north plains.
    private static var grassBlobs: [(center: CGPoint, rx: CGFloat, ry: CGFloat, seed: Int)] {
        [(CGPoint(x: 60, y: 50), 9, 5, 33), (CGPoint(x: 92, y: 96), 7, 4, 36),
         (CGPoint(x: 28, y: 60), 12, 7, 131), (CGPoint(x: 56, y: 102), 11, 6, 135),
         (CGPoint(x: 104, y: 60), 10, 6, 138), (CGPoint(x: 14, y: 60), 9, 5, 141),
         (CGPoint(x: 48, y: 120), 9, 5, 143), (CGPoint(x: 88, y: 16), 8, 5, 144),
         (CGPoint(x: 20, y: 96), 9, 5, 145), (CGPoint(x: 76, y: 116), 10, 6, 147),
         (CGPoint(x: 116, y: 36), 8, 5, 149), (CGPoint(x: 40, y: 20), 9, 5, 151)]
    }

    /// A radial fade for a tonal blob: full colour through the core,
    /// transparent at the edge — so variation never ends in a hard
    /// facet line.
    private static func radialFade(_ color: Color) -> Gradient {
        Gradient(stops: [.init(color: color, location: 0),
                         .init(color: color, location: 0.7),
                         .init(color: color.opacity(0), location: 1)])
    }

    /// The base land: the whole 8192x4096 world rect as one continuous
    /// terrain, sliced into 2048x1024 tiles (one normal-sized layer
    /// each, the established op pattern — a single giant layer did not
    /// rasterize at World zoom). 16 tiles, not 64: the 8x8 slicing
    /// cost ~1.4s of dismiss latency in the march flow (CI
    /// 48548307076, testMarchScreenAP — the sheet's dismiss stalled
    /// behind the first full rasterization of the terrain). A vertical
    /// gradient — pale frost in the far north, grass through the
    /// middle, warm earth in the south — so the world reads as
    /// continuous land edge-to-edge at every zoom, never a bounded
    /// island on pale snow void (round-1 capture (a)). The tiles share
    /// one global gradient, so no seam shows between them. The ice
    /// wash, grass blobs and earth mask layer on top for regional
    /// identity.
    private static func baseLandTiles() -> [TerrainDrawOp] {
        // One green family (round 4): value variation, not hue —
        // the old 6-stop gradient ran frost -> sage -> grass ->
        // olive -> earth -> ochre, which is why the district read
        // brown. Frost north, grass middle, warm grass south.
        let gradient = Gradient(stops: [
            .init(color: Color(hex: "A8C4D6"), location: 0),    // frost north
            .init(color: Color(hex: "71864A"), location: 0.38), // grass
            .init(color: Color(hex: "8A9455"), location: 1),    // warm grass south
        ])
        var ops: [TerrainDrawOp] = []
        for row in 0..<4 {
            for col in 0..<4 {
                var p = Path()
                p.addRect(CGRect(x: CGFloat(col) * 2048, y: CGFloat(row) * 1024,
                                 width: 2048, height: 1024))
                ops.append(TerrainDrawOp(path: p,
                                         paint: .fillGradient(gradient, CGPoint(x: 0, y: 0),
                                                              CGPoint(x: 0, y: WorldMapGeometry.projectedHeight))))
            }
        }
        return ops
    }

    /// Grass-family tonal variation (round 4, was `earthBlobs`):
    /// 6 blobs in the green family at low opacity, so the field has
    /// slow tonal drift, not stamped patches. The old 18 brown blobs
    /// are gone with the earth mask — they were part of the brown
    /// district read. Three large drift blobs inside the capital
    /// keep the interior from reading flat at zoomed-in scale.
    /// Follow-up: 12 blobs — the round-4 captures read as one flat
    /// olive tone. The new blobs add a warm golden-autumn tone
    /// ("A8A05E", the concept's autumn land) and a mid olive
    /// ("7A8F57") across the north-west plains, south meadows,
    /// south-east and east groves, plus one faint warm drift
    /// inside the capital.
    private static var toneBlobs: [(center: CGPoint, rx: CGFloat, ry: CGFloat, color: String, opacity: Double, seed: Int)] {
        [(CGPoint(x: 60, y: 60), 5, 3, "5E6E46", 0.30, 41), (CGPoint(x: 68, y: 66), 4, 3, "8A9455", 0.25, 42),
         (CGPoint(x: 26, y: 72), 6, 4, "5E6E46", 0.25, 141), (CGPoint(x: 66, y: 102), 6, 4, "8A9455", 0.25, 143),
         (CGPoint(x: 58, y: 58), 9, 6, "5E6E46", 0.12, 161), (CGPoint(x: 64, y: 70), 10, 6, "8A9455", 0.12, 163),
         (CGPoint(x: 20, y: 40), 7, 5, "7A8F57", 0.25, 171), (CGPoint(x: 44, y: 84), 8, 5, "A8A05E", 0.22, 173),
         (CGPoint(x: 84, y: 108), 7, 5, "5E6E46", 0.25, 175), (CGPoint(x: 108, y: 72), 6, 4, "A8A05E", 0.22, 177),
         (CGPoint(x: 36, y: 24), 8, 5, "8A9455", 0.22, 179), (CGPoint(x: 66, y: 60), 5, 3, "A8A05E", 0.15, 183),
         // World-zoom lane: 12 -> 40, so slow tonal drift covers the
         // whole 128x128 field (the 12-blob field read as one flat
         // olive tone at World zoom). Radii 4-10 cells, opacity
         // 0.12-0.30, same palette families.
         (CGPoint(x: 8, y: 16), 7, 5, "5E6E46", 0.18, 201), (CGPoint(x: 16, y: 40), 9, 6, "8A9455", 0.24, 203),
         (CGPoint(x: 44, y: 36), 8, 5, "5E6E46", 0.22, 205), (CGPoint(x: 52, y: 88), 9, 6, "8A9455", 0.20, 207),
         (CGPoint(x: 40, y: 72), 7, 5, "7A8F57", 0.18, 209), (CGPoint(x: 76, y: 8), 6, 4, "7A8F57", 0.16, 211),
         (CGPoint(x: 84, y: 44), 8, 5, "5E6E46", 0.20, 213), (CGPoint(x: 92, y: 72), 7, 5, "8A9455", 0.22, 215),
         (CGPoint(x: 96, y: 28), 9, 6, "7A8F57", 0.18, 217), (CGPoint(x: 108, y: 56), 6, 4, "A8A05E", 0.20, 219),
         (CGPoint(x: 112, y: 84), 8, 5, "8A9455", 0.22, 221), (CGPoint(x: 120, y: 104), 7, 5, "7A8F57", 0.18, 223),
         (CGPoint(x: 16, y: 112), 8, 5, "8A9455", 0.20, 225), (CGPoint(x: 28, y: 76), 6, 4, "5E6E46", 0.16, 227),
         (CGPoint(x: 60, y: 20), 7, 5, "7A8F57", 0.18, 229), (CGPoint(x: 68, y: 92), 9, 6, "A8A05E", 0.20, 231),
         (CGPoint(x: 76, y: 116), 6, 4, "8A9455", 0.16, 233), (CGPoint(x: 84, y: 104), 8, 5, "7A8F57", 0.18, 235),
         (CGPoint(x: 96, y: 120), 7, 5, "8A9455", 0.20, 237), (CGPoint(x: 4, y: 64), 7, 5, "5E6E46", 0.18, 239),
         (CGPoint(x: 32, y: 120), 9, 6, "7A8F57", 0.20, 241), (CGPoint(x: 48, y: 48), 6, 4, "5E6E46", 0.14, 243),
         (CGPoint(x: 56, y: 84), 7, 5, "8A9455", 0.16, 245), (CGPoint(x: 80, y: 60), 6, 4, "7A8F57", 0.14, 247),
         (CGPoint(x: 104, y: 12), 8, 5, "5E6E46", 0.16, 249), (CGPoint(x: 116, y: 72), 7, 5, "A8A05E", 0.18, 251),
         (CGPoint(x: 124, y: 120), 6, 4, "7A8F57", 0.16, 253), (CGPoint(x: 20, y: 8), 6, 4, "8A9455", 0.14, 255)]
    }

    /// The material field as draw ops (see TerrainDrawOp): the base
    /// land first (the whole world rect, so no snow void anywhere),
    /// then grass tonal blobs, the desaturated ice wash in the far
    /// north, and the stone plaza. Round 4: no earth mask, no feather
    /// strokes, no 40pt ice stroke — the district floor is grass and
    /// the dirt lives on the roads. Tonal blobs are radial fades, not
    /// flat fills — flat fills ended in hard edges that read as
    /// low-poly facets up close (round-1 capture (b)).
    private static func materialFieldOps() -> [TerrainDrawOp] {
        var ops: [TerrainDrawOp] = baseLandTiles()
        for blob in grassBlobs {
            // Path radii enlarged 1.2x: the radial fade completes at
            // the nominal (rx+ry)*16 radius, inside the enlarged
            // path, so the visible edge is always transparent.
            let path = wobbledCellEllipse(at: blob.center, radiusX: blob.rx * 1.2,
                                          radiusY: blob.ry * 1.2, seed: blob.seed)
            let center = WorldMapGeometry.project(blob.center)
            ops.append(TerrainDrawOp(
                path: path,
                paint: .fillRadial(radialFade(Color(hex: "71864A")), center,
                                   (blob.rx + blob.ry) * 16)))
        }
        for blob in toneBlobs {
            let path = wobbledCellEllipse(at: blob.center, radiusX: blob.rx * 1.2,
                                          radiusY: blob.ry * 1.2, seed: blob.seed)
            let center = WorldMapGeometry.project(blob.center)
            ops.append(TerrainDrawOp(
                path: path,
                paint: .fillRadial(radialFade(Color(hex: blob.color).opacity(blob.opacity)), center,
                                   (blob.rx + blob.ry) * 16)))
        }
        // Ice wash over the frostfront (wobbled, partial opacity —
        // an icy region, not a hard blue diamond). Desaturated in
        // round 4 (was #92CFEB at 0.55 with a 40pt stroke); the
        // stroke is gone.
        let ice = wobbledCellPath(cells: [CGPoint(x: 102, y: 6), CGPoint(x: 130, y: 6),
                                          CGPoint(x: 130, y: 42), CGPoint(x: 102, y: 42)],
                                  amplitude: 30, seed: 51)
        ops.append(TerrainDrawOp(path: ice, paint: .fill(Color(hex: "A8CFE0").opacity(0.45))))
        // Stone plaza: one wobbled blob under the Citadel (paving
        // #8A8C83), not a 3x3 of diamond tiles. World-zoom lane:
        // softened to 0.55 (was 0.9) and radius 3.2 — the hard-edged
        // light-grey disc read as a placeholder plate; the concept
        // grounds buildings with painted dirt and grass, never a
        // disc. The sprite baked discs (barracks/farm/goldmint)
        // remain — they are in the art, not the code.
        let plaza = wobbledCellEllipse(at: CGPoint(x: 63.5, y: 63.5), radiusX: 3.2, radiusY: 3.2, seed: 61)
        ops.append(TerrainDrawOp(path: plaza, paint: .fill(Color(hex: "8A8C83").opacity(0.55))))
        return ops
    }

    /// The river as ONE continuous wavy band (v2: the old band was a
    /// row of river tiles; projected y = 16(u+v) makes it horizontal,
    /// despite the old "diagonal" comment). Wet banks under, water
    /// over, lighter streaks on top.
    private static func riverOps() -> [TerrainDrawOp] {
        // Centreline cells (74,128) -> (128,74); u+v = 202 throughout.
        let a = WorldMapGeometry.project(CGPoint(x: 74, y: 128))
        let b = WorldMapGeometry.project(CGPoint(x: 128, y: 74))
        let n = 24
        func wobbledBand(halfWidth: CGFloat, seed: Int) -> Path {
            var top: [CGPoint] = [], bottom: [CGPoint] = []
            for i in 0...n {
                let f = CGFloat(i) / CGFloat(n)
                let x = a.x + (b.x - a.x) * f
                let wob = wobbleHash(seed, i) * 14
                let w = halfWidth + wobbleHash(seed + 1, i) * 8
                top.append(CGPoint(x: x, y: a.y + wob - w))
                bottom.append(CGPoint(x: x, y: a.y + wob + w))
            }
            var p = Path()
            if let first = top.first {
                p.move(to: first)
                for pt in top.dropFirst() { p.addLine(to: pt) }
                for pt in bottom.reversed() { p.addLine(to: pt) }
                p.closeSubpath()
            }
            return p
        }
        // The river tapers at both ends (Claude A2.12): the bands
        // fill with a horizontal gradient — transparent at the ends,
        // full in the middle 70% — so the river fades into the
        // terrain instead of hard-cutting at the world edge.
        func tapered(_ color: Color) -> Gradient {
            Gradient(stops: [
                .init(color: color.opacity(0), location: 0),
                .init(color: color, location: 0.15),
                .init(color: color, location: 0.85),
                .init(color: color.opacity(0), location: 1),
            ])
        }
        var ops: [TerrainDrawOp] = [
            TerrainDrawOp(path: wobbledBand(halfWidth: 46, seed: 71),
                          paint: .fillGradient(tapered(Color(hex: "5B4A3C").opacity(0.45)), a, b)),
            TerrainDrawOp(path: wobbledBand(halfWidth: 30, seed: 72),
                          paint: .fillGradient(tapered(Color(hex: "2F6F8F")), a, b)),
        ]
        // Lighter streaks along the flow, shortened to the middle
        // 80% so they fade with the banks.
        for dy in [-10.0, 10.0] as [CGFloat] {
            var streak = Path()
            for i in 0...n {
                let f = 0.1 + 0.8 * CGFloat(i) / CGFloat(n)
                let pt = CGPoint(x: a.x + (b.x - a.x) * f, y: a.y + dy + wobbleHash(73, i) * 8)
                if i == 0 { streak.move(to: pt) } else { streak.addLine(to: pt) }
            }
            ops.append(TerrainDrawOp(path: streak,
                                     paint: .stroke(Color(hex: "7FB8D8").opacity(0.5), 3, [])))
        }
        return ops
    }

    /// The frozen pond as ONE organic blob with a closed shoreline
    /// (v2: the old single diamond image is retired with the tiles),
    /// plus a second frozen pond inside the Frost Dens region — the
    /// river and the south pond sit far from the dens, so the wilds
    /// capture would otherwise show no water at all (CI 48505294011).
    /// One pond (round 4): the second pond at (96,36) is dropped —
    /// the locked concept shows open green, not scattered water.
    private static func pondOps() -> [TerrainDrawOp] {
        var ops: [TerrainDrawOp] = []
        for (cell, seed) in [(WorldMapGeometry.pondCell, 81)] {
            let pond = wobbledCellEllipse(at: cell, radiusX: 3.6, radiusY: 3.6, seed: seed)
            ops.append(TerrainDrawOp(path: pond, paint: .fill(Color(hex: "92CFEB"))))
            ops.append(TerrainDrawOp(path: pond, paint: .stroke(Color(hex: "7FB8D8"), 3, [])))
        }
        return ops
    }

    /// Roads as continuous dirt ribbons (round 4): one dirt op per
    /// segment — the feathered shoulder and the dashed centre line
    /// are gone. The shoulder was for the brown-on-brown mask edge;
    /// on green grass a clean dirt ribbon reads like the concept's
    /// winding roads, and one op per segment keeps the suite fast
    /// (the ring + spurs add 16 segments). No diamond road tiles.
    /// The alliance road crosses the river — it splits at the
    /// crossing and a bridge deck spans the gap (explicit crossing
    /// design; the river silhouette stays visible beneath the deck).
    /// World-zoom lane: the ribbon is TAPERED (26pt at the district
    /// end, 14pt at the far end) with a paler shoulder tone under it
    /// and chamfered corners — the old flat 26pt stroke on a 3-point
    /// axis-aligned polyline had a hard ~90° corner and read as a
    /// painted band. The centreline is the original polyline
    /// (unchanged), so marching units sample the same route.
    private static func roadOps() -> [TerrainDrawOp] {
        var ops: [TerrainDrawOp] = []
        for line in roadPolylines {
            let (segments, crossings) = splitRoadAtRiver(line)
            for segment in segments {
                ops.append(contentsOf: roadSegmentOps(cells: segment))
            }
            for crossing in crossings {
                ops.append(contentsOf: bridgeDeckOps(at: crossing.cell, direction: crossing.direction))
            }
        }
        return ops
    }

    /// One road segment as two filled ribbons: a paler shoulder
    /// (wider, underneath) and the dirt ribbon on top, tapering
    /// 26pt -> 14pt along the segment. The outline chamfers interior
    /// vertices (both adjacent normals contribute) instead of
    /// mitering to a point, so the corner reads curved. The
    /// centreline is the original polyline — marching units sample
    /// the same route.
    private static func roadSegmentOps(cells: [CGPoint]) -> [TerrainDrawOp] {
        guard cells.count >= 2 else { return [] }
        let projected = cells.map { WorldMapGeometry.project($0) }
        var lengths: [CGFloat] = [0]
        for i in 1..<projected.count {
            let dx = projected[i].x - projected[i - 1].x
            let dy = projected[i].y - projected[i - 1].y
            lengths.append(lengths[i - 1] + hypot(dx, dy))
        }
        let total = max(1, lengths.last ?? 1)
        func halfWidth(at i: Int, extra: CGFloat) -> CGFloat {
            let t = lengths[i] / total
            return (26 - 12 * t) / 2 + extra
        }
        func ribbonPath(extra: CGFloat) -> Path {
            func normal(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
                let dx = b.x - a.x, dy = b.y - a.y
                let len = max(1, hypot(dx, dy))
                return CGPoint(x: -dy / len, y: dx / len)
            }
            var left: [CGPoint] = []
            var right: [CGPoint] = []
            for i in 0..<projected.count {
                let w = halfWidth(at: i, extra: extra)
                let pt = projected[i]
                if i == 0 {
                    let n = normal(pt, projected[1])
                    left.append(CGPoint(x: pt.x + n.x * w, y: pt.y + n.y * w))
                    right.append(CGPoint(x: pt.x - n.x * w, y: pt.y - n.y * w))
                } else if i == projected.count - 1 {
                    let n = normal(projected[i - 1], pt)
                    left.append(CGPoint(x: pt.x + n.x * w, y: pt.y + n.y * w))
                    right.append(CGPoint(x: pt.x - n.x * w, y: pt.y - n.y * w))
                } else {
                    let nIn = normal(projected[i - 1], pt)
                    let nOut = normal(pt, projected[i + 1])
                    left.append(CGPoint(x: pt.x + nIn.x * w, y: pt.y + nIn.y * w))
                    left.append(CGPoint(x: pt.x + nOut.x * w, y: pt.y + nOut.y * w))
                    right.append(CGPoint(x: pt.x - nIn.x * w, y: pt.y - nIn.y * w))
                    right.append(CGPoint(x: pt.x - nOut.x * w, y: pt.y - nOut.y * w))
                }
            }
            var path = Path()
            path.move(to: left[0])
            for pt in left.dropFirst() { path.addLine(to: pt) }
            for pt in right.reversed() { path.addLine(to: pt) }
            path.closeSubpath()
            return path
        }
        return [
            TerrainDrawOp(path: ribbonPath(extra: 4), paint: .fill(Color(hex: "B5A06A").opacity(0.55))),
            TerrainDrawOp(path: ribbonPath(extra: 0), paint: .fill(Color(hex: "8A6F45"))),
        ]
    }

    /// Split a road polyline at the river centreline (u+v = 202),
    /// leaving a 3-cell gap for the bridge deck. Returns the remaining
    /// segments and the crossing points (cell + projected direction).
    private static func splitRoadAtRiver(_ line: [CGPoint]) -> (segments: [[CGPoint]], crossings: [(cell: CGPoint, direction: CGPoint)]) {
        var segments: [[CGPoint]] = []
        var crossings: [(cell: CGPoint, direction: CGPoint)] = []
        var current: [CGPoint] = []
        for i in 0..<(line.count - 1) {
            let a = line[i], b = line[i + 1]
            let sa = a.x + a.y - 202, sb = b.x + b.y - 202
            if (sa < 0 && sb > 0) || (sa > 0 && sb < 0) {
                let t = abs(sa) / max(0.001, abs(sa) + abs(sb))
                let cross = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
                // 3-cell gap around the crossing, along the segment.
                let segLen = hypot(b.x - a.x, b.y - a.y)
                let gap = 3 / max(0.001, segLen)
                let before = CGPoint(x: a.x + (b.x - a.x) * max(0, t - gap), y: a.y + (b.y - a.y) * max(0, t - gap))
                let after = CGPoint(x: a.x + (b.x - a.x) * min(1, t + gap), y: a.y + (b.y - a.y) * min(1, t + gap))
                current.append(before)
                segments.append(current)
                current = [after]
                let dir = WorldMapGeometry.project(b)
                let org = WorldMapGeometry.project(a)
                let len = max(1, hypot(dir.x - org.x, dir.y - org.y))
                crossings.append((cross, CGPoint(x: (dir.x - org.x) / len, y: (dir.y - org.y) / len)))
            } else {
                if current.isEmpty { current.append(a) }
                current.append(b)
            }
        }
        if !current.isEmpty { segments.append(current) }
        return (segments, crossings)
    }

    /// A bridge deck over the river at a crossing: planks along the
    /// road direction with side rails, the river visible beneath its
    /// edges. The deck is a ground feature — it never hides the road
    /// ends it joins.
    private static func bridgeDeckOps(at cell: CGPoint, direction: CGPoint) -> [TerrainDrawOp] {
        let c = WorldMapGeometry.project(cell)
        let perp = CGPoint(x: -direction.y, y: direction.x)
        let halfLen: CGFloat = 60, halfWid: CGFloat = 22
        func corner(_ dl: CGFloat, _ dw: CGFloat) -> CGPoint {
            CGPoint(x: c.x + direction.x * dl + perp.x * dw, y: c.y + direction.y * dl + perp.y * dw)
        }
        var deck = Path()
        deck.move(to: corner(-halfLen, -halfWid))
        deck.addLine(to: corner(halfLen, -halfWid))
        deck.addLine(to: corner(halfLen, halfWid))
        deck.addLine(to: corner(-halfLen, halfWid))
        deck.closeSubpath()
        var ops: [TerrainDrawOp] = [TerrainDrawOp(path: deck, paint: .fill(Color(hex: "8A6A45")))]
        for dw in [-11.0, 0.0, 11.0] as [CGFloat] {
            var plank = Path()
            plank.move(to: corner(-halfLen, dw))
            plank.addLine(to: corner(halfLen, dw))
            ops.append(TerrainDrawOp(path: plank, paint: .stroke(Color(hex: "6B4E36"), 2, [])))
        }
        for dw in [-halfWid, halfWid] as [CGFloat] {
            var rail = Path()
            rail.move(to: corner(-halfLen, dw))
            rail.addLine(to: corner(halfLen, dw))
            ops.append(TerrainDrawOp(path: rail, paint: .stroke(Color(hex: "5A3A22"), 4, [])))
        }
        return ops
    }

    /// Terrain detail, culled to the settled visible rect + its
    /// prefetch ring: seeded low-frequency variation blobs per chunk
    /// (coherent coverage, not a periodic pattern) and fine ground
    /// detail only up close (projected-size LOD). Returns the chunk
    /// ids drawn, for the scene receipt.
    /// Crop rows: planted rows, not UI bars — each row is a dark
    /// soil bed with furrows and a line of small crop tufts rooted
    /// in it, so the farm's fields read as ground, not progress
    /// bars (round-1 capture (b): the flat green/gold strips read
    /// as health bars floating over the land).
    private var cropRows: some View {
        guard let farm = districtBuildings.first(where: { $0.type == .farm }) else { return AnyView(EmptyView()) }
        let g = WorldMapGeometry.project(WorldMapGeometry.groundPoint(for: farm))
        return AnyView(ZStack(alignment: .topLeading) {
            ForEach(0..<2, id: \.self) { r in
                let y = g.y + 46 + CGFloat(r) * 16
                let tuftColor = r % 2 == 0 ? Color(hex: "7A9159") : Color(hex: "E9AD51")
                // Soil bed.
                RoundedRectangle(cornerRadius: 5)
                    .fill(Color(hex: "5B4A3C"))
                    .frame(width: 150, height: 13)
                    .offset(x: g.x - 220, y: y)
                // Furrows.
                ForEach(0..<2, id: \.self) { f in
                    Rectangle().fill(Color(hex: "493629").opacity(0.7))
                        .frame(width: 146, height: 1.5)
                        .offset(x: g.x - 218, y: y + 4 + CGFloat(f) * 5)
                }
                // Crop tufts rooted in the bed: three leaves each,
                // base in the soil, tips just above the bed's top.
                ForEach(0..<9, id: \.self) { c in
                    HStack(alignment: .bottom, spacing: 1) {
                        Triangle().fill(tuftColor).frame(width: 3, height: 6)
                            .rotationEffect(.degrees(-18))
                        Triangle().fill(tuftColor).frame(width: 3, height: 8)
                        Triangle().fill(tuftColor).frame(width: 3, height: 6)
                            .rotationEffect(.degrees(18))
                    }
                    .offset(x: g.x - 214 + CGFloat(c) * 16, y: y - 1)
                }
            }
        })
    }


    // MARK: - Roads (cell polylines — the shared feature definitions)
    //
    // Roads are L-shaped (horizontal + vertical legs) along cell
    // polylines. They are DRAWN as continuous ribbons by roadOps
    // (shoulder + dirt + dashes + bridge) in the terrain field layer —
    // the old per-64pt diamond road tiles are retired with the terrain
    // tiles. Navigation/pathing still reads these same polylines.

    /// The dens approach, shared by the road, the patrol, the march
    /// dots and the scene receipt (round 4): the east gate is CLOSED
    /// (the wall runs continuously there), so everything to the dens
    /// leaves by the SOUTH gate and goes east along the alliance road
    /// before turning north. The road polyline below starts at
    /// (96,88) because the south road already draws (64,72)->(96,88).
    static var densApproachCells: [CGPoint] {
        [WorldMapGeometry.capitalSouthGateCell, CGPoint(x: 64, y: 88),
         CGPoint(x: 96, y: 88), CGPoint(x: 96, y: 64), CGPoint(x: 96, y: 40)]
    }

    /// Roads as cell polylines (drawn by roadOps in the terrain field layer).
    private static var roadPolylines: [[CGPoint]] {
        [
            // South gate -> Alliance territory (south, then east).
            [WorldMapGeometry.capitalSouthGateCell, CGPoint(x: 64, y: 88),
             CGPoint(x: 96, y: 88)],
            // Alliance road -> Frost dens branch (east, then north).
            [CGPoint(x: 96, y: 88), CGPoint(x: 96, y: 64),
             CGPoint(x: 96, y: 40)],
            // Frost dens -> Frostfront.
            [CGPoint(x: 96, y: 40), CGPoint(x: 116, y: 24)],
            // Alliance territory -> Thaw War (crosses the river — the
            // bridge deck spans it; see splitRoadAtRiver).
            [CGPoint(x: 96, y: 88), CGPoint(x: 116, y: 104)],
            // Internal ring road (closed octagon ~6.5 cells from the
            // Citadel) + one driveway spur per building + the gate
            // stem from the ring to the south gate. The ring clears
            // every re-seeded footprint; the spurs end at each
            // building's ground point (they run under the sprite,
            // reading as a driveway to the door).
            [CGPoint(x: 64, y: 57.5), CGPoint(x: 69, y: 58.5), CGPoint(x: 71, y: 64),
             CGPoint(x: 70, y: 68.5), CGPoint(x: 64, y: 70.5), CGPoint(x: 59, y: 69.5),
             CGPoint(x: 57, y: 64), CGPoint(x: 59, y: 58.5), CGPoint(x: 64, y: 57.5)],
            [CGPoint(x: 57, y: 64), CGPoint(x: 58.5, y: 62.5)],   // farm
            [CGPoint(x: 64, y: 57.5), CGPoint(x: 62.5, y: 58.5)], // lumber
            [CGPoint(x: 69, y: 58.5), CGPoint(x: 69.5, y: 57.5)], // quarry
            [CGPoint(x: 59, y: 69.5), CGPoint(x: 57.5, y: 69.5)], // goldmint
            [CGPoint(x: 64, y: 70.5), CGPoint(x: 63.5, y: 69.5)], // barracks
            [CGPoint(x: 70, y: 68.5), CGPoint(x: 69.5, y: 69.5)], // academy
            [CGPoint(x: 71, y: 64), CGPoint(x: 69.5, y: 63.5)],   // walls
            [CGPoint(x: 64, y: 70.5), CGPoint(x: 64, y: 72)],     // gate stem
            // West road: out the south gate, west along the south
            // wall, then north-west to the frame edge (the concept's
            // road running outside the left wall).
            [CGPoint(x: 64, y: 72), CGPoint(x: 56, y: 72), CGPoint(x: 48, y: 68),
             CGPoint(x: 40, y: 60), CGPoint(x: 32, y: 52)],
        ]
    }


    // MARK: - Scatter (trees / props at World Pack sizes)

    /// Deterministic scatter point: same index always lands in the
    /// same place, so the world does not reshuffle on every render.
    private static func scatterHash(_ i: Int, in rect: CGRect) -> CGPoint {
        var h = UInt64(i &* 2654435761) ^ 0x9E3779B97F4A7C15
        h ^= h >> 29; h &*= 0xBF58476D1CE4E5B9; h ^= h >> 32
        let fx = CGFloat(h % 1000) / 1000
        let fy = CGFloat((h >> 10) % 1000) / 1000
        return CGPoint(x: rect.minX + fx * rect.width, y: rect.minY + fy * rect.height)
    }

    private enum ScatterKind { case pine, oak, burnt, blossom, basalt, snowRock, bush, grass, fence, fenceV }

    /// Scatter points as data (Claude A2.9): the wilds scatter is
    /// assembled into the global depth sort, so these return
    /// (kind, point) pairs instead of views. Same deterministic
    /// hashes as before — the world does not reshuffle.
    /// Props only in the border band of the rect (middle stays clear
    /// for tappable content).
    private static func scatterRingPoints(in rect: CGRect, count: Int, kinds: [ScatterKind]) -> [(kind: ScatterKind, point: CGPoint)] {
        (0..<count).map { i in
            let p = scatterHash(i * 17 + 3, in: rect)
            // Keep the middle clear: push border-band points outward.
            let cx = rect.midX, cy = rect.midY
            let dx = (p.x - cx) / max(1, rect.width / 2), dy = (p.y - cy) / max(1, rect.height / 2)
            let m = max(abs(dx), abs(dy))
            let q: CGPoint = m > 0.55 ? p : CGPoint(
                x: cx + dx * rect.width * 0.48, y: cy + dy * rect.height * 0.48)
            return (kinds[i % kinds.count], q)
        }
    }

    private static func scatterFullPoints(in rect: CGRect, count: Int, kinds: [ScatterKind]) -> [(kind: ScatterKind, point: CGPoint)] {
        (0..<count).map { i in
            (kinds[i % kinds.count], scatterHash(i * 29 + 11, in: rect))
        }
    }

    @ViewBuilder
    /// Size hierarchy (world-zoom lane): wild exterior trees are
    /// 60-96 world pt, not the flat 50 of the district border —
    /// the concept's field has varied tree sizes, several larger
    /// edge clusters. The size is a deterministic hash of the point,
    /// so it is stable across reseeds. District border props keep
    /// the modest 50/64 (the concept shows modest trees around the
    /// district, not giants taller than the buildings). A few
    /// 200-280pt foreground compositions are NOT placed: with a
    /// pannable camera a fixed giant reads as an oversized tree
    /// mid-frame when panned — the 60-96 variation delivers the
    /// hierarchy safely.
    private func scatterProp(_ kind: ScatterKind, at point: CGPoint, wild: Bool = false,
                             scale: CGFloat = 1) -> some View {
        let p = WorldMapGeometry.project(point)
        let theme = ThemePack.active
        let h = TerrainField.variationHash(Int(point.x), Int(point.y), 7)
        let treeSize: CGFloat = (wild ? 60 + CGFloat(h * 36) : WorldArt.tree) * scale
        let propSize: CGFloat = (wild ? 64 + CGFloat(h * 32) : WorldArt.prop) * scale
        switch kind {
        case .pine:
            worldImage(theme.worldTree("pine"), fallback: PineProp(size: treeSize),
                       width: treeSize, height: treeSize)
                .offset(x: p.x - treeSize / 2, y: p.y - treeSize)
        case .oak:
            worldImage(theme.worldTree("oak"), fallback: OakProp(size: treeSize),
                       width: treeSize, height: treeSize)
                .offset(x: p.x - treeSize / 2, y: p.y - treeSize)
        case .burnt:
            worldImage(theme.worldTree("burnt"), fallback: BurntProp(size: treeSize),
                       width: treeSize, height: treeSize)
                .offset(x: p.x - treeSize / 2, y: p.y - treeSize)
        case .blossom:
            worldImage(theme.worldTree("blossom"), fallback: BlossomProp(size: treeSize),
                       width: treeSize, height: treeSize)
                .offset(x: p.x - treeSize / 2, y: p.y - treeSize)
        case .basalt:
            worldImage(theme.worldProp("basalt"), fallback: BasaltProp(size: propSize),
                       width: propSize, height: propSize)
                .offset(x: p.x - propSize / 2, y: p.y - propSize)
        case .snowRock:
            worldImage(theme.worldProp("snowRock"), fallback: SnowRockProp(size: propSize),
                       width: propSize, height: propSize)
                .offset(x: p.x - propSize / 2, y: p.y - propSize)
        case .bush:
            worldImage(theme.worldProp("bush"), fallback: BushProp(size: propSize),
                       width: propSize, height: propSize)
                .offset(x: p.x - propSize / 2, y: p.y - propSize)
        case .grass:
            // Grass draws through the terrain-accents gate (0.28),
            // not showDetail (0.45) — at World zoom (0.36) the field
            // would otherwise read bare of grass.
            if showTerrainAccents {
                worldImage(theme.worldProp("grass"), fallback: GrassProp(size: propSize),
                           width: propSize, height: propSize)
                    .offset(x: p.x - propSize / 2, y: p.y - propSize)
            }
        case .fence:
            // Sheared to the u-direction ground plane (review §6(d)):
            // the shear (2/√5, 1/√5) = (0.8944, 0.4472) maps the
            // fence's horizontal rails onto the isometric u-edge
            // (slope 0.5) while the posts stay vertical — a shear with
            // c=0 keeps verticals vertical, where a rotation would
            // tilt them. The shear moves the image's bottom-centre
            // from (64,64) to (57.2,92.6), so the offset compensates
            // it back onto the ground point.
            worldImage(theme.worldProp("fence"), fallback: FenceProp(),
                       width: WorldArt.fenceWidth, height: WorldArt.fenceHeight)
                .transformEffect(CGAffineTransform(a: 0.8944, b: 0.4472, c: 0, d: 1, tx: 0, ty: 0))
                .offset(x: p.x - 57.24, y: p.y - 92.62)
        case .fenceV:
            // The same fence sheared to the v-direction ground plane
            // (the east/west edges, slope −0.5): the shear is
            // (−0.8944, 0.4472) and the posts stay vertical for the
            // same reason. The mirrored shear moves the bottom-centre
            // to (70.8,92.6), so the offset compensates the other way.
            worldImage(theme.worldProp("fence"), fallback: FenceProp(),
                       width: WorldArt.fenceWidth, height: WorldArt.fenceHeight)
                .transformEffect(CGAffineTransform(a: -0.8944, b: 0.4472, c: 0, d: 1, tx: 0, ty: 0))
                .offset(x: p.x + 57.24, y: p.y - 92.62)
        }
    }

    // MARK: - Region labels + locks

    private var regionLabelsLayer: some View {
        ZStack(alignment: .topLeading) {
            // The Frost Dens label is NOT here: it is a HUD button in
            // MapView (a sibling of the canvas, not a child). Inside
            // the canvas the canvas's highPriorityGesture SpatialTap
            // swallows the Button's tap — the tap reached
            // handleCanvasTap and the camera never moved (receipt
            // stayed mode=world, CI 48527379314 / 48535492096), and a
            // highPriorityGesture on the Button itself did not win
            // over the ancestor's. As a sibling the Button is a
            // normal control and its tap fires focusDens directly.
            // Same for the locked regions: their name labels are
            // MapView siblings (worldmap-region-<stage>); the canvas
            // only carries the wash + outline below.
            lockedRegionTreatment(for: .alliance, in: WorldMapGeometry.alliance)
            lockedRegionTreatment(for: .frostfront, in: WorldMapGeometry.frostfront)
            lockedRegionTreatment(for: .thawWar, in: WorldMapGeometry.thawWar)
        }
    }

    /// A locked region's ground treatment (slice 3, replacing the
    /// round-4 flat wash): a feathered mist wash — opacity zero AT
    /// the boundary, rising smoothly inward (FogField.washOpacity)
    /// — drawn UNDER the world objects, with the drifting fog banks
    /// (fogBanksLayer) over them. No diamond plate, no outline:
    /// the frontier dissolves into fog instead of ending at a
    /// diagram line. The name + requirement live on a small
    /// screen-space label in MapView (a sibling, like the Frost
    /// Dens label), so the region's title and requirement texts
    /// still exist in the accessibility tree.
    /// Stages still locked for THIS realm (r5: fog must clear
    /// per-region on unlock, not veil everything forever).
    private var lockedStages: Set<WorldMapExpansion.Stage> {
        let citadel = districtBuildings.first { $0.type == .citadel }?.level ?? 1
        let barracks = districtBuildings.contains { $0.type == .barracks }
        let counts = game.mode == .offline ? game.local.campaignCounts()
                                           : (cleared: 0, total: 0)
        let states = WorldMapExpansion.stages(
            citadelLevel: citadel, hasBarracks: barracks,
            allianceJoined: false,
            campaignClearedCount: counts.cleared,
            campaignTotalCount: counts.total,
            seasonSystemsReady: false)
        return Set(states.filter { !$0.unlocked }.map(\.stage))
    }

    @ViewBuilder
    private func lockedRegionTreatment(for stage: WorldMapExpansion.Stage, in rect: CGRect) -> some View {
        if lockedStages.contains(stage) {
            lockedRegionWash(for: stage, in: rect)
        }
    }

    private func lockedRegionWash(for stage: WorldMapExpansion.Stage, in rect: CGRect) -> some View {
        let bounds = WorldMapGeometry.projectedRect(for: rect)
        let tint: String
        switch stage {
        case .frostfront: tint = "D7E6EE" // icy mist
        case .thawWar: tint = "B9C4CC"    // cold slate mist
        default: tint = "CFC8B8"          // warm alliance haze
        }
        let stops: [Gradient.Stop] = [0.0, 0.4, 0.7, 0.9, 1.0].map { r in
            Gradient.Stop(color: Color(hex: tint)
                            .opacity(FogField.washOpacity(depth: 1 - r)),
                          location: CGFloat(r))
        }
        // TRUE-ZERO boundary (r7): draw the region's actual
        // projected quad, squash 2:1, and end the gradient at
        // the minimum centre-to-edge distance
        // (FogField.washEndRadius) so opacity is exactly 0 on
        // every boundary point at any aspect ratio. Corners lie
        // beyond the gradient's last stop (washOpacity(0) = 0).
        let corners = [
            WorldMapGeometry.project(CGPoint(x: rect.minX, y: rect.minY)),
            WorldMapGeometry.project(CGPoint(x: rect.maxX, y: rect.minY)),
            WorldMapGeometry.project(CGPoint(x: rect.maxX, y: rect.maxY)),
            WorldMapGeometry.project(CGPoint(x: rect.minX, y: rect.maxY)),
        ].map { CGPoint(x: $0.x - bounds.minX, y: $0.y - bounds.minY) }
        return Canvas { context, size in
            context.scaleBy(x: 1, y: 0.5)
            var quad = Path()
            quad.move(to: CGPoint(x: corners[0].x, y: corners[0].y * 2))
            for c in corners.dropFirst() {
                quad.addLine(to: CGPoint(x: c.x, y: c.y * 2))
            }
            quad.closeSubpath()
            context.fill(quad, with: .radialGradient(
                Gradient(stops: stops),
                center: CGPoint(x: size.width / 2, y: size.height),
                startRadius: 0,
                endRadius: CGFloat(FogField.washEndRadius(
                    corners: corners.map { (x: Double($0.x), y: Double($0.y * 2)) }))))
        }
        .frame(width: bounds.width, height: bounds.height)
        .offset(x: bounds.minX, y: bounds.minY)
        .allowsHitTesting(false) // wash must never block den taps
    }

    /// Fog banks per locked region, laid out once by the pure
    /// FogField (deterministic — captures stable). Keyed by
    /// stage so an unlocked region's fog clears (r5).
    private static let fogBanksByStage: [WorldMapExpansion.Stage: [FogField.Bank]] = [
        .alliance: FogField.banks(for: TerrainField.alliance),
        .frostfront: FogField.banks(for: TerrainField.frostfront),
        .thawWar: FogField.banks(for: TerrainField.thawWar),
    ]

    /// Drifting fog banks (slice 3): existing cloud art at low
    /// opacity, perimeter banks straddling each locked region's
    /// boundary so the edge itself is fog, interior banks veiling
    /// detail. Drift is a bounded 48s sine (FogField.driftOffset)
    /// on a slow 2fps clock — fog does not need the life layer's
    /// rate, and a faster clock would re-diff ~60 large images for
    /// movement nobody can see. Culled to the settled visible rect
    /// like the scatter; static below zoom 0.25 (life-layer gate).
    @ViewBuilder
    private var fogBanksLayer: some View {
        // Reduce Motion: fog holds still (r5). Same static frame
        // below the zoom gate.
        if zoomScale >= 0.25 && !reduceMotion {
            TimelineView(.animation(minimumInterval: 0.5)) { timeline in
                fogBanks(at: timeline.date.timeIntervalSinceReferenceDate)
            }
        } else {
            fogBanks(at: 0)
        }
    }

    private func fogBanks(at t: Double) -> some View {
        let cull = visibleWorldRect.insetBy(dx: -900, dy: -900)
        let locked = lockedStages
        let banks = Self.fogBanksByStage
            .filter { locked.contains($0.key) }
            .values.flatMap { $0 }
        return ZStack(alignment: .topLeading) {
            ForEach(Array(banks.enumerated()), id: \.offset) { _, bank in
                let drift = FogField.driftOffset(for: bank, at: t)
                let centre = WorldMapGeometry.project(
                    CGPoint(x: bank.u + drift.du, y: bank.v + drift.dv))
                if cull.contains(centre) {
                    let w = CGFloat(bank.widthCells) * WorldMapGeometry.tileW
                    artImage(ThemePack.active.terrain("cloud0\(bank.cloud + 1)"),
                             fallback: Ellipse().fill(Color(hex: "D8E2E6")),
                             width: w, height: w / 2)
                        .opacity(bank.opacity)
                        .offset(x: centre.x - w / 2, y: centre.y - w / 4)
                }
            }
        }
        .frame(width: WorldMapGeometry.width,
               height: WorldMapGeometry.projectedHeight)
    }

    /// World-edge vignette (slice 3): an elliptical radial fade —
    /// clear through the playable middle, deepening to mist-dark
    /// at the diamond boundary (FogField.vignetteOpacity) — so the
    /// map ends as a designed frontier, not a hard matte edge
    /// against the backdrop. Canvas-space, so it tracks the world
    /// at every zoom and never darkens the HUD (screen-space
    /// siblings draw after the canvas).
    private var worldEdgeVignette: some View {
        // Canvas, not a scaled Rectangle: the first version's
        // scaleEffect/offset geometry never painted over the
        // south backdrop (capture cap15 sampled exact flat
        // background below the diamond). Canvas fills the canvas
        // rect in canvas coordinates — geometry cannot drift.
        Canvas { context, size in
            let stops: [Gradient.Stop] = [0.0, 0.55, 0.75, 0.9, 1.0].map { r in
                Gradient.Stop(color: Color(hex: "16202B")
                                .opacity(FogField.vignetteOpacity(radius: r)),
                              location: CGFloat(r))
            }
            // Elliptical: squash the context so a circular radial
            // gradient reaches all four diamond vertices evenly.
            context.scaleBy(x: 1, y: 0.5)
            context.fill(
                Path(CGRect(x: 0, y: 0, width: size.width,
                            height: size.height * 2)),
                with: .radialGradient(
                    Gradient(stops: stops),
                    center: CGPoint(x: size.width / 2, y: size.height),
                    startRadius: 0, endRadius: size.width / 2))
        }
        .frame(width: WorldMapGeometry.width,
               height: WorldMapGeometry.projectedHeight)
    }

    // MARK: - Near-wilds resource nodes (markers, not buttons)

    /// One resource-node marker (round 4): a small grounded sprite,
    /// no disc, no ring, no name — the old 52pt coloured disc + name
    /// was a labelled element on every node and the name duplicated
    /// the wilds' own labels. The name still shows on tap (the
    /// picker's node detail). Gated on showDetail (zoom >= 0.45) so
    /// the world zoom stays clean. World-zoom lane: the marker is a
    /// small building sprite (lumber/quarry/farm/goldmint, Lv 1),
    /// NOT a flat iOS SF Symbol — tree.fill / mountain.2.fill /
    /// leaf.fill / dollarsign.circle.fill read as UI glyphs in the
    /// painted world (the yellow $ disc was visible in wilds; the
    /// "grey cart" occluding the NE tower was mountain.2.fill).
    private func resourceNodeMarker(_ node: (name: String, sprite: BuildingKey, point: CGPoint)) -> some View {
        let p = WorldMapGeometry.project(node.point)
        return Group {
            if showDetail {
                worldImage(ThemePack.active.buildingSprite(node.sprite, level: 1),
                           fallback: RoundedRectangle(cornerRadius: 4).fill(Color(hex: "8A6F45")),
                           width: 28, height: 28)
                    .offset(x: p.x - 14, y: p.y - 28)
            }
        }
    }

    /// Near-wilds resource nodes, in cell coordinates (projected by
    /// the layer). Around the capital, in the near wilds.
    private var resourceNodes: [(name: String, sprite: BuildingKey, point: CGPoint)] {
        [
            ("Lumber Camp", .lumber, CGPoint(x: 48, y: 40)),
            ("Lumber Camp", .lumber, CGPoint(x: 48, y: 72)),
            ("Quarry", .quarry, CGPoint(x: 56, y: 24)),
            ("Farmstead", .farm, CGPoint(x: 80, y: 56)),
            ("Gold Vein", .goldmint, CGPoint(x: 88, y: 64)),
            ("Quarry", .quarry, CGPoint(x: 88, y: 80)),
            ("Farmstead", .farm, CGPoint(x: 72, y: 80)),
            ("Gold Vein", .goldmint, CGPoint(x: 96, y: 48)),
        ]
    }

    // MARK: - Capital district

    /// The district is one button (open the City tab) on the World Map
    /// tab, and a set of selectable buildings on the City tab — where
    /// building info is contextual, only after selection.
    ///
    /// The district itself is the tap target (review §6(c)): the whole
    /// Capital diamond, not a "Capital" pill over the Citadel sprite.
    /// A diamond Shape filled with a near-invisible colour + a
    /// high-priority tap gesture (not a Button): a Button inside the
    /// scaled ScrollView does not reliably fire (CI runs 48290609287
    /// through 48341050804), and the near-invisible fill keeps the
    /// shape hittable where Color.clear would not be. The diamond's
    /// corners are wilds, not district, so only the district is
    /// tappable. "Capital" appears only as the expansion-strip stage
    /// label — no marker on the map, none overlapping the Citadel.
    ///
    /// The centre must be on screen when tapped: the test zooms to
    /// the City preset and settles first (CI runs 48302943892 +
    /// 48310048123: a district tap whose centre is off-screen
    /// misses). The small central marker existed for that reason; the
    /// polygon replaces it because the district itself is the target.
    /// Dispatch one canvas tap (Claude #3): the pure pick resolves
    /// the canvas point to a building, a den, the district, or open
    /// ground. Dens node Buttons stay AND the pick fires — setting
    /// selectedNode twice is idempotent. On the World tab there is
    /// no building selection, so any district tap opens the city.
    private func handleCanvasTap(at location: CGPoint) {
        let buildings = districtBuildings.map { b in
            (id: b.id, cell: (Double(b.cell.x), Double(b.cell.y)),
             footprint: (Double(b.footprint.width), Double(b.footprint.height)))
        }
        let nodes = game.nodes.map { n in
            let p = densPoint(gridX: n.x, gridY: n.y)
            return (id: n.id, point: (Double(p.x), Double(p.y)))
        }
        // In build mode the pick runs WITHOUT the sprite margin
        // (DistrictGrid.pick spriteMargin: false): the build grid is
        // the cell picker, and the margin claims empty cells next to
        // buildings — a tap on empty cell (60,62) unprojects ~0.7
        // cells off-centre, inside the farm's margin, and opened the
        // farm's sheet instead of the Build sheet (CI 48673272866
        // testCityHUD). Exact footprints still select buildings.
        switch DistrictGrid.pick(canvasPoint: (Double(location.x), Double(location.y)),
                                 buildings: buildings, nodes: nodes,
                                 spriteMargin: !buildMode) {
        case .building(let id):
            if let b = districtBuildings.first(where: { $0.id == id }),
               let select = onSelectBuilding {
                select(b)
            } else {
                onOpenCity()
            }
        case .node(let id):
            if let n = game.nodes.first(where: { $0.id == id }) {
                selectedNode = n
            }
        case .district(let cell):
            if buildMode {
                onSelectCell?(CGPoint(x: cell.x, y: cell.y))
            } else if onSelectBuilding == nil {
                onOpenCity()
            }
        case .ground(let cell):
            if buildMode {
                onSelectCell?(CGPoint(x: cell.x, y: cell.y))
            }
        case .none:
            break
        }
    }

    /// The district tap target (World Map tab only): a real, hittable
    /// anchor at the district centre, carrying the
    /// worldmap-city-district identifier so the retention test's
    /// district tap still lands. The tap itself is handled by the
    /// canvas pick (Claude #3) — this view carries no gesture; a
    /// tap on it falls through to the canvas, which picks the
    /// district centre cell and opens the city. The centre point
    /// (4096,2048) is the Citadel's ground point, at the bottom edge
    /// of the Citadel sprite's frame, so the hit test lands here,
    /// not on the sprite.
    /// It must be a genuine hit target, not a 1x1 clear view: a 1x1
    /// Color.clear is not hit-testable, and the Citadel sprite drawn
    /// above it covers its centre, so it could never be hittable and
    /// the camera/render gate (waitForMapReady) failed (CI 48454717194).
    /// 64x64 canvas points (~19pt at World zoom, ~42pt at City zoom),
    /// a nearly-invisible fill so it hit-tests without drawing, drawn
    /// above the buildings so nothing covers it. It carries no gesture,
    /// so taps still reach the canvas pick — Citadel taps inside its
    /// area are resolved to the building by the pick, as before.
    @ViewBuilder
    private var districtTapDiamond: some View {
        if onSelectBuilding == nil {
            let centre = WorldMapGeometry.project(CGPoint(x: WorldMapGeometry.capital.midX,
                                                          y: WorldMapGeometry.capital.midY))
            Color.white.opacity(0.01)
                .frame(width: 64, height: 64)
                .contentShape(Rectangle())
                .offset(x: centre.x - 32, y: centre.y - 32)
                .accessibilityIdentifier("worldmap-city-district")
                .accessibilityLabel("Capital district — open your city")
                .accessibilityAddTraits(.isButton)
        }
    }

    /// A diamond (the projected shape of a cell rect) as a Shape —
    /// the district's tap target.
    struct DiamondShape: Shape {
        func path(in rect: CGRect) -> Path {
            var p = Path()
            p.move(to: CGPoint(x: rect.midX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
            p.closeSubpath()
            return p
        }
    }

    /// An art image stretched to exactly fill its frame (no
    /// letterbox — the frame IS the tile's box, so the art must fill
    /// it, not fit inside it), or the fallback when the asset is
    /// missing. `worldImage` (scaledToFit) is wrong here: a tile
    /// whose aspect differs from its frame by 3% would letterbox a
    /// visible gap at every joint.
    private func artImage(_ assetName: String?, fallback: some View, width: CGFloat, height: CGFloat) -> some View {
        Group {
            if let name = assetName, UIImage(named: name) != nil {
                Image(decorative: name).resizable()
            } else {
                fallback
            }
        }
        .frame(width: width, height: height)
    }

    /// The north-edge backdrop (Gap 2, art wiring): sky band +
    /// mountains panorama + 3 clouds, in canvas coordinates behind
    /// the Frost Dens (north of the district), fading into the
    /// terrain via the art's own transparent lower edges. No flat
    /// full-screen gradient — that was explicitly ruled out. Drawn
    /// above the terrain, below the objects, so the den outposts sit
    /// IN FRONT of the mountains. Static positions (deterministic
    /// captures); the life layer's drifting code clouds are separate.
    /// Cloud 4 is NOT wired: it is a byte-identical duplicate of
    /// cloud 3 (MD5 confirmed) — only 3 unique clouds exist.
    /// Placement: the mountains sit just north of the dens so their
    /// peaks (in-image y 100–300) land at canvas y ~1700–1910 —
    /// inside the Frost Dens camera's window (zoom 0.45, centre
    /// (5888,2176), window top y 1730) as well as at World zoom.
    /// The first placement (mountains y 1250–2000) put the peaks
    /// above the Dens window, so the wilds capture showed only green
    /// terrain north of the dens.
    /// Edge fade (pickup, CI 48715742547): the panorama art fades to
    /// transparent at its BOTTOM (mist) but its LEFT/RIGHT edges are
    /// straight cuts — at World zoom the sky/mountains panel read as
    /// a pasted rectangle with a hard vertical edge against the green
    /// field (canvas x≈1660 in the zoomed-out capture). The sky band
    /// and mountains each get a horizontal alpha-gradient mask so
    /// their side edges dissolve into the terrain instead of cutting
    /// it; the mask is per-image (in the image's own frame) because
    /// the children are offset outside the ZStack's bounds and a
    /// mask on the ZStack would clip them. Clouds are soft already
    /// and are left unmasked.
    /// Panel B (world-zoom lane): the backdrop covered the north-east
    /// only — the north-west edge was bare green meeting the HUD.
    /// A second panel mirrors panel A (.scaleEffect(x: -1)) so the
    /// mountain motif does not repeat. The panels CROSS-FADE at the
    /// joint (panel B drawn over panel A, fading out across it):
    /// the original butt joint at full opacity showed a visible
    /// mist step at canvas x 4600 in the city captures — mirroring
    /// flips the slope sign, so the mist line kinks at the joint
    /// even though the edge columns match. Panel B is NOT a
    /// stretch of panel A (a 1.74x horizontal stretch visibly
    /// softens it); B is widened 13% only to carry the fade tail.
    private var northBackdrop: some View {
        ZStack(alignment: .topLeading) {
            // Panel A (east): opaque leading, fade trailing (outer
            // east edge). Drawn first so panel B's fade tail blends
            // over it at the joint.
            artImage(ThemePack.active.terrain("skyBand"), fallback: Color.clear,
                     width: 3400, height: 700)
                .mask(backdropEdgeFade(fadeLeading: false, fadeTrailing: true))
                .offset(x: 4400, y: 1400)
            artImage(ThemePack.active.terrain("mountains"), fallback: Color.clear,
                     width: 3000, height: 750)
                .mask(backdropEdgeFade(fadeLeading: false, fadeTrailing: true))
                .offset(x: 4600, y: 1600)
            // Panel B (west), mirrored: sky (1000,1400) 3800x700,
            // mountains (1600,1600) 3400x750. Fades at both edges:
            // leading into the west field, trailing across panel A
            // (sky tail 4344-4800, mountains tail 4592-5000).
            artImage(ThemePack.active.terrain("skyBand"), fallback: Color.clear,
                     width: 3800, height: 700)
                .scaleEffect(x: -1, y: 1)
                .mask(backdropEdgeFade(fadeLeading: true, fadeTrailing: true))
                .offset(x: 1000, y: 1400)
            artImage(ThemePack.active.terrain("mountains"), fallback: Color.clear,
                     width: 3400, height: 750)
                .scaleEffect(x: -1, y: 1)
                .mask(backdropEdgeFade(fadeLeading: true, fadeTrailing: true))
                .offset(x: 1600, y: 1600)
            artImage(ThemePack.active.terrain("cloud01"), fallback: Color.clear,
                     width: 600, height: 300)
                .offset(x: 4800, y: 1500)
            artImage(ThemePack.active.terrain("cloud02"), fallback: Color.clear,
                     width: 700, height: 350)
                .offset(x: 5900, y: 1560)
            artImage(ThemePack.active.terrain("cloud03"), fallback: Color.clear,
                     width: 550, height: 275)
                .offset(x: 7000, y: 1480)
            // Panel B clouds (west sky).
            artImage(ThemePack.active.terrain("cloud02"), fallback: Color.clear,
                     width: 650, height: 325)
                .offset(x: 3200, y: 1500)
            artImage(ThemePack.active.terrain("cloud01"), fallback: Color.clear,
                     width: 600, height: 300)
                .offset(x: 2200, y: 1560)
        }
        .allowsHitTesting(false)
    }

    /// Horizontal alpha gradient for the backdrop panels: fully
    /// transparent at a fading side edge, opaque across the middle
    /// 76% and at a butting edge. Applied per-image (see
    /// northBackdrop). The fade is ~400pt on a 3400pt sky band and
    /// ~360pt on the 3000pt mountains — the panel's side cuts
    /// dissolve into the terrain instead of reading as a pasted
    /// rectangle. A panel butts its neighbour at full opacity on the
    /// joint side (fadeLeading/fadeTrailing false).
    private func backdropEdgeFade(fadeLeading: Bool, fadeTrailing: Bool) -> some View {
        LinearGradient(stops: [
            .init(color: fadeLeading ? .clear : .black, location: 0),
            .init(color: .black, location: 0.12),
            .init(color: .black, location: 0.88),
            .init(color: fadeTrailing ? .clear : .black, location: 1),
        ], startPoint: .leading, endPoint: .trailing)
    }

    /// The stone wall ring (art wiring, Gap 1) — the commissioned
    /// tile set, replacing the round-4 flat-sandstone placeholder.
    /// Straight runs are the plain mid-segment crop of
    /// wall_straight_tileable.png (x 720–1030, between the shield
    /// piers), sheared from the art's ~0.34 slope to the game's 2:1
    /// (0.5) slope and rendered as emberfall_wall_run_v (up-right)
    /// / _u (down-right, flipped). The full tileable file does NOT
    /// tile clean — towers at both ends + transparent edge gaps —
    /// so the crop is the tile (seam proof in the art-wiring notes:
    /// 4-tile composite, top edge continuous within 3px at 2x,
    /// inside the merlons' natural height variation). Tiles
    /// butt-joint (8 equal tiles per edge), so no segment overlaps
    /// and no stub. Corner towers use wall_corner_tower.png, mid-run
    /// towers wall_midrun_tower.png, the south gatehouse
    /// gatehouse_south.png (open arch — the road shows through it).
    /// The separate banner_ember_01–04 files and
    /// wall_straight_banner_variant.png are registered in the theme
    /// as alternates, NOT wired: the gatehouse + corner towers +
    /// mid-run tower already carry ember-gold-on-dark-red banners
    /// baked in, and overlaying more would double them.
    /// The FAR runs (north + east edges) draw behind the buildings;
    /// the NEAR runs (south + west edges) draw in front
    /// (districtFront), so the wall occludes correctly both sides of
    /// the enclosure (v2 Priority 4). The old 18-segment wooden
    /// fence cage (prop-fence.png) is retired — the concept's
    /// district is stone-walled, and the fence read as a cage.
    private var districtBase: some View {
        let r = WorldMapGeometry.capital
        return ZStack(alignment: .topLeading) {
            // District floor: the backdrop panels extend to canvas
            // y 2350, south of the district north vertex (y 1824),
            // so their mist washed over the interior — buildings
            // floated on fog instead of ground (city captures,
            // CI 48732215746). Repaint the interior diamond in the
            // field's olive over the mist, under the walls; the
            // plaza, crop rows, border props and buildings draw
            // after and give it detail. The concept's interior is
            // green ground, never mist.
            Path { p in
                p.move(to: WorldMapGeometry.project(CGPoint(x: r.minX + 1, y: r.minY + 1)))
                p.addLine(to: WorldMapGeometry.project(CGPoint(x: r.maxX - 1, y: r.minY + 1)))
                p.addLine(to: WorldMapGeometry.project(CGPoint(x: r.maxX - 1, y: r.maxY - 1)))
                p.addLine(to: WorldMapGeometry.project(CGPoint(x: r.minX + 1, y: r.maxY - 1)))
                p.closeSubpath()
            }
            .fill(Color(hex: "7A8448"))
            // Same ground grain as the field, clipped to the floor
            // diamond, so the interior is textured ground and not a
            // flat plate against the grained field outside.
            Image(uiImage: GroundGrain.image)
                .resizable()
                .frame(width: WorldMapGeometry.width, height: WorldMapGeometry.projectedHeight)
                .mask(Path { p in
                    p.move(to: WorldMapGeometry.project(CGPoint(x: r.minX + 1, y: r.minY + 1)))
                    p.addLine(to: WorldMapGeometry.project(CGPoint(x: r.maxX - 1, y: r.minY + 1)))
                    p.addLine(to: WorldMapGeometry.project(CGPoint(x: r.maxX - 1, y: r.maxY - 1)))
                    p.addLine(to: WorldMapGeometry.project(CGPoint(x: r.minX + 1, y: r.maxY - 1)))
                    p.closeSubpath()
                }.fill(Color.black))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            // The stone plaza redrawn over the floor (the terrain-ops
            // plaza sits under the backdrop mist and the floor).
            wobbledCellEllipse(at: CGPoint(x: 63.5, y: 63.5), radiusX: 3.2, radiusY: 3.2, seed: 61)
                .fill(Color(hex: "8A8C83").opacity(0.55))
            // North edge (u-direction), behind the buildings: 8 equal
            // butt-jointed art tiles from the NW tower to the NE
            // tower. Runs meet AT the corner towers — the old 3.6-cell
            // segments ran 2 cells past each corner, so the south +
            // east runs crossed in an X at the SE corner (follow-up
            // capture, gate crop) — the academy sat on that crossing,
            // not on the gate. And the round-4-artwiring runs started
            // 0.6 cells short of each corner, leaving a green wedge
            // the corner tower's narrow shaft could not cover (the
            // tower's stubs cover only the top ~18pt of the wall's
            // 40pt at the joint) — the vertex crops prove it. Runs
            // now start/end AT the corner point: the two tiles share
            // the corner's vertical edge exactly, so the ring is
            // closed and the tower sits on the joint, not in a gap.
            wallRunTiles(from: CGPoint(x: r.minX + 1, y: r.minY + 1),
                         to: CGPoint(x: r.maxX - 1, y: r.minY + 1), tiles: 8)
            // East edge (v-direction), behind the buildings — NO skip:
            // the east gate is closed in round 4.
            wallRunTiles(from: CGPoint(x: r.maxX - 1, y: r.minY + 1),
                         to: CGPoint(x: r.maxX - 1, y: r.maxY - 1), tiles: 8)
            wallTower(at: CGPoint(x: r.minX + 1, y: r.minY + 1), kind: .corner)
            wallTower(at: CGPoint(x: r.maxX - 1, y: r.minY + 1), kind: .corner)
            wallTower(at: CGPoint(x: 64, y: r.minY + 1), kind: .midrun)
            wallTower(at: CGPoint(x: r.maxX - 1, y: 64), kind: .midrun)
        }
    }

    /// The NEAR wall runs: south edge (u-direction) and west edge
    /// (v-direction), drawn AFTER the buildings so they overlap the
    /// sprites in front of the enclosure. Gate break at the south
    /// gate (64,72), where the gatehouse stands.
    private var districtFront: some View {
        let r = WorldMapGeometry.capital
        return ZStack(alignment: .topLeading) {
            // South edge (u-direction), in front — the gate stays open
            // for the gatehouse: the runs end at the gatehouse towers
            // (tile stops 63.3 / 64.7, from the towers' bases spanning
            // ~62.4–63.3 / 64.7–65.6), so the tile ends tuck under the
            // towers and the road passes through the open arch. The
            // old [62, 66] skip is gone: the art's towers sit 1.94
            // cells apart, not 4 — keeping [62, 66] would leave a
            // 40pt hole east of the gatehouse.
            wallRunTiles(from: CGPoint(x: r.minX + 1, y: r.maxY - 1),
                         to: CGPoint(x: 63.3, y: r.maxY - 1), tiles: 3)
            wallRunTiles(from: CGPoint(x: 64.7, y: r.maxY - 1),
                         to: CGPoint(x: r.maxX - 1, y: r.maxY - 1), tiles: 3)
            // Gate shoulders (world-zoom lane): the gatehouse is a
            // rigid frontal image on an iso plane, so the south run's
            // top edge sits ~39pt above the towers' stone tops at the
            // shoulders — a grass step. Two 1-cell v-jogs step the
            // wall down to the towers, filling the gap; they draw
            // before the gatehouse, so the gatehouse paints over them
            // where its towers are opaque and their stone shows
            // through the image's transparent sky above the towers.
            // Placed 0.3 cells clear of the road through the arch
            // (west jog ends at x 3830, the road's left edge is 3827).
            wallSegment(from: CGPoint(x: 62.7, y: r.maxY - 1),
                        to: CGPoint(x: 62.7, y: r.maxY))
            wallSegment(from: CGPoint(x: 65.0, y: r.maxY - 1),
                        to: CGPoint(x: 65.0, y: r.maxY))
            // West edge (v-direction), in front — meets the corners
            // (see the north edge note: runs start AT the corner).
            wallRunTiles(from: CGPoint(x: r.minX + 1, y: r.minY + 1),
                         to: CGPoint(x: r.minX + 1, y: r.maxY - 1), tiles: 8)
            wallTower(at: CGPoint(x: r.minX + 1, y: r.maxY - 1), kind: .corner)
            wallTower(at: CGPoint(x: r.maxX - 1, y: r.maxY - 1), kind: .corner)
            wallTower(at: CGPoint(x: r.minX + 1, y: 64), kind: .midrun)
            gatehouse
        }
    }

    /// Buildings whose footprint intersects the near wall ring, drawn
    /// AFTER the wall so the wall does not bisect them (see
    /// DistrictObject.frontOfWall). In ground-y order, as in
    /// districtObjects.
    private var districtFrontObjects: some View {
        ZStack(alignment: .topLeading) {
            ForEach(districtObjects.filter { $0.frontOfWall }) { obj in
                if let b = obj.building {
                    buildingView(b.view, ground: b.ground, size: b.size)
                }
            }
        }
    }

    /// Tiles along one wall edge, butt-jointed: `tiles` equal tiles
    /// from cell `a` to cell `b` (one axis varies). The tile art is
    /// stretched to each tile's box — the stonework scale varies by
    /// ~12% between the 1.8-cell south tiles and the 1.675-cell
    /// standard tiles, invisible at game scale.
    private func wallRunTiles(from a: CGPoint, to b: CGPoint, tiles: Int) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(0..<tiles, id: \.self) { i in
                let f0 = CGFloat(i) / CGFloat(tiles)
                let f1 = CGFloat(i + 1) / CGFloat(tiles)
                wallSegment(from: CGPoint(x: a.x + (b.x - a.x) * f0, y: a.y + (b.y - a.y) * f0),
                            to: CGPoint(x: a.x + (b.x - a.x) * f1, y: a.y + (b.y - a.y) * f1))
            }
        }
    }

    /// One wall run segment, drawn with the commissioned tile art in
    /// the segment's bounding-box frame (the tile PNG is rendered at
    /// exactly the tile's aspect, so it fills the frame). u-runs go
    /// down-right (pb.x > pa.x) — the _u tile's base runs top-left
    /// to bottom-right; v-runs go up-right — the _v tile. The wall
    /// is 40pt tall (same as the placeholder), so the frame is
    /// drop + 40 tall. Fallback (asset missing): the old flat
    /// sandstone block, drawn in the frame's own coordinates.
    private func wallSegment(from a: CGPoint, to b: CGPoint) -> some View {
        let pa = WorldMapGeometry.project(a), pb = WorldMapGeometry.project(b)
        let h: CGFloat = 40
        let uRun = pb.x >= pa.x
        let w = abs(pb.x - pa.x), drop = abs(pb.y - pa.y)
        let frame = CGRect(x: min(pa.x, pb.x), y: min(pa.y, pb.y) - h,
                           width: w, height: drop + h)
        return artImage(ThemePack.active.worldProp(uRun ? "wallRunU" : "wallRunV"),
                        fallback: wallSegmentFallback(width: w, height: frame.height, uRun: uRun),
                        width: frame.width, height: frame.height)
            .offset(x: frame.minX, y: frame.minY)
    }

    /// Flat-sandstone fallback for one wall segment, in the frame's
    /// own coordinates: the base edge is the frame's bottom diagonal
    /// (the ground line), the top edge 40pt above it.
    private func wallSegmentFallback(width w: CGFloat, height h: CGFloat, uRun: Bool) -> some View {
        let drop = h - 40
        var block = Path()
        if uRun {
            block.move(to: CGPoint(x: 0, y: 40))
            block.addLine(to: CGPoint(x: w, y: h))
            block.addLine(to: CGPoint(x: w, y: drop))
            block.addLine(to: CGPoint(x: 0, y: 0))
        } else {
            block.move(to: CGPoint(x: 0, y: h))
            block.addLine(to: CGPoint(x: w, y: 40))
            block.addLine(to: CGPoint(x: w, y: 0))
            block.addLine(to: CGPoint(x: 0, y: drop))
        }
        block.closeSubpath()
        return ZStack {
            block.fill(Color(hex: "C9A86A"))
            block.stroke(Color(hex: "8A6F45"), lineWidth: 2)
        }
    }

    private enum WallTowerKind { case corner, midrun }

    /// A wall tower with the commissioned art: the corner tower
    /// (two banners, stubs both directions — it joins two runs) or
    /// the mid-run tower (one banner). The art is stretched to fill
    /// its frame exactly (4% squash, invisible); the stone base
    /// bottom is at 0.802 (corner) / 0.838 (mid-run) of the image
    /// height, so the frame is offset to land the stone base on the
    /// ground point (the grass tufts below it hang onto the terrain
    /// in front — grass on grass). Corner towers are 56×78: at
    /// 46×64 the shaft read as a miniature hut in the vertex crops
    /// (the shaft is narrow relative to its stubs) — 56 wide gives
    /// the shaft presence and the stubs overlap the run tiles by
    /// ~0.9 cells, anchoring the joint. Mid-run towers stay 46×64:
    /// they sit ON a run, not at a joint, and read fine there.
    /// Fallback (asset missing): the old flat-sandstone pier, drawn
    /// in the frame.
    private func wallTower(at cell: CGPoint, kind: WallTowerKind) -> some View {
        let p = WorldMapGeometry.project(cell)
        let baseFrac: CGFloat = kind == .corner ? 0.802 : 0.838
        let frameH: CGFloat = kind == .corner ? 78 : 64
        let frameW: CGFloat = kind == .corner ? 56 : 46
        let yOff = p.y - frameH * baseFrac
        return artImage(ThemePack.active.worldProp(kind == .corner ? "wallCornerTower" : "wallMidrunTower"),
                        fallback: wallTowerFallback(width: frameW, height: frameH),
                        width: frameW, height: frameH)
            .offset(x: p.x - frameW / 2, y: yOff)
    }

    /// Flat-sandstone fallback for a tower, in its frame.
    private func wallTowerFallback(width w: CGFloat = 46, height h: CGFloat = 64) -> some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 3).fill(Color(hex: "B89762"))
                .frame(width: w, height: h)
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { _ in
                    Rectangle().fill(Color(hex: "B89762")).frame(width: 10, height: 8)
                }
            }
            .offset(x: 4, y: 0)
            Rectangle().fill(Color(hex: "8A6F45")).frame(width: w, height: 6)
                .offset(y: h - 6)
        }
    }

    /// The south gatehouse with the commissioned art:
    /// gatehouse_south.png, 128×96 — two braziers, an arched stone
    /// gateway with a portcullis hint, ember banners. The arch
    /// opening is TRANSPARENT below the portcullis (alpha 0 at the
    /// arch centre from y≈600 down), so the road shows through the
    /// open arch — the round-4 follow-up's floating dark rectangle
    /// is gone. The stone-base bottom is at 0.855 of the image
    /// height (y=928/1086); it is anchored at gate.y + 9 (raised 15pt
    /// from gate.y + 24 in the world-zoom lane — the towers' stone
    /// tops sat ~39pt below the south run's top edge at the west
    /// shoulder, a grass step; raising closes ~15pt of it while the
    /// base stays below the gate's ground point and the road still
    /// crosses the arch's lower opening). The road passes through the
    /// arch gap: the gatehouse is a rigid frontal image, so its towers
    /// sit 1.94 cells apart (braziers at 422/1124 of 1448) — the
    /// south runs end at 63.3 / 64.7 to tuck under them (see
    /// districtFront), and two 1-cell v-jog shoulders step the wall
    /// down to the towers. Fallback (asset missing): the old
    /// placeholder gatehouse, unchanged (two towers at (62,72)/(66,72),
    /// sloped lintel, dark doorway grounded at the gate).
    private var gatehouse: some View {
        let gate = WorldMapGeometry.project(CGPoint(x: 64, y: 72))
        // Group: the two branches are different concrete View
        // types, so a bare if/else cannot unify them under
        // `some View` — the Group's view builder produces one
        // _ConditionalContent type.
        return Group {
            if let name = ThemePack.active.worldProp("gatehouseSouth"), UIImage(named: name) != nil {
                Image(decorative: name).resizable()
                    .frame(width: 128, height: 96)
                    .offset(x: gate.x - 64, y: gate.y - 73)
            } else {
                gatehousePlaceholder
            }
        }
    }

    private var gatehousePlaceholder: some View {
        let left = WorldMapGeometry.project(CGPoint(x: 62, y: 72))
        let right = WorldMapGeometry.project(CGPoint(x: 66, y: 72))
        let gate = WorldMapGeometry.project(CGPoint(x: 64, y: 72))
        var lintel = Path()
        lintel.move(to: CGPoint(x: left.x + 23, y: left.y - 64))
        lintel.addLine(to: CGPoint(x: right.x - 23, y: right.y - 64))
        lintel.addLine(to: CGPoint(x: right.x - 23, y: right.y - 64 - 12))
        lintel.addLine(to: CGPoint(x: left.x + 23, y: left.y - 64 - 12))
        lintel.closeSubpath()
        return ZStack(alignment: .topLeading) {
            wallTower(at: CGPoint(x: 62, y: 72), kind: .midrun)
            wallTower(at: CGPoint(x: 66, y: 72), kind: .midrun)
            lintel.fill(Color(hex: "C9A86A"))
            Rectangle().fill(Color(hex: "2E1B0E"))
                .frame(width: 40, height: 52)
                .offset(x: gate.x - 20, y: gate.y - 52)
        }
    }

    /// Depth sorting: district objects (buildings + border props) draw
    /// in ascending ground-y order, so nearer objects overlap farther
    /// ones — the painter's algorithm for the tilted plane.
    /// `frontOfWall`: a building whose footprint intersects the NEAR
    /// wall ring (west u=57, south v=71) renders after districtFront
    /// (see districtFrontObjects) — drawn in the base layer the wall
    /// bisects it (the goldmint's footprint 56-58 is centred on the
    /// wall line). The north/east walls are in districtBase (behind),
    /// so they never bisect.
    private struct DistrictObject: Identifiable {
        let id: String
        let groundY: CGFloat
        let building: (view: BuildingView, ground: CGPoint, size: CGFloat)?
        let prop: (kind: ScatterKind, point: CGPoint, scale: CGFloat)?
        let frontOfWall: Bool
    }

    /// One object in the global depth sort (Claude A2.9): scatter
    /// props, district objects, resource nodes, dens nodes, the
    /// brazier and the farm crop rows all draw in ONE ground-Y-sorted
    /// layer, so a tree south of the Citadel overlaps it and a den
    /// north of a farm sits behind it. Only the district wall keeps
    /// its far/near split (districtBase / districtFront) and the
    /// build grid stays on top in build mode.
    private struct WorldObject: Identifiable {
        let id: String
        let groundY: CGFloat
        /// Projected ground x (scatter culling; 0 for kinds that
        /// always render).
        let groundX: CGFloat
        enum Kind {
            case scatter(kind: ScatterKind, point: CGPoint)
            case district(DistrictObject)
            case resource(index: Int)
            case dens(NodeView)
            case brazier
            case crops
        }
        let kind: Kind
    }

    /// Memoized wilds scatter (other-guys r2 optimisation spike,
    /// cheap reduction): the 340 deterministic scatter objects were
    /// rebuilt on every body evaluation. They are pure functions of
    /// fixed rects + hash seeds, so compute once per process.
    private static let scatterObjects: [WorldObject] = {
        var objs: [WorldObject] = []
        // Wilds scatter (was scatterLayer): same deterministic points.
        // Follow-up: counts raised and three new rects added — the
        // round-4 captures show bare green between the district and
        // the frame edge in every direction. New rects are placed
        // clear of the road polylines (west road ends (32,52); the
        // alliance road ends (116,104); the dens branch runs x=96).
        // World-zoom lane: 134 -> 340 staged (Claude Tier B). .pine
        // is OUT of the four temperate rects (it maps to the frost
        // asset emberfall_tree_pine_frost — snow-capped conifers in
        // summer-green field); .basalt is IN every temperate rect
        // (the concept's grey rocky outcrops in the green field,
        // zero by construction before). Counts 8-14 -> 22-26, plus
        // four new rects at 24, all clear of the road polylines.
        let scatterSpecs: [(rect: CGRect, count: Int, kinds: [ScatterKind], ring: Bool)] = [
            (WorldMapGeometry.frostDens, 12, [.pine, .snowRock], true),
            (WorldMapGeometry.frostfront, 12, [.pine, .snowRock], false),
            (WorldMapGeometry.alliance, 22, [.oak, .oak, .blossom, .bush, .basalt], false),
            (WorldMapGeometry.thawWar, 12, [.burnt, .basalt], false),
            (CGRect(x: 72, y: 48, width: 8, height: 24), 22, [.bush, .grass, .basalt], false),
            (CGRect(x: 8, y: 8, width: 40, height: 24), 24, [.oak, .oak, .bush, .basalt], false),
            // World-wide wilds scatter: the World zoom must show trees
            // in every direction, not just around the district (CI
            // 48505294011). Sparse, clear of the district and the
            // road lines.
            (CGRect(x: 8, y: 48, width: 40, height: 48), 26, [.oak, .oak, .bush, .basalt], false),
            (CGRect(x: 40, y: 96, width: 48, height: 24), 24, [.oak, .oak, .bush, .grass, .basalt], false),
            (CGRect(x: 100, y: 48, width: 20, height: 40), 24, [.oak, .oak, .bush, .basalt], false),
            (CGRect(x: 8, y: 96, width: 32, height: 32), 22, [.oak, .oak, .bush, .grass, .basalt], false),
            (CGRect(x: 72, y: 108, width: 40, height: 20), 22, [.oak, .oak, .blossom, .bush, .basalt], false),
            (CGRect(x: 104, y: 64, width: 24, height: 24), 22, [.oak, .oak, .bush, .grass, .basalt], false),
            (CGRect(x: 48, y: 8, width: 52, height: 24), 24, [.oak, .oak, .bush, .basalt], false),
            (CGRect(x: 40, y: 76, width: 16, height: 20), 24, [.oak, .oak, .bush, .basalt], false),
            (CGRect(x: 8, y: 32, width: 32, height: 16), 24, [.oak, .oak, .bush, .basalt], false),
            (CGRect(x: 88, y: 108, width: 28, height: 20), 24, [.oak, .oak, .bush, .grass, .basalt], false),
        ]
        for (si, spec) in scatterSpecs.enumerated() {
            let pts = spec.ring ? Self.scatterRingPoints(in: spec.rect, count: spec.count, kinds: spec.kinds)
                                : Self.scatterFullPoints(in: spec.rect, count: spec.count, kinds: spec.kinds)
            for (pi, pt) in pts.enumerated() {
                let g = WorldMapGeometry.project(pt.point)
                objs.append(WorldObject(id: "s-\(si)-\(pi)",
                                        groundY: g.y, groundX: g.x,
                                        kind: .scatter(kind: pt.kind, point: pt.point)))
            }
        }
        return objs
    }()

    private static var worldObjectsCache: (key: String, objs: [WorldObject])?

    private var worldObjects: [WorldObject] {
        // Signature cache (r3): per-second republish must not
        // re-copy + re-sort ~380 objects when nothing structural
        // changed. Key = buildings + nodes + mode/origin.
        // Slice 9 r10 fix: key must cover everything districtObjects
        // reads — the grass accent gate (zoom) and building geometry
        // (interior-prop footprint yield), not just id/level/state.
        // Without them a cache built zoomed-out permanently omitted
        // grass props after zooming in.
        let key = districtBuildings.map {
                "\($0.id):\($0.level):\($0.state):\($0.cell.x),\($0.cell.y):\($0.footprint.width)x\($0.footprint.height)"
            }.joined(separator: ",")
            + "|" + game.nodes.map { "\($0.id):\($0.defeated):\($0.kind.rawValue):\($0.generation):\($0.respawnAt?.timeIntervalSince1970 ?? 0)" }.joined(separator: ",")
            + "|\(game.mode == .offline)|\(game.mapOriginX),\(game.mapOriginY)|\(showTerrainAccents)"
        if let cache = Self.worldObjectsCache, cache.key == key { return cache.objs }
        var objs = Self.scatterObjects
        // District objects (buildings + border props). Front-of-wall
        // buildings render in districtFrontObjects, after the wall,
        // so they are not drawn here.
        for obj in districtObjects where !obj.frontOfWall {
            objs.append(WorldObject(id: obj.id, groundY: obj.groundY, groundX: 0, kind: .district(obj)))
        }
        // Near-wilds resource nodes.
        for (i, node) in resourceNodes.enumerated() {
            objs.append(WorldObject(id: "r-\(i)",
                                    groundY: WorldMapGeometry.project(node.point).y,
                                    groundX: 0,
                                    kind: .resource(index: i)))
        }
        // Frost dens nodes.
        for node in game.nodes {
            let p = WorldMapGeometry.project(densPoint(gridX: node.x, gridY: node.y))
            objs.append(WorldObject(id: "n-\(node.id)", groundY: p.y, groundX: 0, kind: .dens(node)))
        }
        // Brazier in front of the Citadel.
        objs.append(WorldObject(id: "brazier", groundY: brazierPoint.y, groundX: 0, kind: .brazier))
        // Farm crop rows, south of the farm — wired here (was dead code).
        if let g = groundPoint(for: .farm) {
            objs.append(WorldObject(id: "crops", groundY: g.y + 60, groundX: 0, kind: .crops))
        }
        let sorted = objs.sorted { $0.groundY < $1.groundY }
        Self.worldObjectsCache = (key, sorted)
        return sorted
    }

    private var worldObjectsLayer: some View {
        // Scatter culls to the settled visible rect + a 600pt margin
        // (covers camera-animation travel, so no pop-in at the frame
        // edge). 340 always-on Image layers saturated the CI
        // simulator's software compositor — suite 25m -> 35m, march
        // test flaked, GameFlow timed out (CI 48732215746).
        // In-frame visuals are unchanged; only off-screen props skip
        // rendering. District/resource/dens/brazier/crops always
        // render (few, and receipt-relevant).
        let cull = visibleWorldRect.insetBy(dx: -600, dy: -600)
        return ZStack(alignment: .topLeading) {
            ForEach(worldObjects) { obj in
                switch obj.kind {
                case .scatter(let kind, let point):
                    if cull.contains(CGPoint(x: obj.groundX, y: obj.groundY)) {
                        KeyedStaticLayer(key: showTerrainAccents) {
                            scatterProp(kind, at: point, wild: true)
                        }.equatable().accessibilityHidden(true)
                        .allowsHitTesting(false) // props never block den/building taps
                    }
                case .district(let d):
                    if let b = d.building {
                        buildingView(b.view, ground: b.ground, size: b.size)
                    } else if let pr = d.prop {
                        KeyedStaticLayer(key: showTerrainAccents) {
                            scatterProp(pr.kind, at: pr.point, scale: pr.scale)
                        }.equatable().accessibilityHidden(true)
                        .allowsHitTesting(false)
                    }
                case .resource(let i):
                    resourceNodeMarker(resourceNodes[i])
                case .dens(let node):
                    densNodeButton(node)
                case .brazier:
                    brazierProp.accessibilityHidden(true).allowsHitTesting(false)
                case .crops:
                    cropRows.accessibilityHidden(true).allowsHitTesting(false)
                }
            }
        }
    }

    private var districtObjects: [DistrictObject] {
        var objs: [DistrictObject] = []
        for b in districtBuildings {
            let g = WorldMapGeometry.project(WorldMapGeometry.groundPoint(for: b))
            let size = WorldMapGeometry.displaySize(type: b.type, level: b.level)
            // Front-of-wall: the footprint intersects the near wall
            // ring (west u=57, south v=71) — the wall tile is centred
            // on the ring cell, spanning ~0.5 cells either side.
            let fp = b.footprint
            let west = b.cell.x < 57.5 && b.cell.x + fp.width > 56.5
            let south = b.cell.y < 71.5 && b.cell.y + fp.height > 70.5
            objs.append(DistrictObject(id: "b-\(b.id)", groundY: g.y,
                                       building: (b, g, size), prop: nil,
                                       frontOfWall: west || south))
        }
        // No .blossom here: pink spring on an autumn district.
        // Slice 7/8: 14 -> 28 -> 44 props; the district read as empty
        // grass between buildings. Same deterministic hashes for
        // the first 14, so existing props do not reshuffle.
        // Slice 13: oak 1/3 -> 1/4 (orange canopy dominated the
        // slice-12 capture vs the mock's green/snow edges); bush
        // carries the density. r14: 44 -> 40 so accents-off
        // visible count holds at 30, not 33 (r15 pine5+oak5+bush20; slice15 pine10+oak5+bush15).
        // Slice 14: border oak -> existing frost pine (mock
        // snow-conifer edge; same count, reviewed in-game sprite).
        let kinds: [ScatterKind] = [.pine, .bush, .grass, .pine, .bush, .oak, .grass, .bush] // slice15 pine10+oak5+bush15, accents-off visible 30
        for i in 0..<40 {
            let p = Self.scatterHash(i * 17 + 3, in: WorldMapGeometry.capital)
            let cx = WorldMapGeometry.capital.midX, cy = WorldMapGeometry.capital.midY
            let dx = (p.x - cx) / max(1, WorldMapGeometry.capital.width / 2)
            let dy = (p.y - cy) / max(1, WorldMapGeometry.capital.height / 2)
            let m = max(abs(dx), abs(dy))
            // Border props clamp to 0.42 (cell 70.7, inside the wall),
            // never 0.48: 0.48 x 16 = 7.68 from centre puts props at
            // cells 56.32-71.68, ON the wall line by construction —
            // the systematic cause of tower occlusion, reproducing on
            // every reseed. The final clamp keeps both branches off
            // the ring cells 57/71.
            let pushed: CGPoint = m > 0.55 ? p : CGPoint(
                x: cx + dx * WorldMapGeometry.capital.width * 0.42,
                y: cy + dy * WorldMapGeometry.capital.height * 0.42)
            let q = CGPoint(x: min(max(pushed.x, 57.5), 70.5),
                            y: min(max(pushed.y, 57.5), 70.5))
            let kind = kinds[i % kinds.count]
            if kind == .grass && !showTerrainAccents { continue }
            // Slice 10: deterministic size variation — uniform
            // 50/64pt props read as a planted garden (slice-9
            // capture), not a lived-in district.
            // Slice 13: +~18% scale for canopy coverage without
            // new views. r14 per-kind: bush base is largest
            // (72pt) so it scales down, pine/oak keep full scale —
            // buildings stay dominant like the mock.
            let kindScale: CGFloat = (kind == .pine || kind == .oak) ? 1 : (kind == .bush ? 0.8 : 0.9)
            let scale = (0.92 + CGFloat((i * 37) % 31) / 100) * kindScale
            objs.append(DistrictObject(id: "p-\(i)", groundY: WorldMapGeometry.project(q).y,
                                       building: nil, prop: (kind, q, scale), frontOfWall: false))
        }
        // Slice 9: fresh-district density. The border band above
        // leaves a new realm (lone Citadel) an empty grass diamond.
        // Interior props use the same reviewed oak/bush/grass
        // sprites on deterministic hashes, and yield automatically:
        // any prop inside a building footprint (+1 cell margin) is
        // skipped, so building up clears its own ground. Existing
        // border props do not reshuffle.
        // r10 M1/M2: sample the interior rect directly (clamping a
        // wider sample piles props onto the wall lines), and keep
        // props off the ring road/spurs/gate stem and stone plaza,
        // not just off buildings.
        let buildings = districtBuildings
        let interior = CGRect(x: 58, y: 58, width: 12, height: 12)
        let internalRoads = Array(Self.roadPolylines[4...11])
        func segmentDistance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
            let vx = b.x - a.x, vy = b.y - a.y
            let len2 = vx * vx + vy * vy
            let t = len2 == 0 ? 0 : min(1, max(0, ((p.x - a.x) * vx + (p.y - a.y) * vy) / len2))
            let dx = p.x - (a.x + t * vx), dy = p.y - (a.y + t * vy)
            return (dx * dx + dy * dy).squareRoot()
        }
        // Slice 10: denser, clustered, varied — still only the
        // reviewed oak/bush/grass sprites. 72 primary candidates
        // with a minimum separation (no piles), weighted away
        // from oak (the orange canopy dominated slice 9), each
        // accepted primary may carry a smaller bush/grass
        // companion so growth reads in clusters. Every prop —
        // primary or companion — passes the same building/plaza/
        // road clearance, so building up still clears its ground.
        func clearOfDistrict(_ q: CGPoint) -> Bool {
            guard q.x >= 57.8, q.x <= 70.2, q.y >= 57.8, q.y <= 70.2 else { return false }
            let onBuilding = buildings.contains { b in
                q.x >= b.cell.x - 1 && q.x <= b.cell.x + b.footprint.width + 1
                    && q.y >= b.cell.y - 1 && q.y <= b.cell.y + b.footprint.height + 1
            }
            let plazaDx = q.x - 63.5, plazaDy = q.y - 63.5
            let onPlaza = (plazaDx * plazaDx + plazaDy * plazaDy).squareRoot() < 3.6
            let onRoad = internalRoads.contains { line in
                zip(line, line.dropFirst()).contains {
                    segmentDistance(q, $0.0, $0.1) < 0.8
                }
            }
            return !onBuilding && !onPlaza && !onRoad
        }
        let interiorKinds: [ScatterKind] = [.bush, .grass, .oak, .bush, .grass] // r16: mock interior is orange oak/shrub; snow pines stay border/outside
        // r11: positions reserve gate-independently — grass is
        // filtered only at emit, so crossing zoom 0.28 never
        // reshuffles bush/oak or drops a bush companion whose
        // primary is grass. Companions separation-check against
        // every other reserved prop (clusters, not piles).
        var primaries: [CGPoint] = []
        var companions: [CGPoint] = []
        for i in 0..<72 {
            let q = Self.scatterHash(i * 31 + 7, in: interior)
            guard clearOfDistrict(q) else { continue }
            guard primaries.allSatisfy({ hypot($0.x - q.x, $0.y - q.y) >= 0.58 }) else { continue }
            let kind = interiorKinds[i % interiorKinds.count]
            primaries.append(q)
            if kind != .grass || showTerrainAccents {
                // Slice 13: +~15% interior scale, same count.
                let scale = (kind == .oak ? 0.94 : 0.8) + CGFloat((i * 29) % 34) / 100
                objs.append(DistrictObject(id: "ip-\(i)", groundY: WorldMapGeometry.project(q).y,
                                           building: nil, prop: (kind, q, scale), frontOfWall: false))
            }
            // Companion cluster prop beside each primary.
            let angle = CGFloat((i * 47) % 360) * .pi / 180
            let dist = 0.55 + CGFloat((i * 13) % 31) / 100
            let c = CGPoint(x: q.x + cos(angle) * dist, y: q.y + sin(angle) * dist)
            guard clearOfDistrict(c) else { continue }
            guard primaries.dropLast().allSatisfy({ hypot($0.x - c.x, $0.y - c.y) >= 0.42 }),
                  companions.allSatisfy({ hypot($0.x - c.x, $0.y - c.y) >= 0.38 }) else { continue }
            companions.append(c)
            let companion: ScatterKind = i % 3 == 0 ? .grass : .bush
            if companion == .grass && !showTerrainAccents { continue }
            let companionScale = 0.62 + CGFloat((i * 19) % 27) / 100 // slice13 +~19%
            objs.append(DistrictObject(id: "ipc-\(i)", groundY: WorldMapGeometry.project(c).y,
                                       building: nil, prop: (companion, c, companionScale),
                                       frontOfWall: false))
        }
        return objs.sorted { $0.groundY < $1.groundY }
    }

    @ViewBuilder
    private func buildingView(_ b: BuildingView, ground: CGPoint, size: CGFloat) -> some View {
        // The block itself is NOT an accessibility element when it is
        // wrapped in a Button: .accessibilityElement(children:.combine)
        // on the inner block made the block (which has no action) the
        // AX element, shadowing the Button, so a tap on the Citadel
        // activated the block and never fired the Button (CI
        // 48493188743 — receipt ready, camera settled, Button
        // hittable, tap synthesized, still no sheet). A Button is
        // already a single accessibility element that combines its
        // content, so the identifier/label go on the Button and the
        // inner block stays a plain view. (The .combine is kept only
        // on the World route, where there is no Button.)
        let block = BuildingBlock(key: b.type, level: b.level, size: size)
        if let select = onSelectBuilding {
            // A real Button, not just the button trait: the canvas
            // pick alone never fired for a building tap (CI 48476106535
            // — the Citadel existed and was hittable, the tap
            // synthesized, but no sheet ever opened), while the build
            // grid cells and den nodes — real Buttons — tap fine. The
            // canvas pick stays as the backup for taps on the sprite
            // outside the Button's frame; both paths select the same
            // building, so a double fire is idempotent.
            let alpha = ThemePack.active.buildingAlpha(b.type, level: b.level)
            Button(action: { select(b) }) {
                block
            }
            .buttonStyle(.plain)
            // Slice12: hit area = visible alpha bbox, not full square
            // (196 Citadel square stole Farm/Lumber taps).
            .contentShape(Rectangle().path(in: CGRect(x: alpha.minX * size, y: alpha.minY * size + (1 - alpha.maxY) * size, // pivotShift
                                                       width: max(24, (alpha.maxX - alpha.minX) * size),
                                                       height: max(24, (alpha.maxY - alpha.minY) * size))))
            // Slice 8: offset on the Button itself (like densNodeButton),
            // not inside the label. Offset inside left the Button's
            // layout/AX frame at the canvas origin, so the Citadel
            // existed but was never hittable (GameFlow gate).
            .offset(x: ground.x - size / 2, y: ground.y - size)
            .accessibilityIdentifier("worldmap-building-\(b.type.rawValue)")
            .accessibilityLabel("\(ThemePack.active.building(b.type).name), level \(b.level)")
        } else {
            block
                .offset(x: ground.x - size / 2, y: ground.y - size)
                .accessibilityElement(children: .combine)
        }
    }

    /// The build grid: cell borders show ONLY in build/move mode.
    /// The grid is per-CELL (16x16 cells of the capital district),
    /// not per-plot — placement is free-form on footprints (Claude
    /// A2.7/D1). Tapping a cell selects the building whose footprint
    /// contains it, or offers to build on it. Each cell is a
    /// 64x32-projected diamond; the button's hit area is the diamond
    /// itself (contentShape), so adjacent cells' bounding boxes —
    /// which overlap — never steal a tap.
    private var buildGridLayer: some View {
        ZStack(alignment: .topLeading) {
            ForEach(0..<256, id: \.self) { i in
                let u = 56 + i % 16, v = 56 + i / 16
                let cell = CGPoint(x: u, y: v)
                let top = WorldMapGeometry.project(cell)
                let building = districtBuildings.first { b in
                    let f = b.footprint
                    return DistrictGrid.footprintContains(cell: (Double(u), Double(v)),
                                                          origin: (Double(b.cell.x), Double(b.cell.y)),
                                                          footprint: (Double(f.width), Double(f.height)))
                }
                Button(action: {
                    if let b = building { onSelectBuilding?(b) } else { onSelectCell?(cell) }
                }) {
                    cellDiamond
                        .fill((building != nil ? Color(hex: "E9AD51") : Color.white)
                            .opacity(building != nil ? 0.18 : 0.06))
                        .overlay(cellDiamond.stroke(Color.white.opacity(0.45), lineWidth: 1))
                        .frame(width: 64, height: 32)
                }
                .buttonStyle(.plain)
                .contentShape(cellDiamond)
                .offset(x: top.x - 32, y: top.y)
                // .accessibilityElement(children:.combine): the cell's
                // own identifier must be the element's — without it a
                // plain Button inside the canvas reported the canvas
                // identifier and app.buttons["city-cell-<u>-<v>"] never
                // matched (CI 48447443754 testCityHUD), the same
                // mechanism the building blocks already work around.
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("city-cell-\(u)-\(v)")
                .accessibilityLabel(building.map {
                    "\(ThemePack.active.building($0.type).name), level \($0.level)"
                } ?? "Empty cell")
            }
        }
        // The ZStack-level identifier hid the per-cell identifiers:
        // every cell button reported 'city-build-grid' instead of
        // 'city-cell-<u>-<v>' (CI run 48296964822). The grid needs no
        // identifier — the cell buttons carry their own.
    }

    /// One district cell as a diamond path (64x32 in its frame).
    private var cellDiamond: Path {
        var p = Path()
        p.move(to: CGPoint(x: 32, y: 0))
        p.addLine(to: CGPoint(x: 64, y: 16))
        p.addLine(to: CGPoint(x: 32, y: 32))
        p.addLine(to: CGPoint(x: 0, y: 16))
        p.closeSubpath()
        return p
    }

    // MARK: - Frost dens nodes (live march targets)

    /// One dens node button (Claude A2.9): drawn inside the global
    /// depth sort, so it sorts against trees, buildings and resource
    /// nodes by ground Y like everything else.
    /// A frost-den node: a rendered outpost, not a UI pin. The
    /// commissioned den-outpost sprite (theme props key "den-outpost",
    /// wired in the JSON) renders; the interim code-drawn icy mound
    /// below is the fallback if the asset is missing — a place with a
    /// cave mouth, not a blue circle with a snowflake glyph (round-1
    /// capture (c)). Round 4: the sprite renders at ~76pt (the
    /// concept's outposts are ~1.0x a building) and the Lv pill is
    /// GONE — the level already shows in the march composer, and the
    /// pill was a labelled element on every den.
    private func densNodeButton(_ node: NodeView) -> some View {
        let point = WorldMapGeometry.project(densPoint(gridX: node.x, gridY: node.y))
        // Kingdom slice 4: the landmark settlement reads bigger
        // than a den and carries its name on the map (concept
        // top-right holding); other holdings get a name plate
        // too. Slice 7: holdings wear the reviewed buildings-v3
        // holding sprites (r3 MATCH/wire) instead of reusing the
        // campaign den sprite — Rimehold the rime camp, the
        // Galebreak watch the glacier watch, the remaining
        // holdings the frost outpost. Campaign dens keep the
        // den-outpost sprite, so a holding reads as a settlement
        // and a den as a den.
        let size: CGFloat = node.kind == .landmark ? 116 : 76
        let holdingProp: String? = switch node.id {
        case "holding-rimehold": "holding-rime-camp"
        case "holding-galebreak": "holding-glacier-watch"
        case "holding-tomekeeper", "holding-hollowmere": "holding-frost-outpost"
        default: node.holdingName == nil ? nil : "holding-frost-outpost"
        }
        // Holding sprites are wide (254x144 @2x); give them a
        // wide frame so scaledToFit does not shrink them into
        // the square den footprint.
        let width: CGFloat = holdingProp == nil ? size : size * 1.76
        let renewing = node.defeated && node.respawnAt != nil
        return Button(action: { selectedNode = node }) {
            ZStack(alignment: .top) {
                worldImage(ThemePack.active.worldProp(holdingProp ?? "den-outpost"),
                           fallback: denMound(node: node),
                           width: width, height: size)
                .frame(width: width, height: size)
                if let holding = node.holdingName {
                    // Counter-scale the plate (r6): fixed canvas
                    // points are illegible at world zoom, so the
                    // landmark name holds ~15 screen points.
                    Text(renewing ? "\(holding) · renewing" : holding)
                        .font(.system(size: min(64, (node.kind == .landmark ? 15 : 12)
                                                / max(zoomScale, 0.2)),
                                      weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Color(hex: "1F1812").opacity(0.82))
                        .cornerRadius(7)
                        .offset(y: -6)
                        .fixedSize()
                }
            }
            .frame(width: width, height: size)
        }
        .buttonStyle(.plain)
        .disabled(node.defeated)
        .opacity(node.defeated ? 0.5 : 1)
        .offset(x: point.x - width / 2, y: point.y - size / 2)
        .accessibilityIdentifier("worldmap-node-\(node.id)")
        .accessibilityLabel(nodeAccessibilityLabel(node))
    }

    private func nodeAccessibilityLabel(_ node: NodeView) -> String {
        let name = node.holdingName ?? node.name
        var label = "\(name), level \(node.level)"
        if node.kind == .landmark { label += ", frontier landmark" }
        if let role = node.role { label += ", \(role) holding" }
        if node.defeated {
            if let at = node.respawnAt {
                label += ", renewing, back in \(fmtCountdown(to: at))"
            } else {
                label += ", cleared"
            }
        }
        return label
    }

    /// Interim frost-den outpost (code-drawn, pending the
    /// commissioned sprite): an icy mound with a dark cave mouth, a
    /// snow cap and icicles, grounded on a flat base. Replaced by the
    /// den-outpost sprite when the art lands — do not call this final.
    private func denMound(node: NodeView) -> some View {
        ZStack(alignment: .topLeading) {
            // Icy mound, flat base at the bottom of the frame.
            Ellipse()
                .fill(LinearGradient(
                    gradient: Gradient(colors: [Color(hex: "EAF6FD"), Color(hex: "7DD3FC")]),
                    startPoint: .top, endPoint: .bottom))
                .frame(width: 52, height: 36)
                .offset(x: 2, y: 18)
            // Snow cap over the mound's top.
            Ellipse().fill(Color.white.opacity(0.9))
                .frame(width: 40, height: 12)
                .offset(x: 8, y: 16)
            // Icicles hanging from the mound's upper edge.
            Triangle().fill(Color.white).frame(width: 5, height: 8)
                .rotationEffect(.degrees(180)).offset(x: 12, y: 24)
            Triangle().fill(Color.white).frame(width: 4, height: 6)
                .rotationEffect(.degrees(180)).offset(x: 26, y: 22)
            Triangle().fill(Color.white).frame(width: 5, height: 7)
                .rotationEffect(.degrees(180)).offset(x: 40, y: 24)
            // Dark cave mouth, centre-bottom of the mound.
            Ellipse().fill(Color(hex: "1F2937"))
                .frame(width: 18, height: 12)
                .offset(x: 19, y: 34)
            if node.defeated {
                Image(systemName: "checkmark").font(.system(size: 14)).bold()
                    .foregroundColor(.white)
                    .offset(x: 24, y: 34)
            }
        }
        .frame(width: 56, height: 56)
    }

    // MARK: - Animated life (positions, fed to the TimelineView layer)

    /// The measured roof apex of a building sprite (v2 Priority 4):
    /// the alpha bbox's midX/minY, in canvas coordinates, accounting
    /// for the ground-pivot shift. Chimneys, flags and the windmill
    /// anchor here — never a guessed offset above the frame top.
    private func roofApexPoint(for type: BuildingKey, level: Int, ground: CGPoint, size: CGFloat) -> CGPoint {
        let alpha = ThemePack.active.buildingAlpha(type, level: level)
        let pivotShift = (1 - alpha.maxY) * size
        return CGPoint(x: ground.x - size / 2 + (alpha.minX + alpha.maxX) / 2 * size,
                       y: ground.y - size + pivotShift + alpha.minY * size)
    }

    /// Every building with a chimney smokes (MAP-SPEC §6): every
    /// building in the district gets a slight, continuous smoke puff
    /// from its roof apex. The life layer keeps the puffs slight.
    private var chimneyPoints: [CGPoint] {
        districtBuildings.map { b in
            let g = WorldMapGeometry.project(WorldMapGeometry.groundPoint(for: b))
            let size = WorldMapGeometry.displaySize(type: b.type, level: b.level)
            return roofApexPoint(for: b.type, level: b.level, ground: g, size: size)
        }
    }

    private var windmillPoint: CGPoint {
        guard let g = groundPoint(for: .lumber),
              let lumber = districtBuildings.first(where: { $0.type == .lumber }) else {
            // Lumber ground point (cell 68,58), isometric: (4160, 1872).
            return CGPoint(x: 4160, y: 1872)
        }
        let size = WorldMapGeometry.displaySize(type: .lumber, level: lumber.level)
        return roofApexPoint(for: .lumber, level: lumber.level, ground: g, size: size)
    }

    /// (Removed, world-zoom lane: the flat orange pennants read as
    /// diagrammatic markers. The Citadel's baked flag remains.)
    private var brazierPoint: CGPoint {
        // Citadel ground point (cell 62,62), isometric: (4096, 2032).
        let c = groundPoint(for: .citadel) ?? CGPoint(x: 4096, y: 2032)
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

    /// The river band (for the moving shimmer): the geometry's
    /// projected bounding box of the diagonal river strip.
    private var riverBand: CGRect { WorldMapGeometry.riverBand }

    /// The frozen pond's centre (for the glint).
    private var pondPoint: CGPoint {
        WorldMapGeometry.project(WorldMapGeometry.pondCell)
    }

    /// The patrol marches the capital road to the dens and back
    /// (cell waypoints, projected) — out the south gate since round 4.
    private var patrolRoad: [CGPoint] {
        Self.densApproachCells.map { WorldMapGeometry.project($0) }
    }

    /// Pennants of the equipped earned banner along the north
    /// wall line (slice 5). Plain walls when none equipped.
    @ViewBuilder
    private var equippedBannerPennants: some View {
        if let banner = EarnedCosmetics.banner(id: game.equippedBanner) {
            let from = wallPatrol.from
            let to = wallPatrol.to
            ZStack(alignment: .topLeading) {
                ForEach(0..<5, id: \.self) { i in
                    let f = CGFloat(i) / 4
                    let x = from.x + (to.x - from.x) * f
                    let y = from.y + (to.y - from.y) * f
                    ZStack(alignment: .topLeading) {
                        // Pole/pennant in canvas units, sized to
                        // the buildings (76-130): the first cut
                        // (150 pole, 110x58 cloth) read as sails
                        // dwarfing the district (CI 48879623981
                        // captures, read personally).
                        Rectangle().fill(Color(hex: "4A3A28"))
                            .frame(width: 4, height: 56)
                        PennantShape()
                            .fill(Color(hex: banner.clothHex))
                            .overlay(PennantShape().stroke(
                                Color(hex: banner.trimHex), lineWidth: 2))
                            .frame(width: 44, height: 24)
                            .offset(x: 4, y: 3)
                    }
                    .offset(x: x - 2, y: y - 56)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier("worldmap-equipped-banner")
            .accessibilityLabel("\(banner.name) flying on your walls")
        }
    }

    /// Walls patrol: guards walking the north wall line (cells).
    private var wallPatrol: (from: CGPoint, to: CGPoint) {
        (WorldMapGeometry.project(CGPoint(x: WorldMapGeometry.capital.minX + 2,
                                          y: WorldMapGeometry.capital.minY + 1)),
         WorldMapGeometry.project(CGPoint(x: WorldMapGeometry.capital.maxX - 2,
                                          y: WorldMapGeometry.capital.minY + 1)))
    }

    /// Active marches as (road waypoints, progress, composition) for
    /// the dots: the top 3 types by count plus the real total. The
    /// life layer renders up to 2 role figures per march (v2 Priority
    /// 6: the old code dropped role composition and drew one default
    /// infantry figure per march) with the real-count badge — the
    /// count is the actual troop count, never the number of figures.
    private var marchDots: [(path: [CGPoint], progress: Double, composition: [(TroopType, Int)], troops: Int)] {
        let now = Date()
        return game.marches.compactMap { m in
            let total = m.arrivesAt.timeIntervalSince(m.departsAt)
            guard total > 0 else { return nil }
            // Kingdom slice 4: the return leg walks the dot home
            // (progress 1 → 0 over arrivesAt→returnsAt) instead
            // of parking it on the target until it vanishes.
            let progress: Double
            if m.status == "returning", let returnsAt = m.returnsAt,
               returnsAt > m.arrivesAt {
                let back = now.timeIntervalSince(m.arrivesAt)
                    / returnsAt.timeIntervalSince(m.arrivesAt)
                progress = min(1, max(0, 1 - back))
            } else {
                progress = min(1, max(0, now.timeIntervalSince(m.departsAt) / total))
            }
            let target = WorldMapGeometry.project(densPoint(gridX: m.tx, gridY: m.ty))
            let composition = m.troops.sorted { $0.value > $1.value }.prefix(3).map { ($0.key, $0.value) }
            return (Self.densApproachCells.map { WorldMapGeometry.project($0) } + [target],
                    progress, composition, m.troops.values.reduce(0, +))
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
/// dust and scaffolding, per-building activity (drills, runes,
/// guards, patrols), the patrol marching the capital road, the dots
/// of marches in flight, and drifting clouds. Driven by wall-clock
/// time so two screenshots seconds apart differ. The flat orange
/// pennants, worker dots, cart rectangle and mint glow were removed
/// (world-zoom lane) — placeholder activity geometry, not life.
struct WorldMapLife: View {
    let t: Double
    let chimneys: [CGPoint]
    let windmill: CGPoint
    let brazier: CGPoint
    let dust: CGPoint?
    let scaffold: CGPoint?
    let lumber: CGPoint?
    let barracks: CGPoint?
    let academy: CGPoint?
    let citadel: CGPoint?
    let patrolRoad: [CGPoint]
    let wallPatrol: (from: CGPoint, to: CGPoint)
    let marches: [(path: [CGPoint], progress: Double, composition: [(TroopType, Int)], troops: Int)]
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
            // Flags REMOVED (world-zoom lane): the flat orange
            // pennants (Triangle + pole) read as diagrammatic
            // markers, not waving flags. The Citadel's baked flag
            // in its sprite remains; no code-drawn pennants.
            // Windmill turning over the Lumber Mill: one rev per 6s.
            // Tapered lattice sails, not solid bars: each sail is
            // narrow at the hub and wide at the tip, with cross-slats,
            // and the sweep is 52pt — the old 76pt solid bars read as
            // a giant tan X crossing the whole mill (round-1 capture
            // (b)). A support beam grounds the hub on the mill's roof.
            ZStack {
                Rectangle().fill(Color(hex: "8A6A45")).frame(width: 5, height: 24)
                    .offset(y: 12)
                ForEach(0..<4, id: \.self) { i in
                    ZStack(alignment: .top) {
                        WindmillSail()
                            .fill(Color(hex: "C89B5E"))
                            .frame(width: 10, height: 26)
                        WindmillSail()
                            .stroke(Color(hex: "8A6A45"), lineWidth: 1)
                            .frame(width: 10, height: 26)
                        // Cross-slats across the sail (widths follow
                        // the taper: narrower lower down).
                        Rectangle().fill(Color(hex: "8A6A45").opacity(0.7))
                            .frame(width: 8, height: 1.5).offset(y: 6)
                        Rectangle().fill(Color(hex: "8A6A45").opacity(0.7))
                            .frame(width: 6, height: 1.5).offset(y: 14)
                    }
                    .frame(width: 10, height: 26)
                    .offset(y: -13)
                    .rotationEffect(.degrees(t * 60 + Double(i) * 90), anchor: .bottom)
                }
                Circle().fill(Color(hex: "8A6A45")).frame(width: 12, height: 12)
                Circle().fill(Color(hex: "FBBF24")).frame(width: 5, height: 5)
            }
            .offset(x: windmill.x - 7, y: windmill.y - 7)
            // Saw blade spinning at the Mill (lumber), with logs.
            // It sits at the workbench by the logs now — the old
            // y-96 put it floating above the roof (CI 48505294011).
            if let lumber {
                ZStack {
                    Circle().fill(Color(hex: "9AA3AD")).frame(width: 26, height: 26)
                    ForEach(0..<4, id: \.self) { i in
                        Rectangle().fill(Color(hex: "6B7280")).frame(width: 3, height: 26)
                            .rotationEffect(.degrees(t * 180 + Double(i) * 45))
                    }
                    Circle().fill(Color(hex: "5A3A22")).frame(width: 8, height: 8)
                }
                .offset(x: lumber.x - 13, y: lumber.y - 26)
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
            // Construction: scaffolding over the build in progress —
            // vertical posts + horizontal planks ONLY, never crossing
            // diagonals. The old ±45° cross read as a stray "X" over
            // the building next door (review §6(d) — the X is the
            // scaffold, not a fence; the fence art has no diagonals).
            if let scaffold {
                ZStack(alignment: .topLeading) {
                    Rectangle().fill(Color(hex: "8A6A45")).frame(width: 4, height: 70)
                    Rectangle().fill(Color(hex: "8A6A45")).frame(width: 4, height: 70)
                        .offset(x: 56)
                    Rectangle().fill(Color(hex: "8A6A45")).frame(width: 60, height: 4)
                        .offset(y: 8)
                    Rectangle().fill(Color(hex: "8A6A45")).frame(width: 60, height: 4)
                        .offset(y: 33)
                    Rectangle().fill(Color(hex: "8A6A45")).frame(width: 60, height: 4)
                        .offset(y: 58)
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
            // Farm harvesters REMOVED (world-zoom lane): two flat
            // orange circles with white rings read as placeholder
            // worker dots, not people working the rows.
            // Quarry cart REMOVED (world-zoom lane): the grey
            // rectangle + two wheels read as a placeholder cart, not
            // a quarry cart.
            // Mint furnace glow REMOVED (world-zoom lane): the flat
            // orange breathing ellipse reads as a placeholder glow,
            // not a furnace.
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
            // March arrows + the march's own roles leading each march
            // in flight (v2 Priority 6): up to 2 role figures from
            // the march's real composition, plus the real-count badge.
            // The count is the actual troop count, never the number
            // of figures drawn.
            ForEach(Array(marches.enumerated()), id: \.offset) { marchIdx, m in
                Path { p in
                    guard let first = m.path.first else { return }
                    p.move(to: first)
                    for pt in m.path.dropFirst() { p.addLine(to: pt) }
                }
                .stroke(Color(hex: "FF7A29"), style: StrokeStyle(lineWidth: 3, dash: [8, 6]))
                let pos = pointAlongPolyline(m.path, m.progress * polylineLength(m.path))
                ZStack {
                    HStack(spacing: 2) {
                        ForEach(Array(m.composition.prefix(2).enumerated()), id: \.offset) { figIdx, entry in
                            TroopFigure(index: marchIdx * 10 + figIdx, role: entry.0)
                        }
                    }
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
        // The fence line is diagonal on screen (u changes, so both
        // projected coordinates change) — interpolate BOTH, or the
        // guards slide horizontally instead of walking the fence
        // (v2 Priority 4: the old code held y fixed).
        let p = (t.truncatingRemainder(dividingBy: 20)) / 20
        let pp = p < 0.5 ? p * 2 : 2 - p * 2
        let pos = pointAlongPolyline([wallPatrol.from, wallPatrol.to], pp * polylineLength([wallPatrol.from, wallPatrol.to]))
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
/// One soldier (review §6(h)): a single Inferno uniform (orange
/// tunic) with per-soldier variation — plume colour, skin tone, shield
/// shape, scale — hashed from the index, so the same soldier always
/// looks the same. Role variants give distinct silhouettes: infantry
/// (shield + spear), archers (bow + quiver), cavalry (mounted),
/// siege (trebuchet). The count label next to a formation is the real
/// troop count, not the number of figures drawn. `scale` renders the
/// figure larger (the layout frame scales with it, so formations stay
/// aligned): scale 4 makes a foot soldier ~72pt tall.
///
/// The figure is drawn as a real soldier, not pictogram geometry:
/// helmet with plume, face with visor, belted tunic, shoulder pads,
/// two arms, two legs with boots, and a proper weapon per role — so
/// at lab scale it reads as a person who can move, not a sad shape
/// (CI 48505294011). Layout is absolute in the natural frame
/// (topLeading), so every part lands where it is drawn.
struct TroopFigure: View {
    let index: Int
    var role: TroopType = .infantry
    var scale: CGFloat = 1
    /// Sprite tier (1 = the tier-1 look). The commissioned troop
    /// sprites (theme troops key "<role>/<tier>", wired in the JSON)
    /// render; the pictogram below is the fallback when a role/tier
    /// has no sprite (siege has none — do not call the pictogram final).
    var tier: Int = 1

    /// Natural size in points (cavalry is taller: horse + rider).
    private var naturalSize: CGSize {
        switch role {
        case .cavalry: return CGSize(width: 16, height: 24)
        case .siege: return CGSize(width: 16, height: 18)
        default: return CGSize(width: 14, height: 18)
        }
    }

    /// A heater shield (flat top, curved sides, pointed bottom).
    private struct HeaterShield: Shape {
        func path(in rect: CGRect) -> Path {
            var p = Path()
            p.move(to: CGPoint(x: rect.minX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.55))
            p.addQuadCurve(to: CGPoint(x: rect.midX, y: rect.maxY),
                           control: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.85))
            p.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.55),
                           control: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.85))
            p.closeSubpath()
            return p
        }
    }

    var body: some View {
        let h = UInt64(index &* 2654435761) ^ 0x9E3779B97F4A7C15
        let vary = 0.9 + 0.1 * CGFloat(h % 3)
        if let sprite = ThemePack.active.troopSprite(type: role, tier: tier) {
            // Per-soldier variation in the sprite branch: ±10% scale
            // AND facing (half the squad mirrors), hashed from the
            // index — so the same soldier always looks the same. The
            // old branch varied only scale, so the fixture's "every
            // soldier different" overstated it. The pictogram fallback
            // varies plume/skin/shield; the sprite art has no
            // per-soldier plume/skin, so facing + scale is the honest
            // variation here.
            let flip = (h >> 2) % 2 == 0
            Image(decorative: sprite).resizable().scaledToFit()
                .frame(width: naturalSize.width, height: naturalSize.height)
                .scaleEffect(x: (flip ? -1 : 1) * vary, y: vary)
                .scaleEffect(scale)
                .frame(width: naturalSize.width * scale, height: naturalSize.height * scale)
        } else {
        let plume = [Color(hex: "FF7A29"), Color(hex: "FBBF24"),
                     Color(hex: "E9AD51"), Color(hex: "BD6332")][Int(h >> 4) % 4]
        let skin = [Color(hex: "E8B98A"), Color(hex: "C98A5A"),
                    Color(hex: "8A5A3B")][Int(h >> 8) % 3]
        let roundShield = (h >> 12) % 2 == 0
        let tunic = Color(hex: "FF7A29")
        let tunicDark = Color(hex: "D95F16")
        let leather = Color(hex: "5A3A22")
        let leatherDark = Color(hex: "2E1B0E")
        let steel = Color(hex: "9AA3AD")
        let steelDark = Color(hex: "6B7280")
        let gold = Color(hex: "FBBF24")
        ZStack(alignment: .topLeading) {
            if role == .cavalry { horse(leather: leather, leatherDark: leatherDark, tunic: tunic, gold: gold) }
            if role == .siege { trebuchet(leather: leather, leatherDark: leatherDark, steel: steel) }
            // Legs + boots (foot soldiers and the siege crew; the
            // rider's leg is drawn with the horse).
            if role != .cavalry {
                let legX: CGFloat = role == .siege ? 9.5 : 4.5
                Rectangle().fill(leather).frame(width: 2, height: 5).offset(x: legX, y: 12.5)
                Rectangle().fill(leather).frame(width: 2, height: 5).offset(x: legX + 3, y: 12.5)
                Rectangle().fill(leatherDark).frame(width: 2.5, height: 1.5).offset(x: legX - 0.25, y: 16.5)
                Rectangle().fill(leatherDark).frame(width: 2.5, height: 1.5).offset(x: legX + 2.75, y: 16.5)
            }
            // Belted tunic + shoulder pads.
            let torsoX: CGFloat = role == .cavalry ? 6 : (role == .siege ? 9 : 3)
            let torsoW: CGFloat = role == .cavalry ? 4 : 8
            let torsoY: CGFloat = role == .cavalry ? 6 : 6
            RoundedRectangle(cornerRadius: 2).fill(tunic)
                .frame(width: torsoW, height: 7).offset(x: torsoX, y: torsoY)
            RoundedRectangle(cornerRadius: 1).fill(tunicDark)
                .frame(width: torsoW, height: 1.5).offset(x: torsoX, y: torsoY + 5)
            Rectangle().fill(leatherDark).frame(width: torsoW, height: 1.5).offset(x: torsoX, y: torsoY + 4)
            Rectangle().fill(gold).frame(width: 1.5, height: 1.5).offset(x: torsoX + torsoW / 2 - 0.75, y: torsoY + 4)
            if role != .cavalry {
                Circle().fill(gold).frame(width: 2.5, height: 2.5).offset(x: torsoX - 1, y: torsoY - 0.5)
                Circle().fill(gold).frame(width: 2.5, height: 2.5).offset(x: torsoX + torsoW - 1.5, y: torsoY - 0.5)
            }
            // Head: face with visor slit, steel helm, plume.
            let headX: CGFloat = role == .cavalry ? 6.75 : (role == .siege ? 9.75 : 4)
            let headY: CGFloat = role == .cavalry ? 1.5 : 1
            Circle().fill(skin).frame(width: 6, height: 6).offset(x: headX, y: headY)
            Rectangle().fill(leatherDark).frame(width: 4, height: 1).offset(x: headX + 1, y: headY + 2.5)
            RoundedRectangle(cornerRadius: 3).fill(steel)
                .frame(width: 7, height: 3.5).offset(x: headX - 0.5, y: headY - 1)
            Rectangle().fill(steelDark).frame(width: 8, height: 1).offset(x: headX - 1, y: headY + 2)
            Triangle().fill(plume).frame(width: 4, height: 4).offset(x: headX + 1, y: headY - 4)
            if role == .infantry {
                // Left arm to the shield.
                Rectangle().fill(skin).frame(width: 2, height: 4).offset(x: 1.5, y: 7)
                    .rotationEffect(.degrees(15))
                // Shield: round or heater, gold-trimmed, with a boss.
                if roundShield {
                    Circle().fill(gold).frame(width: 7, height: 7).offset(x: -0.5, y: 9)
                    Circle().fill(tunic).frame(width: 5, height: 5).offset(x: 0.5, y: 10)
                    Circle().fill(gold).frame(width: 2, height: 2).offset(x: 2.5, y: 12)
                } else {
                    HeaterShield().fill(gold).frame(width: 7, height: 8).offset(x: -0.5, y: 9)
                    HeaterShield().fill(tunic).frame(width: 5, height: 6).offset(x: 0.5, y: 10)
                    Circle().fill(gold).frame(width: 2, height: 2).offset(x: 2.5, y: 12)
                }
                // Right arm + spear, held upright on the right.
                Rectangle().fill(skin).frame(width: 2, height: 4).offset(x: 11, y: 6.5)
                    .rotationEffect(.degrees(-15))
                Rectangle().fill(leather).frame(width: 1.5, height: 17).offset(x: 12, y: 0)
                Triangle().fill(steel).frame(width: 3.5, height: 4).offset(x: 11.25, y: -3.5)
                Triangle().fill(steelDark).frame(width: 2, height: 2).offset(x: 11.75, y: 17)
            }
            if role == .archers {
                // Hood over the helm: a ring around the face, not a
                // disc swallowing it — the old 7.5pt hood over a 4.5pt
                // face left almost no face visible (round-1 notes).
                Circle().fill(tunic).frame(width: 6.5, height: 6.5).offset(x: headX - 0.25, y: headY - 0.75)
                Circle().fill(skin).frame(width: 5, height: 5).offset(x: headX + 0.5, y: headY + 0.75)
                // Quiver on the back with arrow fletchings.
                RoundedRectangle(cornerRadius: 1).fill(leather)
                    .frame(width: 3, height: 7).offset(x: 10.5, y: 5)
                    .rotationEffect(.degrees(18))
                ForEach(0..<3, id: \.self) { i in
                    Triangle().fill(Color(hex: "F5EFE6"))
                        .frame(width: 2, height: 3)
                        .offset(x: 11 + CGFloat(i) * 0.8, y: 1.5 + CGFloat(i) * 0.5)
                }
                // Bow: curved limb + string + nocked arrow, held left.
                Circle().trim(from: 0.25, to: 0.75)
                    .stroke(leather, lineWidth: 1.5)
                    .frame(width: 10, height: 15).offset(x: -1, y: 2.5)
                Rectangle().fill(Color(hex: "F5EFE6"))
                    .frame(width: 1, height: 13).offset(x: 3.5, y: 3.5)
                Rectangle().fill(leatherDark).frame(width: 6, height: 1).offset(x: 3.5, y: 9)
                Triangle().fill(steel).frame(width: 2, height: 2).offset(x: 9, y: 8.5)
                // Right arm drawing the string.
                Rectangle().fill(skin).frame(width: 2, height: 4).offset(x: 10.5, y: 7)
                    .rotationEffect(.degrees(-30))
            }
            if role == .cavalry {
                // Rider's leg down the horse's side + boot.
                Rectangle().fill(leather).frame(width: 2, height: 5).offset(x: 5, y: 11)
                Rectangle().fill(leatherDark).frame(width: 2.5, height: 1.5).offset(x: 4.75, y: 15.5)
                // Small round shield on the rider's left.
                Circle().fill(gold).frame(width: 4, height: 4).offset(x: 3.5, y: 7)
                Circle().fill(tunic).frame(width: 2.5, height: 2.5).offset(x: 4.25, y: 7.75)
                // Lance, held upright on the right.
                Rectangle().fill(leather).frame(width: 1.5, height: 15).offset(x: 12, y: 0)
                Triangle().fill(steel).frame(width: 3.5, height: 4).offset(x: 11.25, y: -3.5)
                Rectangle().fill(gold).frame(width: 1.5, height: 2).offset(x: 12, y: 4)
            }
            if role == .siege {
                // Crew arm on the throwing arm.
                Rectangle().fill(skin).frame(width: 2, height: 4).offset(x: 13, y: 7)
                    .rotationEffect(.degrees(-25))
            }
        }
        .frame(width: naturalSize.width, height: naturalSize.height)
        .scaleEffect(vary)
        .scaleEffect(scale)
        .frame(width: naturalSize.width * scale, height: naturalSize.height * scale)
        }
    }

    /// The mount: body, neck, head with ears, four legs, tail, mane
    /// and an Inferno saddle blanket — a horse, not an ellipse.
    @ViewBuilder
    private func horse(leather: Color, leatherDark: Color, tunic: Color, gold: Color) -> some View {
        // Tail, then body, then legs (back to front).
        Rectangle().fill(leatherDark).frame(width: 1.5, height: 6).offset(x: 0.5, y: 13)
            .rotationEffect(.degrees(20))
        Ellipse().fill(leather).frame(width: 14, height: 6).offset(x: 1, y: 13)
        // Neck + head.
        RoundedRectangle(cornerRadius: 1.5).fill(leather)
            .frame(width: 3, height: 7).offset(x: 11.5, y: 7.5)
            .rotationEffect(.degrees(-25))
        RoundedRectangle(cornerRadius: 1.5).fill(leather)
            .frame(width: 4.5, height: 3.5).offset(x: 12, y: 5.5)
        Triangle().fill(leather).frame(width: 1.5, height: 2).offset(x: 12.5, y: 4)
        Triangle().fill(leather).frame(width: 1.5, height: 2).offset(x: 14.5, y: 4)
        Rectangle().fill(leatherDark).frame(width: 2, height: 1.5).offset(x: 14.5, y: 7)
        // Mane along the neck.
        Rectangle().fill(leatherDark).frame(width: 1.5, height: 6).offset(x: 11, y: 8)
            .rotationEffect(.degrees(-25))
        // Saddle blanket in the uniform.
        RoundedRectangle(cornerRadius: 1).fill(tunic)
            .frame(width: 6, height: 3.5).offset(x: 5, y: 12)
        Rectangle().fill(gold).frame(width: 6, height: 1).offset(x: 5, y: 15)
        // Four legs + hooves.
        ForEach([2.5, 5.5, 10, 13] as [CGFloat], id: \.self) { dx in
            Rectangle().fill(leather).frame(width: 1.5, height: 5).offset(x: dx, y: 18)
            Rectangle().fill(leatherDark).frame(width: 1.5, height: 1).offset(x: dx, y: 22.5)
        }
    }

    /// The trebuchet: wheels, A-frame, throwing arm with sling and
    /// counterweight — an engine the crewman stands at.
    @ViewBuilder
    private func trebuchet(leather: Color, leatherDark: Color, steel: Color) -> some View {
        Circle().fill(leatherDark).frame(width: 4, height: 4).offset(x: 1, y: 14)
        Circle().fill(leatherDark).frame(width: 4, height: 4).offset(x: 11, y: 14)
        Rectangle().fill(leather).frame(width: 2, height: 8).offset(x: 3, y: 7)
            .rotationEffect(.degrees(20))
        Rectangle().fill(leather).frame(width: 2, height: 8).offset(x: 11, y: 7)
            .rotationEffect(.degrees(-20))
        Rectangle().fill(leather).frame(width: 12, height: 2).offset(x: 2, y: 12)
        Rectangle().fill(leather).frame(width: 2, height: 11).offset(x: 7, y: 1)
            .rotationEffect(.degrees(35))
        Rectangle().fill(leatherDark).frame(width: 3.5, height: 3.5).offset(x: 2.5, y: 9)
        Circle().fill(steel).frame(width: 2, height: 2).offset(x: 12.5, y: 0.5)
    }
}

// MARK: - Building block (Batch 1 sprite, stage 1)
//
// A building with shadows, height and a roofline — it reads as a
// structure standing on the land, not an icon in a slot. MAP-SPEC
// §2/§3: the Batch 1 sprite IS the stage-1 building. The sprite
// changes at Lv 3 and Lv 5 (buildingSprite maps level -> stage 1..3)
// and the block grows with level, so an upgrade is visible on the
// map. The sprite path draws a light contact shadow (0.20 — the
// fallback's is 0.35, and some sprites carry a baked shadow disc);
// the flat geometry below is the fallback when the art is missing. The roof colour in the
// fallback marks the same milestones: wood (Lv 1-2), ember (Lv 3-4),
// gold (Lv 5). The Citadel is bigger: a multi-tile footprint.
// No name is printed under the block in normal play — building info
// is contextual, only after selection.

struct BuildingBlock: View {
    let key: BuildingKey
    let level: Int
    let size: CGFloat

    var body: some View {
        let theme = ThemePack.active
        if let sprite = theme.buildingSprite(key, level: level),
           UIImage(named: sprite) != nil {
            // Measured ground pivot (v2 Priority 4): the sprite's
            // visible feet end at alpha.maxY of the frame — s1
            // sprites carry large transparent margins (barracks s1
            // ends at 0.786, ~21% float; quarry s1 the same). Shift
            // the sprite down by the transparent bottom margin so the
            // visible feet meet the ground point instead of floating
            // above it. The frame stays size x size and the parent
            // still anchors its bottom edge on the ground point.
            let alpha = theme.buildingAlpha(key, level: level)
            let pivotShift = (1 - alpha.maxY) * size
            ZStack(alignment: .topLeading) {
                // Contact shadow (Claude A2.5), offset down-right
                // along the shared sun vector (round 4) so it reads
                // as a cast shadow, not a centred halo. 0.20, lighter
                // than the fallback's 0.35, because some sprites
                // (farm) carry a baked shadow disc.
                Ellipse().fill(Color.black.opacity(0.20))
                    .frame(width: size * 1.05, height: size * 0.24)
                    .offset(x: size * 0.055, y: size * 0.78)
                ZStack(alignment: .topLeading) {
                    Image(decorative: sprite).resizable().scaledToFit()
                        .frame(width: size, height: size)
                    // Round 4: NO Lv pip at rest — the concept shows
                    // no level tags and they were a labelled element
                    // on every building. Level still shows in the
                    // BuildingSheet on selection.

                }
                .frame(width: size, height: size)
                .offset(y: pivotShift)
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
            // Ground contact shadow, offset down-right along the
            // shared sun vector (round 4).
            Ellipse().fill(Color.black.opacity(0.35))
                .frame(width: size * 1.05, height: size * 0.24)
                .offset(x: size * 0.055, y: size * 0.88)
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
            // Round 4: no Lv pip (see the sprite branch above).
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

/// A windmill sail: narrow at the hub end, wide at the tip — the
/// taper is what reads as a sail instead of a bar.
struct WindmillSail: Shape {
    func path(in rect: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: rect.midX - 2, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.midX + 2, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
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

// MARK: - Evidence labs (review §6(g)/(h))
//
// Deterministic screens that prove what a still of the live game
// cannot: the same building type at stages 1/2/3 side by side, the
// district-ground before/after, and a troop close-up. Launched by
// --show-stage-lab / --show-troop-lab (RootView); the retention
// suite captures them as "stage-side-by-side", "terrain-ab" and
// "troop-formation". They are fixtures, not gameplay — the labels
// say so.

/// Stage evidence (review §6(g)): one building type at stages 1/2/3
/// side by side at identical size and light, a multi-type stage 2/3
/// cluster, and the district-ground before/after A/B. Stage mapping
/// for the slice: Stage 1 levels 1–2, Stage 2 levels 3–4, Stage 3
/// level 5 (maxBuildingLevel = 5).
struct StageLabView: View {
    @EnvironmentObject var game: GameState

    var body: some View {
        let theme = ThemePack.active
        VStack(alignment: .leading, spacing: 6) {
            Text("Building stages — same type, same light, same scale")
                .font(.headline).foregroundColor(theme.text)
            Text("Stage 1: Lv 1–2 · Stage 2: Lv 3–4 · Stage 3: Lv 5 (max Lv 5)")
                .font(.caption).foregroundColor(theme.textDim)
            // Farm at Lv 2 / 3 / 5 — the same type at all three stages.
            HStack(alignment: .bottom, spacing: 28) {
                stageCell(key: .farm, level: 2, stage: 1, size: 96, theme: theme)
                stageCell(key: .farm, level: 3, stage: 2, size: 96, theme: theme)
                stageCell(key: .farm, level: 5, stage: 3, size: 96, theme: theme)
            }
            .frame(maxWidth: .infinity)
            // A stage 2/3 cluster across types (short captions — the
            // top row keeps the exact asserted captions).
            HStack(alignment: .bottom, spacing: 20) {
                stageCell(key: .citadel, level: 5, stage: 3, size: 64, theme: theme,
                          caption: "Ember Citadel · Lv 5")
                stageCell(key: .barracks, level: 3, stage: 2, size: 64, theme: theme,
                          caption: "Ashguard Barracks · Lv 3")
                stageCell(key: .academy, level: 4, stage: 2, size: 64, theme: theme,
                          caption: "Pyrelight Academy · Lv 4")
                stageCell(key: .farm, level: 3, stage: 2, size: 64, theme: theme,
                          caption: "Sunfield Farm · Lv 3")
            }
            .frame(maxWidth: .infinity)
            terrainAB(theme)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.background)
        .accessibilityIdentifier("stage-lab")
    }

    private func stageCell(key: BuildingKey, level: Int, stage: Int, size: CGFloat,
                           theme: ThemePack, caption: String? = nil) -> some View {
        VStack(spacing: 2) {
            BuildingBlock(key: key, level: level, size: size)
            Text(caption ?? "\(theme.building(key).name) — Lv \(level) · Stage \(stage)")
                .font(.caption2).bold().foregroundColor(theme.text)
        }
        .padding(6)
        .background(Color(hex: "A97E52").opacity(0.25))
        .cornerRadius(10)
        .accessibilityIdentifier("stage-\(key.rawValue)-\(level)")
    }

    /// The district ground, before and after (review §6(a), v2 P3):
    /// the same diamond, only the treatment differs. Before is the
    /// raw tile at full opacity (the old look — the diamond pavement
    /// grid baked into the PNG). After is the NEW seamless field
    /// sample: green grass #71864A with tonal variation blobs, no
    /// tile, no grid — what the live ground now draws (round 4: the
    /// warm-earth floor is retired).
    private func terrainAB(_ theme: ThemePack) -> some View {
        let city = theme.terrain("city").flatMap { UIImage(named: $0) }
        return HStack(spacing: 28) {
            terrainDiamond(image: city, base: nil, opacity: 1.0,
                           label: "District ground — before (raw tile)", theme: theme)
            terrainFieldSample(label: "District ground — after (seamless green grass)", theme: theme)
        }
        .frame(maxWidth: .infinity)
    }

    /// The new seamless field as a sample diamond: green grass with
    /// tonal variation blobs — the same material the live terrain
    /// Canvas draws, with no tile image and no grid lines.
    private func terrainFieldSample(label: String, theme: ThemePack) -> some View {
        VStack(spacing: 4) {
            Canvas { context, size in
                // The unit square skewed into a diamond (the same
                // skew transform the old terrain pass used, at this size).
                let saved = context.transform
                context.concatenate(CGAffineTransform(a: size.width / 2, b: size.height / 2,
                                                      c: -size.width / 2, d: size.height / 2,
                                                      tx: size.width / 2, ty: 0))
                context.fill(Path(CGRect(x: 0, y: 0, width: 1, height: 1)),
                             with: .color(Color(hex: "71864A")))
                // Tonal variation blobs (the requested mid/highlight
                // roles, low opacity — the field must not read as
                // stamped patches).
                context.fill(Path(ellipseIn: CGRect(x: 0.12, y: 0.15, width: 0.34, height: 0.42)),
                             with: .color(Color(hex: "5E6E46").opacity(0.35)))
                context.fill(Path(ellipseIn: CGRect(x: 0.58, y: 0.45, width: 0.28, height: 0.36)),
                             with: .color(Color(hex: "8A9455").opacity(0.25)))
                context.fill(Path(ellipseIn: CGRect(x: 0.35, y: 0.55, width: 0.22, height: 0.28)),
                             with: .color(Color(hex: "5E6E46").opacity(0.30)))
                context.transform = saved
            }
            .frame(width: 160, height: 80)
            Text(label).font(.caption2).foregroundColor(theme.textDim)
        }
    }

    private func terrainDiamond(image: UIImage?, base: Color?, opacity: Double,
                                label: String, theme: ThemePack) -> some View {
        VStack(spacing: 4) {
            Canvas { context, size in
                // The unit square skewed into a diamond (the same
                // skew transform the old terrain pass used, at this size).
                let saved = context.transform
                context.concatenate(CGAffineTransform(a: size.width / 2, b: size.height / 2,
                                                      c: -size.width / 2, d: size.height / 2,
                                                      tx: size.width / 2, ty: 0))
                if let base {
                    context.fill(Path(CGRect(x: 0, y: 0, width: 1, height: 1)), with: .color(base))
                }
                if let image {
                    let savedOpacity = context.opacity
                    context.opacity = opacity
                    context.draw(Image(uiImage: image), in: CGRect(x: 0, y: 0, width: 1, height: 1))
                    context.opacity = savedOpacity
                }
                context.transform = saved
            }
            .frame(width: 160, height: 80)
            Text(label).font(.caption2).foregroundColor(theme.textDim)
        }
    }
}

/// Troop close-up evidence (review §6(h)): 12 soldiers in one
/// Inferno uniform — 6 infantry, 3 archers, 3 cavalry — at 72pt tall,
/// with plume/skin/shield/scale variation, distinct role silhouettes,
/// the count label and the assigned Warden. Fixture: 12 of a
/// 20-troop march.
struct TroopLabView: View {
    @EnvironmentObject var game: GameState

    var body: some View {
        let theme = ThemePack.active
        let primary = game.commanders.first { $0.id == game.marchPrimaryId } ?? game.commanders.first
        VStack(alignment: .leading, spacing: 10) {
            Text("Troop formation — one Inferno uniform, every soldier different")
                .font(.headline).foregroundColor(theme.text)
            Text("Fixture: 12 of a 20-troop march • tier 1 — 6 Ashguard, 3 Sparkshot Archers, 3 Ember Riders")
                .font(.caption).foregroundColor(theme.textDim)
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(0..<6, id: \.self) { i in
                    TroopFigure(index: i, role: .infantry, scale: 4)
                }
                ForEach(0..<3, id: \.self) { i in
                    TroopFigure(index: 10 + i, role: .archers, scale: 4)
                }
                ForEach(0..<3, id: \.self) { i in
                    TroopFigure(index: 20 + i, role: .cavalry, scale: 3)
                }
            }
            .frame(maxWidth: .infinity)
            RoundedRectangle(cornerRadius: 2).fill(Color(hex: "5A3A22").opacity(0.35))
                .frame(height: 4)
            HStack(spacing: 16) {
                Text("Ashguard ×6").font(.caption).bold().foregroundColor(theme.text)
                Text("Sparkshot Archers ×3").font(.caption).bold().foregroundColor(theme.text)
                Text("Ember Riders ×3").font(.caption).bold().foregroundColor(theme.text)
                Spacer()
                if let c = primary {
                    Text("Led by \(c.key) • Lv \(c.level)").font(.caption).foregroundColor(theme.gold)
                }
            }
            Text("12 soldiers shown • 20 in this march — the count label is the real troop count, not the figures drawn")
                .font(.caption2).foregroundColor(theme.textDim)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.background)
        .accessibilityIdentifier("troop-lab")
    }
}

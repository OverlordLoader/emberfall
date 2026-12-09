import Foundation

// MARK: - Retention systems (Package A: MATCH 1-4)
//
// Pure, UI-free math for the retention layer. No SwiftUI, no ThemePack:
// the offline test harness compiles this file alongside Models/LocalSim.
//
//   MATCH 2 — commander depth: star-tied level caps, XP curve, 4 skills,
//             talent trees, roles, primary/secondary march slots.
//   MATCH 3 — troop counter triangle + tier gating.
//   MATCH 4 — Action Points: regenerating wilds energy.

enum CommanderProgression {
    /// RoK rule: 1 star = Lv 10, +10 per star, hard cap 60.
    static func levelCap(stars: Int) -> Int {
        min(60, max(1, stars) * 10)
    }

    /// XP to go from `level` to `level + 1`. Linear and visible: 100 per level.
    static func xpForLevel(_ level: Int) -> Int { 100 * max(1, level) }

    /// 1 talent point per level gained.
    static let talentPointsPerLevel = 1

    /// The four skill slots every commander carries. Skill 1 starts at Lv 1;
    /// the other three unlock by upgrading. Max Lv 5 each.
    static let skillNames = ["Ember Slash", "Hearthward", "Kindled Roar", "Pyrebrand"]
    static let maxSkillLevel = 5

    /// Commander-specific upgrade material, keyed off the commander's name
    /// slug. Lives in LocalSim inventory like any other item.
    static func materialKey(for commanderKey: String) -> String {
        let slug = commanderKey.lowercased()
            .replacingOccurrences(of: " ", with: "-")
            .replacingOccurrences(of: "'", with: "")
        return "tome_\(slug)"
    }

    /// Materials + gold to raise a skill from `currentLevel` to the next.
    /// Cost grows with the level being bought: 5 materials per new level.
    static func skillUpgradeCost(currentLevel: Int) -> (materials: Int, gold: Int) {
        let next = currentLevel + 1
        return (materials: 5 * next, gold: 100 * next)
    }

    /// Talent branches. Points only ever apply when the commander marches as
    /// PRIMARY — secondary commanders lend their level/skill power only.
    /// Each branch caps at 10 points.
    enum TalentBranch: String, CaseIterable {
        case might, cunning, vigor
        var maxPoints: Int { 10 }
        var displayName: String {
            switch self {
            case .might: return "Might"
            case .cunning: return "Cunning"
            case .vigor: return "Vigor"
            }
        }
        var description: String {
            switch self {
            case .might: return "+2% march power per point (primary only)"
            case .cunning: return "+3% wilds damage per point (primary only)"
            case .vigor: return "+2% march power per point (primary only)"
            }
        }
    }

    enum CommanderRole: String, CaseIterable {
        case field, wilds, gathering
        var displayName: String {
            switch self {
            case .field: return "Field"
            case .wilds: return "Wilds Hunting"
            case .gathering: return "Gathering"
            }
        }
        var description: String {
            switch self {
            case .field: return "Leads armies in the open field (+5% march power)."
            case .wilds: return "Hunts frost dens in the Wilds (+10% vs wilds nodes)."
            case .gathering: return "Escorts gatherers (gather speed bonus when gathering arrives)."
            }
        }
    }

    /// Raw battle power a commander adds to a march. Secondary commanders
    /// lend half. Role and primary-only talents apply on top in LocalSim.
    static func battlePower(level: Int, skillLevels: [Int], primary: Bool) -> Double {
        let skillPower = Double(skillLevels.reduce(0, +)) * 3.0
        let base = Double(level) * 2.0 + skillPower
        return primary ? base : base * 0.5
    }

    /// XP a commander earns from a resolved wilds battle.
    static func victoryXP(primary: Bool) -> Int { primary ? 100 : 50 }
}

/// MATCH 3 — the counter triangle, from the theme's own troop descriptions:
/// infantry strong vs cavalry, cavalry strong vs archers, archers strong vs
/// infantry. Siege bombards infantry lines but fast cavalry runs it down.
/// Strong = 1.25x, weak = 0.8x, anything else = 1.0x.
enum TroopCounters {
    /// Multiplier for `attacker` troops fighting a garrison whose dominant
    /// type is `defender`.
    static func multiplier(attacker: TroopType, defender: TroopType) -> Double {
        switch (attacker, defender) {
        case (.infantry, .cavalry), (.cavalry, .archers), (.archers, .infantry),
             (.siege, .infantry):
            return 1.25
        case (.infantry, .archers), (.cavalry, .infantry), (.archers, .cavalry),
             (.siege, .cavalry):
            return 0.8
        default:
            return 1.0
        }
    }

    /// Which type `type` beats — the counter a player should bring.
    static func strongAgainst(_ type: TroopType) -> TroopType {
        switch type {
        case .infantry: return .cavalry
        case .cavalry: return .archers
        case .archers: return .infantry
        case .siege: return .infantry
        }
    }

    /// Which type `type` is weak against — what to avoid sending it into.
    static func weakAgainst(_ type: TroopType) -> TroopType {
        switch type {
        case .infantry: return .archers
        case .cavalry: return .infantry
        case .archers: return .cavalry
        case .siege: return .cavalry
        }
    }

    /// A frost node's dominant garrison type, derived from its level so the
    /// counter is stable across saves and relaunches. Level 1 dens field
    /// infantry, then the cycle rotates.
    static func dominantType(nodeLevel: Int) -> TroopType {
        switch (nodeLevel - 1) % 4 {
        case 1: return .cavalry
        case 2: return .archers
        case 3: return .siege
        default: return .infantry
        }
    }

    /// Tier gates, by Academy/Citadel level (MATCH 3: T1-T3 gated by
    /// Academy/Citadel level). Research is the second gate, checked in
    /// LocalSim alongside this one.
    static func tierBuildingGate(tier: Int) -> (building: String, level: Int)? {
        switch tier {
        case 2: return ("Academy", 3)
        case 3: return ("Academy", 5)
        default: return nil
        }
    }

    static func tierResearchGate(tier: Int) -> String? {
        switch tier {
        case 2: return "tier2_arms"
        case 3: return "inferno_arms"
        default: return nil
        }
    }
}

/// MATCH 4 — Action Points. Generous by design: a full bar covers ten wilds
/// fights, refills in about eight hours, and is never sold.
enum ActionPoints {
    static let cap = 100
    static let marchCost = 10
    /// One AP every 5 minutes (12/hour).
    static let regenSecondsPerPoint: Double = 300

    /// Points regenerated over `elapsed` seconds, capped at `cap`.
    static func regenerated(current: Int, elapsed: TimeInterval) -> Int {
        guard elapsed > 0 else { return current }
        let gained = Int(elapsed / regenSecondsPerPoint)
        return min(cap, current + gained)
    }

    /// Seconds until the bar is full from `current` (0 when already full).
    static func secondsUntilFull(current: Int) -> TimeInterval {
        guard current < cap else { return 0 }
        return Double(cap - current) * regenSecondsPerPoint
    }
}

/// Daily login streak (side panel; MATCH 8 groundwork). Warm, never
/// punishing: a missed day restarts the count at 1, nothing is lost and
/// nothing expires.
enum LoginStreak {
    /// Streak after logging in on `today` ("yyyy-MM-dd"). Same day:
    /// unchanged. Last login yesterday: +1. Anything else (including a
    /// first login): 1.
    static func next(current: Int, lastLoginDay: String?, today: String, yesterday: String) -> Int {
        guard let last = lastLoginDay else { return 1 }
        if last == today { return max(1, current) }
        if last == yesterday { return current + 1 }
        return 1
    }
}

/// World-map expansion order (build order, Dec 9): the map grows by
/// unlocking regions, never by cramming more into the city grid. The
/// capital is one district of a bigger world; each later region opens
/// when the realm earns it. Pure math so the offline harness can lock
/// the order.
enum WorldMapExpansion {
    enum Stage: String, CaseIterable {
        case capital, nearWilds, frostDens, alliance, frostfront, thawWar

        var title: String {
            switch self {
            case .capital: return "Capital"
            case .nearWilds: return "Near Wilds"
            case .frostDens: return "Frost Dens"
            case .alliance: return "Alliance Territory"
            case .frostfront: return "Frostfront"
            case .thawWar: return "Thaw War"
            }
        }

        /// What unlocks the stage, shown while it is still locked.
        var requirement: String {
            switch self {
            case .capital: return "Your home district"
            case .nearWilds: return "Citadel Lv 2"
            case .frostDens: return "Build the Barracks"
            case .alliance: return "Unlocks with Alliance (Package B)"
            case .frostfront: return "Clear every frost den in the Near Wilds"
            case .thawWar: return "Endgame — Alliance, Season Pass and ladder"
            }
        }
    }

    struct StageState {
        let stage: Stage
        let unlocked: Bool
    }

    /// Ordered expansion states for a realm. `allianceJoined` and
    /// `seasonSystemsReady` are false until Package B / Package C land;
    /// they are parameters (not constants) so those unlocks wire in
    /// without changing this math.
    static func stages(citadelLevel: Int, hasBarracks: Bool,
                       allianceJoined: Bool,
                       defeatedNodeCount: Int, totalNodeCount: Int,
                       seasonSystemsReady: Bool) -> [StageState] {
        let frostfrontOpen = totalNodeCount > 0 && defeatedNodeCount >= totalNodeCount
        return [
            StageState(stage: .capital, unlocked: true),
            StageState(stage: .nearWilds, unlocked: citadelLevel >= 2),
            StageState(stage: .frostDens, unlocked: hasBarracks),
            StageState(stage: .alliance, unlocked: allianceJoined),
            StageState(stage: .frostfront, unlocked: frostfrontOpen),
            StageState(stage: .thawWar, unlocked: allianceJoined && seasonSystemsReady),
        ]
    }
}

/// The map camera, as pure math (MAP-SPEC §1 / design review): the
/// world is bigger than one screen; the camera pans and zooms between
/// three connected scales — close city, district/regional, world.
/// The tilt is a projection, not a view transform, so the same numbers
/// drive WorldMapGeometry.project in the app. Tested offline; the
/// views read these constants, never their own copies.
/// Camera math for the 2:1 isometric world (review §3.3). Pure math,
/// offline-tested. P(u,v) = (32*(u-v) + 4096, 16*(u+v)); a ground tile
/// is 64x32 at zoom 1.0; the world is 128x128 cells, so the projected
/// canvas is 8192x4096.
enum WorldCamera {
    /// World extent, in logical cells per side.
    static let cells: Double = 128
    /// Projected canvas width (the diamond spans u-v in (-128,128)).
    static let worldWidth: Double = 8192
    /// Projected canvas height (u+v in [0,256)).
    static let worldHeight: Double = 4096
    /// Zoom range (review §3.3).
    static let minZoom: Double = 0.18
    static let maxZoom: Double = 2.20
    /// City preset: close, interactive view (review §3.3).
    static let cityPreset: Double = 0.65
    /// World preset: district and surroundings (review §3.3).
    static let worldPreset: Double = 0.30
    /// Default city zoom (the middle ground between the close city
    /// view and the district view the review calls for).
    static let defaultCityZoom: Double = 0.65
    /// On-screen +/− step (review §3.3: multiply/divide by 1.20).
    static let zoomStepFactor: Double = 1.20

    /// Project a cell coordinate (u,v) onto the isometric canvas.
    static func project(x: Double, y: Double) -> (x: Double, y: Double) {
        (32 * (x - y) + 4096, 16 * (x + y))
    }

    /// Inverse of `project`: a canvas point back to cell coordinates.
    static func unproject(x: Double, y: Double) -> (u: Double, v: Double) {
        let dx = x - 4096
        return (dx / 64 + y / 32, y / 32 - dx / 64)
    }

    /// Projected height of the world frame on the isometric plane.
    static var projectedHeight: Double { worldHeight }

    /// The scale that fits the whole world in a viewport of this size
    /// (review §3.3: min(vw/(boundsW+128), vh/(boundsH+64)), clamped
    /// to the zoom range).
    static func fitScale(viewportWidth: Double, viewportHeight: Double) -> Double {
        let fit = min(viewportWidth / (worldWidth + 128),
                      viewportHeight / (worldHeight + 64))
        return clampZoom(fit)
    }

    static func clampZoom(_ scale: Double) -> Double {
        min(maxZoom, max(minZoom, scale))
    }

    /// One on-screen +/− step from the current scale.
    static func zoomed(_ scale: Double, closer: Bool) -> Double {
        clampZoom(scale * (closer ? zoomStepFactor : 1 / zoomStepFactor))
    }

    /// Projected bounding box of a set of canvas points, padded by the
    /// given margin (for labels and camera controls). Pure math.
    static func bounds(of points: [(x: Double, y: Double)], padding: Double = 0) -> (x: Double, y: Double, width: Double, height: Double) {
        guard let first = points.first else { return (Double(worldWidth) / 2, Double(projectedHeight) / 2, 0, 0) }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in points {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        return (minX - padding, minY - padding, maxX - minX + 2 * padding, maxY - minY + 2 * padding)
    }

    /// Focus target for a world-space bounds rect (review §6(i)):
    /// the bounds centroid plus the zoom that fits the bounds in the
    /// viewport, clamped to the legible range. The view applies the
    /// zoom and scrolls the centroid anchor into the viewport centre
    /// as ONE camera move — no scroll-view offset is the source of
    /// truth.
    ///
    /// Codex v2 (Priority 1) CORRECTS the old 0.45 legibility floor:
    /// the unconditional max(fit, 0.45) floor is REMOVED when it
    /// prevents fitting the intended cluster — fitting the whole
    /// Frost Dens node set at 0.45 crops its edges off-screen, which
    /// is exactly how the old wilds capture failed. The caller
    /// selects a readable cluster (MapCamera.cluster) when all nodes
    /// cannot fit at readable scale; this function only clamps to the
    /// camera zoom range.
    static func focusRegion(bounds: (x: Double, y: Double, width: Double, height: Double),
                            viewportWidth: Double, viewportHeight: Double,
                            padding: Double = 64) -> (centerX: Double, centerY: Double, zoom: Double) {
        let fit = min((viewportWidth - padding) / max(1, bounds.width),
                      (viewportHeight - padding) / max(1, bounds.height))
        let zoom = clampZoom(fit)
        return (bounds.x + bounds.width / 2, bounds.y + bounds.height / 2, zoom)
    }
}

/// One deterministic world camera (Codex v2 Priority 1): a single
/// camera target — projected world centre + zoom + usable viewport +
/// transition generation — drives both tabs and the capture gates.
///   screen = viewportCentre + zoom * (world - centre)
/// Picking uses the exact inverse. No ScrollView offset, no delayed
/// scrollTo, no independent scale/scroll values are ever a source of
/// truth. The views hold (centre, zoom, generation) as @State and
/// position the canvas with .offset() + .scaleEffect().
enum MapCamera {
    /// Offset that places the canvas (drawn at world size, topLeading
    /// origin) under the viewport for a camera centre + zoom:
    /// offset = viewportCentre - zoom * centre.
    static func offset(center: (x: Double, y: Double), zoom: Double,
                       viewport: (width: Double, height: Double)) -> (x: Double, y: Double) {
        (viewport.width / 2 - zoom * center.x, viewport.height / 2 - zoom * center.y)
    }

    /// Screen point for a world (canvas) point.
    static func screenPoint(world: (x: Double, y: Double), center: (x: Double, y: Double),
                            zoom: Double, viewport: (width: Double, height: Double)) -> (x: Double, y: Double) {
        let o = offset(center: center, zoom: zoom, viewport: viewport)
        return (zoom * world.x + o.x, zoom * world.y + o.y)
    }

    /// Inverse of `screenPoint`: a screen point back to world (canvas)
    /// coordinates — the exact picking inverse.
    static func worldPoint(screen: (x: Double, y: Double), center: (x: Double, y: Double),
                           zoom: Double, viewport: (width: Double, height: Double)) -> (x: Double, y: Double) {
        let o = offset(center: center, zoom: zoom, viewport: viewport)
        return ((screen.x - o.x) / zoom, (screen.y - o.y) / zoom)
    }

    /// The world rect visible through the viewport at this camera.
    static func visibleRect(center: (x: Double, y: Double), zoom: Double,
                            viewport: (width: Double, height: Double)) -> (x: Double, y: Double, width: Double, height: Double) {
        let w = viewport.width / zoom, h = viewport.height / zoom
        return (center.x - w / 2, center.y - h / 2, w, h)
    }

    /// Clamp the centre so the viewport never shows outside-world
    /// canvas: when the viewport is wider than the world at this zoom,
    /// the centre is the world centre on that axis.
    static func clampCenter(_ center: (x: Double, y: Double), zoom: Double,
                            viewport: (width: Double, height: Double)) -> (x: Double, y: Double) {
        func clamp1(_ c: Double, view: Double, world: Double) -> Double {
            let half = view / (2 * zoom)
            if half * 2 >= world { return world / 2 }
            return min(max(c, half), world - half)
        }
        return (clamp1(center.x, view: viewport.width, world: WorldCamera.worldWidth),
                clamp1(center.y, view: viewport.height, world: WorldCamera.worldHeight))
    }

    /// Fit a world-space bounds rect in the viewport (no legibility
    /// floor — see focusRegion). Zoom clamps to the camera range.
    static func fitBounds(_ bounds: (x: Double, y: Double, width: Double, height: Double),
                          viewport: (width: Double, height: Double), padding: Double = 64) -> (centerX: Double, centerY: Double, zoom: Double) {
        let fit = min((viewport.width - padding) / max(1, bounds.width),
                      (viewport.height - padding) / max(1, bounds.height))
        return (bounds.x + bounds.width / 2, bounds.y + bounds.height / 2, WorldCamera.clampZoom(fit))
    }

    /// Pinch about the gesture centroid (v2): the world point under
    /// the centroid stays under it.
    /// centre2 = worldAnchor - (centroid - viewportCentre) / newZoom.
    static func pinchCenter(anchorWorld: (x: Double, y: Double), centroid: (x: Double, y: Double),
                            newZoom: Double, viewport: (width: Double, height: Double)) -> (x: Double, y: Double) {
        (anchorWorld.x - (centroid.x - viewport.width / 2) / newZoom,
         anchorWorld.y - (centroid.y - viewport.height / 2) / newZoom)
    }

    /// Pan: the centre moves by the negative screen delta over zoom.
    static func pannedCenter(_ center: (x: Double, y: Double),
                             translation: (x: Double, y: Double), zoom: Double) -> (x: Double, y: Double) {
        (center.x - translation.x / zoom, center.y - translation.y / zoom)
    }

    /// The densest cluster of points within `radius` of one of them
    /// (v2: when all nodes cannot fit at readable scale, focus an
    /// explicit reachable cluster and identify it). Returns the seed
    /// point and its members. Ties keep the first seed found.
    static func cluster(points: [(x: Double, y: Double)], radius: Double) -> (seed: (x: Double, y: Double), members: [(x: Double, y: Double)]) {
        guard !points.isEmpty else {
            return ((WorldCamera.worldWidth / 2, WorldCamera.worldHeight / 2), [])
        }
        var best: [(x: Double, y: Double)] = []
        var bestSeed = points[0]
        for p in points {
            let members = points.filter { hypot($0.x - p.x, $0.y - p.y) <= radius }
            if members.count > best.count { best = members; bestSeed = p }
        }
        return (bestSeed, best)
    }
}

/// The continuous world-coordinate material field (Codex v2 Priority 3).
/// The 128x128 logical grid stays the simulation/picking grid, but the
/// GROUND is no longer per-cell diamonds — it is broad irregular
/// material coverage (earth / grass / snow / ice) authored in world
/// coordinates, with transition bands at biome edges. Pure math, so the
/// offline harness locks the region table and the chunk math.
///
/// Palette provenance (v2 §3): the five requested values — base
/// #8A6B48, mid #A97E52, highlight #C79A67, shadow #6B4E36,
/// snow-neutral shadow #5B4A3C — are Henry's direction, NOT a quotation
/// from the ChatGPT addendum (the grep finds nothing there). They are
/// applied here as material tonal ROLES, not a blind constant swap:
/// the addendum's specified visible district midtone is #76543C, and
/// the requested mid #A97E52 composited over the old dark tile only
/// reaches ≈#735234 — swapping only the underlay to #8A6B48 would land
/// ≈#61482F, actually darker. The real fix is the new unprojected
/// earth material below; the requested values shape its variation.
enum TerrainField {
    enum Biome: String { case earth, grass, snow, ice }

    /// Region rects in cells — the SINGLE source of truth for the
    /// region table; WorldMapGeometry aliases these (same values as
    /// MAP-SPEC §1). (x, y, w, h) in cell coordinates.
    static let capital = (x: 56.0, y: 56.0, w: 16.0, h: 16.0)
    static let nearWilds = (x: 48.0, y: 32.0, w: 32.0, h: 24.0)
    static let frostDens = (x: 80.0, y: 24.0, w: 32.0, h: 32.0)
    static let alliance = (x: 80.0, y: 72.0, w: 32.0, h: 32.0)
    static let frostfront = (x: 104.0, y: 8.0, w: 24.0, h: 32.0)
    static let thawWar = (x: 104.0, y: 88.0, w: 24.0, h: 32.0)

    /// Chunk size in cells (v2 proposal: 16x16-cell chunks, 8x8 across
    /// the world). Terrain detail is generated per chunk and culled to
    /// the visible rect + a one-chunk prefetch ring.
    static let chunkCells = 16.0
    static var chunksPerSide: Int { Int(WorldCamera.cells / chunkCells) }

    /// Logical biome at a cell — used only to pick detail tints per
    /// chunk. The VISUAL masks are irregular (the field drawing), so
    /// this never draws a hard region edge. Frost Dens reads as snow
    /// (its identity is the den nodes + label, not a fill edge).
    static func biomeAt(u: Int, v: Int) -> Biome {
        let x = Double(u), y = Double(v)
        func inside(_ r: (x: Double, y: Double, w: Double, h: Double)) -> Bool {
            x >= r.x && x < r.x + r.w && y >= r.y && y < r.y + r.h
        }
        if inside(capital) { return .earth }
        if inside(nearWilds) || inside(alliance) { return .grass }
        if inside(frostfront) { return .ice }
        return .snow
    }

    /// Chunk id for a cell ("c<x>-<y>", chunk indices from the north
    /// corner). One owner per output pixel: a cell belongs to exactly
    /// one chunk.
    static func chunkID(u: Int, v: Int) -> String {
        "c\(Int(Double(u) / chunkCells))-\(Int(Double(v) / chunkCells))"
    }

    /// Chunk ids intersecting a world rect in CANVAS points (the
    /// camera's visible rect, already expanded by the caller to the
    /// prefetch ring). Corners are unprojected to cells, then chunked.
    static func chunksIntersecting(canvasRect: (x: Double, y: Double, width: Double, height: Double)) -> [String] {
        let corners = [
            WorldCamera.unproject(x: canvasRect.x, y: canvasRect.y),
            WorldCamera.unproject(x: canvasRect.x + canvasRect.width, y: canvasRect.y),
            WorldCamera.unproject(x: canvasRect.x + canvasRect.width, y: canvasRect.y + canvasRect.height),
            WorldCamera.unproject(x: canvasRect.x, y: canvasRect.y + canvasRect.height),
        ]
        let us = corners.map(\.u), vs = corners.map(\.v)
        let minU = max(0, Int(floor(us.min()! / chunkCells)))
        let maxU = min(chunksPerSide - 1, Int(floor(us.max()! / chunkCells)))
        let minV = max(0, Int(floor(vs.min()! / chunkCells)))
        let maxV = min(chunksPerSide - 1, Int(floor(vs.max()! / chunkCells)))
        guard minU <= maxU, minV <= maxV else { return [] }
        var out: [String] = []
        for cy in minV...maxV {
            for cx in minU...maxU { out.append("c\(cx)-\(cy)") }
        }
        return out
    }

    /// Deterministic hash in [0, 1) for seeded low-frequency variation
    /// (blob placement, opacity, size). Same inputs always give the
    /// same value, so the field never reshuffles.
    static func variationHash(_ a: Int, _ b: Int, _ c: Int) -> Double {
        var h = UInt64(bitPattern: Int64(a &* 2654435761 ^ b &* 40503 ^ c &* 97 ^ 0x9E3779B9))
        h ^= h >> 29; h &*= 0xBF58476D1CE4E5B9; h ^= h >> 32
        return Double(h % 1000) / 1000
    }
}

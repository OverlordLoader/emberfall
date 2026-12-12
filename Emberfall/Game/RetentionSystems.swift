import Foundation
import Combine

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

/// Kingdom slice 5 — first earned cosmetic loop (kingdom plan:
/// daily-milestone -> banner reward -> preview on own walls ->
/// equip -> persists across relaunch; purchases remain
/// unavailable). Banners are EARNED ONLY: no price, no shop row,
/// no grant path except the milestone checks below. Pure catalog;
/// LocalSim owns unlock/equip persistence.
enum EarnedCosmetics {
    struct Banner: Identifiable, Equatable {
        let id: String
        let name: String
        /// Player-facing milestone, stated before it is earned.
        let requirement: String
        /// Pennant colours (hex, no #): cloth + trim.
        let clothHex: String
        let trimHex: String
        /// Daily quests claimed in one day that earn it (nil: not
        /// a daily-milestone banner).
        let dailyClaimsNeeded: Int?
        /// Login streak that earns it (nil: not a streak banner).
        let streakNeeded: Int?
    }

    static let catalog: [Banner] = [
        Banner(id: "banner-emberfall", name: "Emberfall Banner",
               requirement: "Claim 3 daily quests in one day",
               clothHex: "8E2323", trimHex: "E8A33D",
               dailyClaimsNeeded: 3, streakNeeded: nil),
        Banner(id: "banner-frostwatch", name: "Frostwatch Banner",
               requirement: "Claim all 6 daily quests in one day",
               clothHex: "24506E", trimHex: "BFE3F2",
               dailyClaimsNeeded: 6, streakNeeded: nil),
        Banner(id: "banner-dawnkeeper", name: "Dawnkeeper Banner",
               requirement: "Reach a 7-day login streak",
               clothHex: "5B3A8E", trimHex: "F2D38A",
               dailyClaimsNeeded: nil, streakNeeded: 7),
    ]

    static func banner(id: String?) -> Banner? {
        guard let id else { return nil }
        return catalog.first { $0.id == id }
    }

    /// Banner ids newly earned by today's claimed-quest count.
    /// Thresholds are cumulative: claiming the 6th quest earns
    /// both daily banners if the 3-claim one was somehow missed.
    static func earnedByDailyClaims(_ claimedToday: Int) -> [String] {
        catalog.compactMap { b in
            guard let need = b.dailyClaimsNeeded, claimedToday >= need else { return nil }
            return b.id
        }
    }

    static func earnedByStreak(_ streakDays: Int) -> [String] {
        catalog.compactMap { b in
            guard let need = b.streakNeeded, streakDays >= need else { return nil }
            return b.id
        }
    }
}

/// Kingdom slice 4 — frontier landmark + renewable encounters.
///
/// Two lifecycles that must never be conflated (kingdom plan,
/// Codex's catch): CAMPAIGN dens clear permanently and are the
/// only denominator the Frostfront gate reads; RENEWABLE
/// encounters at named NPC holdings respawn on a timer and can
/// never relock anything. The first landmark (Rimehold, concept
/// top-right) is a holding whose first clear is a permanent
/// campaign milestone — after that it hosts renewable contracts
/// like the other holdings. Renewable victories are the
/// sustainable tome source: campaign dens alone cap out at
/// ~140 primary tomes lifetime, one skill tree needs 295.
enum FrontierEncounters {
    enum Kind: String, Codable {
        case campaign   // one-shot den; permanent clear; gate denominator
        case landmark   // named holding; first clear permanent, then renewable
        case renewable  // named holding contract; respawns
        case relief     // difficulty-relief pack; neither gate nor holding
    }

    struct Holding {
        let id: String
        let name: String
        /// combat | supply | materials — what the holding is for,
        /// stated in the march composer before the player commits.
        let role: String
        let kind: Kind
        /// Position on the 24-cell offline wilds grid (densPoint
        /// maps it into the Frost Dens region; high x / low y is
        /// the concept's top-right).
        let x: Int
        let y: Int
        let level: Int
        let amount: Int
        let respawnSeconds: Double
    }

    /// The seeded holdings. Stable ids: existing saves gain any
    /// missing holding on load, never duplicates.
    static let holdings: [Holding] = [
        Holding(id: "holding-rimehold", name: "Rimehold", role: "combat",
                kind: .landmark, x: 21, y: 3, level: 5, amount: 600,
                respawnSeconds: 12 * 3600),
        Holding(id: "holding-tomekeeper", name: "Tomekeeper's Hollow", role: "materials",
                kind: .renewable, x: 17, y: 7, level: 3, amount: 240,
                respawnSeconds: 12 * 3600),
        Holding(id: "holding-hollowmere", name: "Hollowmere Camp", role: "supply",
                kind: .renewable, x: 13, y: 4, level: 2, amount: 300,
                respawnSeconds: 8 * 3600),
        Holding(id: "holding-galebreak", name: "Galebreak Watch", role: "combat",
                kind: .renewable, x: 19, y: 12, level: 4, amount: 360,
                respawnSeconds: 12 * 3600),
    ]

    static func holding(id: String) -> Holding? {
        holdings.first { $0.id == id }
    }

    /// Respawn interval for a node kind/role. Campaign and relief
    /// never respawn (nil).
    static func respawnSeconds(kind: Kind, holdingId: String) -> Double? {
        switch kind {
        case .campaign, .relief: return nil
        case .landmark, .renewable:
            return holding(id: holdingId)?.respawnSeconds ?? 2 * 3600
        }
    }

    /// Tome reward for a victory, by encounter kind/role.
    /// TARGET (r6 retune, stated): one full skill tree is 295
    /// primary tomes; campaign dens pay ~120 lifetime. The
    /// renewable source must sustain the remaining ~175 over
    /// roughly TWO WEEKS of daily play — not maxed in a day
    /// (r6: old rates yielded ~400/day AP-capped), not a wall.
    /// Cooldown capacity/day: Rimehold 2x6 + Tomekeeper 2x5 +
    /// Hollowmere 3x3 + Galebreak 2x3 = 37 primary tomes at
    /// perfect 24h rotation (37/day ceiling; full 295 tree in
    /// ~8 days at that ceiling); a two-session day lands
    /// ~18-22 depending on session timing, so the post-campaign
    /// ~175 remainder takes ~8-9.7 days, full tree renewable-
    /// only ~13.4-16.4 days (r7 math correction).
    /// AP (28 marches/day max) never binds before cooldowns.
    static func tomeReward(kind: Kind, role: String?) -> (primary: Int, secondary: Int) {
        switch kind {
        case .campaign, .relief: return (10, 5)
        case .landmark: return (6, 3)
        case .renewable:
            return role == "materials" ? (5, 3) : (3, 2)
        }
    }

    /// Perfect-rotation primary tomes/day from holdings —
    /// the falsifiable ceiling behind the target above.
    static var maxDailyPrimaryTomes: Double {
        holdings.reduce(0) { sum, h in
            sum + (86400 / h.respawnSeconds)
                * Double(tomeReward(kind: h.kind, role: h.role).primary)
        }
    }

    /// Resource loot for a victory. Campaign keeps the slice-1
    /// wood/food split; supply holdings pay double food/wood,
    /// the landmark pays gold as well.
    static func resourceLoot(kind: Kind, role: String?, amount: Int) -> [String: Int] {
        let per = amount / 2
        switch kind {
        case .landmark:
            return ["wood": per, "food": per, "gold": amount / 3]
        default: // supply holdings: 2.5x a comparable den (r7 math)
            return ["wood": per, "food": per]
        }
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
    /// `campaignClearedCount` / `campaignTotalCount` count ONLY
    /// campaign dens (kingdom slice 4): renewable encounters and
    /// relief packs are never in the denominator, so a respawn
    /// can never relock the Frostfront.
    static func stages(citadelLevel: Int, hasBarracks: Bool,
                       allianceJoined: Bool,
                       campaignClearedCount: Int, campaignTotalCount: Int,
                       seasonSystemsReady: Bool) -> [StageState] {
        let frostfrontOpen = campaignTotalCount > 0 && campaignClearedCount >= campaignTotalCount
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
    /// City preset, DERIVED from the district (round 4, congestion
    /// build): the zoom that fits the 1024x512pt capital district
    /// into the viewport at 80% of its width and 72% of its height (slice 11, Henry: needs more work — mock district fills frame),
    /// so the district sits in open green terrain instead of
    /// filling the whole frame. The old hard-coded 0.65 made the
    /// district 666x333pt in a 294pt band — by arithmetic it could
    /// not show open ground. Callers pass the viewport they have;
    /// a zero viewport falls back to the 844x390 full-bleed frame
    /// (844x390 -> 0.548).
    static func cityZoom(viewportWidth vw: Double, viewportHeight vh: Double) -> Double {
        let w = vw > 0 ? vw : 844, h = vh > 0 ? vh : 390
        return clampZoom(min(w * 0.80 / 1024, h * 0.72 / 512))
    }
    /// World preset: district and surroundings (review §3.3).
    /// A FIXED constant, not derived from the district (Codex
    /// correction, Dec 10: the brief's old "derived" claim was
    /// wrong — City is the derived one). 0.30 -> 0.36 in the
    /// world-zoom lane (Codex's value, parent's reconciliation):
    /// the district lands at ~39.4% of the full frame vs the
    /// concept's 40.8%. Claude's 0.40 is NOT used — it would sit
    /// within 5% of the derived cityZoom 0.419, nearly collapsing
    /// World into City, and that touches the OPEN City-preset
    /// decision (Henry's call).
    static let worldPreset: Double = 0.36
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
    /// the centre is the world centre on that axis. With a region
    /// (Claude A1.8: the City camera clamps to the capital + 8 cells),
    /// the same rule applies inside that rect instead of the world.
    static func clampCenter(_ center: (x: Double, y: Double), zoom: Double,
                            viewport: (width: Double, height: Double),
                            region: (x: Double, y: Double, width: Double, height: Double)? = nil) -> (x: Double, y: Double) {
        let (ox, oy, ow, oh) = region ?? (0, 0, WorldCamera.worldWidth, WorldCamera.worldHeight)
        func clamp1(_ c: Double, view: Double, origin: Double, size: Double) -> Double {
            let half = view / (2 * zoom)
            if half * 2 >= size { return origin + size / 2 }
            return min(max(c, origin + half), origin + size - half)
        }
        return (clamp1(center.x, view: viewport.width, origin: ox, size: ow),
                clamp1(center.y, view: viewport.height, origin: oy, size: oh))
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
    static let frostfront = (x: 112.0, y: 8.0, w: 16.0, h: 16.0)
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
        // Round 4: the capital is grass — the district floor is
        // green now, so the detail tints (blobs + dots) are grass
        // tones, not brown. The .earth case stays for the enum; no
        // region returns it.
        if inside(capital) { return .grass }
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

/// Kingdom slice 3: fog map edges. Locked regions read as drifting
/// fog banks over a feathered wash, not a flat diamond plate with a
/// diagram outline; the world boundary itself fades into a designed
/// vignette instead of ending at a hard matte edge. Pure layout math
/// (cell space), offline-tested; WorldMapView only paints it. Region
/// labels and accessibility ids live in MapView and are untouched —
/// fog veils ground and props, never the name/requirement pill.
enum FogField {
    /// One fog bank: a cloud-art sprite centred on a cell, sized in
    /// cells, drifting slowly around its anchor.
    struct Bank: Equatable {
        /// Centre in world cells.
        var u: Double
        var v: Double
        /// Sprite width in cells (height is half, matching the
        /// 2:1 cloud art and the isometric ground plane).
        var widthCells: Double
        /// Paint opacity, 0...1.
        var opacity: Double
        /// Which of the three unique cloud sprites (0...2).
        var cloud: Int
        /// Drift phase in radians and amplitude in cells. Drift is a
        /// bounded sine around the anchor, so a bank never wanders
        /// off its region or uncovers the frontier permanently.
        var phase: Double
        var driftCells: Double
    }

    /// Deterministic bank layout for a locked region rect (cells).
    /// Two populations: a perimeter ring straddling the region
    /// boundary (this is what dissolves the diamond edge — banks sit
    /// ON the line, half in, half out) and an interior scatter that
    /// veils detail. Density scales with area; placement is seeded
    /// by region origin so captures are stable and regions differ.
    /// The label centre keeps a clear radius: the name pill is
    /// screen-space, but a bank parked exactly under it would still
    /// fight the text at world zoom.
    static func banks(for rect: (x: Double, y: Double, w: Double, h: Double)) -> [Bank] {
        let seedU = Int(rect.x), seedV = Int(rect.y)
        func hash(_ i: Int, _ salt: Int) -> Double {
            TerrainField.variationHash(seedU &* 131 &+ i, seedV &* 17 &+ salt, 0xF06)
        }
        var out: [Bank] = []
        // Perimeter ring: walk the rect boundary at ~6-cell spacing
        // with seeded jitter across the line (±2 cells).
        let perimeter = 2 * (rect.w + rect.h)
        let ringCount = max(8, Int(perimeter / 6))
        for i in 0..<ringCount {
            let t = Double(i) / Double(ringCount) * perimeter
            var u: Double, v: Double
            if t < rect.w { u = rect.x + t; v = rect.y }
            else if t < rect.w + rect.h { u = rect.x + rect.w; v = rect.y + (t - rect.w) }
            else if t < 2 * rect.w + rect.h { u = rect.x + rect.w - (t - rect.w - rect.h); v = rect.y + rect.h }
            else { u = rect.x; v = rect.y + rect.h - (t - 2 * rect.w - rect.h) }
            u += (hash(i, 1) - 0.5) * 4
            v += (hash(i, 2) - 0.5) * 4
            out.append(Bank(u: u, v: v,
                            widthCells: 12 + hash(i, 3) * 8,
                            opacity: 0.52 + hash(i, 4) * 0.22,
                            cloud: i % 3,
                            phase: hash(i, 5) * 2 * Double.pi,
                            driftCells: 0.4 + hash(i, 6) * 0.5))
        }
        // Interior scatter: one bank per ~110 cells². Label
        // clearance is FOOTPRINT-aware (r5 N11): the bank's whole
        // sprite plus its full drift amplitude must stay off the
        // label centre, not just its anchor — a 4-cell centre
        // radius under a 13-21-cell sprite cleared nothing.
        let cx = rect.x + rect.w / 2, cy = rect.y + rect.h / 2
        let innerCount = max(4, Int(rect.w * rect.h / 110))
        var placed = 0, attempt = 0
        while placed < innerCount && attempt < innerCount * 12 {
            attempt += 1
            let u = rect.x + 2 + hash(1000 + attempt, 7) * max(1, rect.w - 4)
            let v = rect.y + 2 + hash(1000 + attempt, 8) * max(1, rect.h - 4)
            let width = min(13 + hash(1000 + attempt, 9) * 8, rect.w * 0.55)
            let drift = 0.4 + hash(1000 + attempt, 12) * 0.5
            if hypot(u - cx, v - cy) < width / 2 + drift + 2 { continue }
            out.append(Bank(u: u, v: v,
                            widthCells: width,
                            opacity: 0.44 + hash(1000 + attempt, 10) * 0.22,
                            cloud: (placed + 1) % 3,
                            phase: hash(1000 + attempt, 11) * 2 * Double.pi,
                            driftCells: drift))
            placed += 1
        }
        return out
    }

    /// Drift offset in cells at time t (seconds). Bounded by the
    /// bank's amplitude on each axis and periodic, so the frontier
    /// breathes without ever opening a permanent clear lane.
    static func driftOffset(for bank: Bank, at t: Double) -> (du: Double, dv: Double) {
        let w = 2 * Double.pi / 48 // one slow 48s cycle
        // Both axes share the 48s period (r5 N12: dv at 0.83w
        // made the combined drift 57.8s-periodic, not 48s).
        return (sin(t * w + bank.phase) * bank.driftCells,
                cos(t * w + bank.phase * 1.7) * bank.driftCells * 0.6)
    }

    /// Feathered wash opacity by normalized depth into a region
    /// (0 at the boundary, 1 at the centre): zero AT the line so
    /// there is no hard diamond edge, rising smoothly inward. The
    /// renderer samples this as gradient stops.
    /// Gradient end radius for a region quad (squashed space,
    /// r7): the MINIMUM distance from the quad centre to any
    /// edge. Every boundary point is at least that far from the
    /// centre, so ending the gradient there makes wash opacity
    /// exactly zero on the WHOLE boundary for any aspect ratio
    /// (r6's sqrt(1/2) fraction only fit square regions;
    /// thawWar is 24x32 and leaked ~8% at its nearest edge).
    static func washEndRadius(corners: [(x: Double, y: Double)]) -> Double {
        guard corners.count >= 3 else { return 0 }
        let cx = corners.map(\.x).reduce(0, +) / Double(corners.count)
        let cy = corners.map(\.y).reduce(0, +) / Double(corners.count)
        var best = Double.greatestFiniteMagnitude
        for i in corners.indices {
            let a = corners[i], b = corners[(i + 1) % corners.count]
            let dx = b.x - a.x, dy = b.y - a.y
            let len2 = dx * dx + dy * dy
            let t = len2 == 0 ? 0 : min(1, max(0, ((cx - a.x) * dx + (cy - a.y) * dy) / len2))
            let px = a.x + t * dx - cx, py = a.y + t * dy - cy
            best = min(best, (px * px + py * py).squareRoot())
        }
        return best
    }

    static func washOpacity(depth: Double) -> Double {
        let d = min(1, max(0, depth))
        return 0.30 * d * d * (3 - 2 * d) // smoothstep
    }

    /// World-edge vignette opacity by normalized radius from the
    /// world centre (0 centre, 1 at the diamond corners): clear
    /// through the playable middle, deepening only near the
    /// boundary so the map ends in mist/shadow, not a matte cut.
    static func vignetteOpacity(radius: Double) -> Double {
        let r = min(1, max(0, radius))
        guard r > 0.55 else { return 0 }
        let t = (r - 0.55) / 0.45
        return 0.55 * t * t * (3 - 2 * t)
    }
}

/// The district placement model (Claude Code review, Dec 9 — the 8x8
/// slot lattice is gone, not rotated). A building stands on a CELL +
/// FOOTPRINT in the 128x128 world grid, not on one of 64 lattice
/// points: cell = the footprint's top-left cell (world cells),
/// footprint = (w, h) in cells (Citadel 3x3, everything else 2x2).
/// The old slot model survives only as a server-compat shim:
/// plotCell(slot:) maps a server slot to its old 2x2 plot origin, and
/// slotForCell maps a free cell back to its plot for the online build
/// API (which still takes a slot). Nothing in the client places by
/// slot any more. Pure math, offline-tested.
enum DistrictGrid {
    /// The capital district in world cells (MAP-SPEC §1).
    static let capitalOrigin = (x: 56.0, y: 56.0)
    static let capitalSize = 16.0

    /// Old 8x8 plot origin for a server slot (0..<64): each plot is
    /// 2x2 cells. Kept ONLY for decoding old saves and the online
    /// snapshot mapper — never a placement input.
    static func plotCell(slot: Int) -> (x: Double, y: Double) {
        (capitalOrigin.x + Double(slot % 8) * 2,
         capitalOrigin.y + Double(slot / 8) * 2)
    }

    /// Plot index (0..<64) for a cell — the online build API shim.
    /// Cells outside the district clamp to the nearest plot.
    static func slotForCell(_ cell: (x: Double, y: Double)) -> Int {
        let px = min(7, max(0, Int(floor((cell.x - capitalOrigin.x) / 2))))
        let py = min(7, max(0, Int(floor((cell.y - capitalOrigin.y) / 2))))
        return py * 8 + px
    }

    /// Where a building stands, in CELL coordinates: the footprint's
    /// centre, shifted half a cell toward the front (south) corner,
    /// so the block rises out of its plot with ground contact. For a
    /// 2x2 plot this reproduces the old cellGround exactly
    /// (origin + (1.5, 1.5)); the Citadel's 3x3 footprint grounds at
    /// (64, 64) instead of the old 2x2 plot's (63.5, 63.5).
    static func groundCell(cell: (x: Double, y: Double),
                           footprint: (w: Double, h: Double)) -> (x: Double, y: Double) {
        (cell.x + footprint.w / 2 + 0.5, cell.y + footprint.h / 2 + 0.5)
    }

    /// Footprint-rect containment: is the cell inside
    /// [origin, origin + footprint)?
    static func footprintContains(cell: (x: Double, y: Double),
                                  origin: (x: Double, y: Double),
                                  footprint: (w: Double, h: Double)) -> Bool {
        cell.x >= origin.x && cell.x < origin.x + footprint.w
            && cell.y >= origin.y && cell.y < origin.y + footprint.h
    }

    /// Rectangle overlap test for two footprints.
    static func footprintsOverlap(a: (x: Double, y: Double, w: Double, h: Double),
                                  b: (x: Double, y: Double, w: Double, h: Double)) -> Bool {
        a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h
    }

    /// Can a footprint be placed at this cell — inside the district
    /// and overlapping no existing footprint?
    static func canPlace(cell: (x: Double, y: Double),
                         footprint: (w: Double, h: Double),
                         existing: [(x: Double, y: Double, w: Double, h: Double)]) -> Bool {
        guard cell.x >= capitalOrigin.x, cell.y >= capitalOrigin.y,
              cell.x + footprint.w <= capitalOrigin.x + capitalSize,
              cell.y + footprint.h <= capitalOrigin.y + capitalSize else { return false }
        let rect = (x: cell.x, y: cell.y, w: footprint.w, h: footprint.h)
        return !existing.contains { footprintsOverlap(a: rect, b: $0) }
    }

    /// Inverse of the 2:1 isometric projection (the single source of
    /// truth — WorldMapGeometry.unproject delegates here): canvas
    /// point -> cell coordinates. P(u,v) = (32*(u-v) + 4096,
    /// 16*(u+v)), so u = (x-4096)/64 + y/32, v = y/32 - (x-4096)/64.
    static func unproject(canvasPoint p: (x: Double, y: Double)) -> (x: Double, y: Double) {
        let dx = p.x - 4096
        return (dx / 64 + p.y / 32, p.y / 32 - dx / 64)
    }

    /// What a canvas tap resolves to (Claude #3): one pure pick in
    /// cell space, offline-tested. The canvas tap gesture calls this
    /// and the canvas dispatches — no per-building hit-testing.
    enum PickResult: Equatable {
        /// A building's footprint (or its 1-cell sprite-overhang
        /// margin) — the building id.
        case building(String)
        /// A frost-den node within 1 cell — the node id.
        case node(String)
        /// An empty district cell (in [56,72)^2).
        case district(cell: (x: Double, y: Double))
        /// Any other cell inside the 128x128 world.
        case ground(cell: (x: Double, y: Double))
        /// Outside the world entirely.
        case none

        static func == (a: PickResult, b: PickResult) -> Bool {
            switch (a, b) {
            case (.building(let x), .building(let y)): return x == y
            case (.node(let x), .node(let y)): return x == y
            case (.district(let x), .district(let y)): return x == y
            case (.ground(let x), .ground(let y)): return x == y
            case (.none, .none): return true
            default: return false
            }
        }
    }

    /// Pure projection picking: canvas point -> unproject -> the
    /// topmost thing under it. Buildings win over dens (they never
    /// overlap in the world, but the order is explicit); exact
    /// footprint containment wins over the 1-cell sprite margin, so
    /// a tap between two neighbours resolves to the one it is
    /// actually on.
    /// spriteMargin: the 1-cell overhang for sprite taps (a tap on
    /// the upper half of a sprite unprojects north of its footprint).
    /// Build mode passes false: the build grid IS the cell picker,
    /// and the margin claims empty cells next to buildings — a tap
    /// on empty cell (60,62) unprojects ~0.7 cells off-centre, inside
    /// the farm's margin, and opened the farm's sheet instead of the
    /// Build sheet (CI 48673272866 testCityHUD). Exact footprints
    /// still select buildings in build mode; only the margin is off.
    static func pick(canvasPoint p: (x: Double, y: Double),
                     buildings: [(id: String, cell: (x: Double, y: Double), footprint: (w: Double, h: Double))],
                     nodes: [(id: String, point: (x: Double, y: Double))],
                     spriteMargin: Bool = true) -> PickResult {
        let cell = unproject(canvasPoint: p)
        // Exact footprint containment first.
        for b in buildings where footprintContains(cell: cell, origin: b.cell,
                                                   footprint: b.footprint) {
            return .building(b.id)
        }
        // Then the 1-cell sprite-overhang margin (a tap on the upper
        // half of a sprite unprojects north of its footprint — for
        // the Citadel the sprite centre is ~2 cells north). First
        // margin match wins; margins only overlap at shared edges.
        // Skipped in build mode (spriteMargin false): see above.
        if spriteMargin {
            for b in buildings {
                let rx = (x: b.cell.x - 1, w: b.footprint.w + 2)
                let ry = (y: b.cell.y - 1, h: b.footprint.h + 2)
                if cell.x >= rx.x && cell.x < rx.x + rx.w
                    && cell.y >= ry.y && cell.y < ry.y + ry.h {
                    return .building(b.id)
                }
            }
        }
        // Den nodes within 1 cell.
        var bestNode: (id: String, d: Double)? = nil
        for n in nodes {
            let dx = n.point.x - cell.x, dy = n.point.y - cell.y
            let d = dx * dx + dy * dy
            if d <= 1 && (bestNode == nil || d < bestNode!.d) { bestNode = (n.id, d) }
        }
        if let bestNode { return .node(bestNode.id) }
        // The district itself.
        if cell.x >= capitalOrigin.x && cell.x < capitalOrigin.x + capitalSize
            && cell.y >= capitalOrigin.y && cell.y < capitalOrigin.y + capitalSize {
            return .district(cell: cell)
        }
        // Open ground inside the world.
        if cell.x >= 0 && cell.x < 128 && cell.y >= 0 && cell.y < 128 {
            return .ground(cell: cell)
        }
        return .none
    }
}

/// One shared world camera (Claude A1.4/A1.9): centre (canvas coords)
/// + zoom + mode + generation, owned by RootView and passed to both
/// tabs. City and World are presets on ONE persistent camera, not two
/// independent cameras with a hard cut between them — switching tabs
/// is a camera move, not a reload. The views write centre/zoom
/// directly during gestures (no generation bump — the receipt must
/// not reset every frame) and call goTo/commit when the move settles.
final class WorldCameraModel: ObservableObject {
    @Published var center: (x: Double, y: Double) = (4096, 2048)
    @Published var zoom: Double = WorldCamera.cityZoom(viewportWidth: 844, viewportHeight: 390)
    @Published var mode: String = "City"
    @Published var generation = 0
    /// Viewport of the tab that last committed (used for clamping).
    /// Full-bleed frame since round 4 (was the 844x294 band).
    var viewport: (width: Double, height: Double) = (844, 390)
    /// Optional clamp region (the City tab clamps to the capital + 8
    /// cells, A1.8); nil = the whole world.
    var clampRegion: (x: Double, y: Double, width: Double, height: Double)? = nil

    /// The city zoom for this tab's viewport, derived from the
    /// district (round 4): the district fits the frame with open
    /// green around it instead of a hard-coded 0.65.
    func cityZoom() -> Double {
        WorldCamera.cityZoom(viewportWidth: viewport.width, viewportHeight: viewport.height)
    }

    func clampedCenter(_ c: (x: Double, y: Double), zoom z: Double) -> (x: Double, y: Double) {
        MapCamera.clampCenter(c, zoom: z, viewport: viewport, region: clampRegion)
    }

    /// Preset / committed move: clamp, set, bump the generation.
    func goTo(center c: (x: Double, y: Double), zoom z: Double, mode m: String) {
        let cz = WorldCamera.clampZoom(z)
        center = clampedCenter(c, zoom: cz)
        zoom = cz
        mode = m
        generation += 1
    }

    /// End of a gesture: clamp the current centre/zoom and bump.
    func commit(mode m: String) {
        let cz = WorldCamera.clampZoom(zoom)
        center = clampedCenter(center, zoom: cz)
        zoom = cz
        mode = m
        generation += 1
    }

    /// One on-screen +/− step, about the viewport centre.
    func zoomStep(closer: Bool) {
        goTo(center: center, zoom: WorldCamera.zoomed(zoom, closer: closer), mode: "Custom")
    }
}

// MARK: - Kingdom slice 1: queue slots + quest pill (unblock + nag)
//
// Tiles Survive's retention engine is visible queue state: slot
// counts on the home screen, idle slots that nag, countdowns on the
// buildings themselves. These are the pure-math halves; the views
// render them, LocalSim enforces them.

/// Pure progress math for the in-world countdown ring. A missing
/// or degenerate start reads as an empty ring, never a full one:
/// the chip still carries the exact remaining time as text.
enum CountdownRing {
    static func progress(startsAt: Date?, endsAt: Date, now: Date = Date()) -> Double {
        guard let startsAt else { return 0 }
        let total = endsAt.timeIntervalSince(startsAt)
        guard total > 0, total.isFinite else { return 0 }
        let elapsed = now.timeIntervalSince(startsAt)
        guard elapsed.isFinite else { return 0 }
        return min(1, max(0, elapsed / total))
    }
}

/// Queue slot counts (MATCH 1: exactly one queue of each kind).
/// The counts live here so the slot column, the queues screen and
/// the sim's guards can never disagree about how many slots exist.
enum QueueSlots {
    enum Kind: String, CaseIterable {
        case build, train, research
        var title: String {
            switch self {
            case .build: return "Build"
            case .train: return "Train"
            case .research: return "Research"
            }
        }
        var idleNudge: String {
            switch self {
            case .build: return "Build queue is free — raise a building"
            case .train: return "Barracks is idle — train some troops"
            case .research: return "Academy bench is free — start a discovery"
            }
        }
    }

    /// Slots per kind. One builder, one barracks queue, one academy
    /// bench — a second slot is a future unlock, never a silent
    /// second queue.
    static func slots(for kind: Kind) -> Int { 1 }

    struct SlotState: Equatable {
        let kind: Kind
        let busy: Int
        let total: Int
        /// Soonest completion among busy slots, for the countdown.
        let nextEndsAt: Date?
        var idle: Int { max(0, total - busy) }
        var hasIdle: Bool { idle > 0 }
        /// "0/1" busy/total, the Tiles Survive slot readout.
        var readout: String { "\(busy)/\(total)" }
    }

    static func state(kind: Kind, busyEndsAt: [Date]) -> SlotState {
        SlotState(kind: kind, busy: min(busyEndsAt.count, slots(for: kind)),
                  total: slots(for: kind), nextEndsAt: busyEndsAt.min())
    }
}

/// What the home quest pill shows. The old pill picked the first
/// unclaimed, incomplete quest — so a CLAIMABLE quest vanished from
/// home the moment it completed (Codex flag, Dec 10), and a quest
/// whose work was already running read "0/1" for the whole build
/// (the confirmed first-session drop-off). Priority now:
/// claimable first (nag to collect), then in-progress with its live
/// countdown, then the next incomplete quest, then done.
enum QuestPill {
    struct QuestState: Equatable {
        let id: String
        let title: String
        let progress: Int
        let target: Int
        let claimed: Bool
        var claimable: Bool { !claimed && progress >= target }
        var incomplete: Bool { !claimed && progress < target }
    }

    enum Display: Equatable {
        /// A finished quest waiting to be collected.
        case claim(QuestState)
        /// Work for this quest is already running; endsAt is when
        /// the running queue/march lands.
        case inProgress(QuestState, endsAt: Date)
        /// The next quest to start.
        case next(QuestState)
        case allDone
    }

    /// Which running work advances a quest, by queue kind. Battle
    /// advances on a march arrival; summon/speedup are instant
    /// actions with no running state.
    static func runningKind(forQuest id: String) -> String? {
        switch id {
        case "build": return "build"
        case "train": return "train"
        case "research": return "research"
        case "battle": return "march"
        default: return nil
        }
    }

    /// quests in display order; runningEndsAt maps queue kind
    /// ("build"/"train"/"research"/"march") to its soonest end.
    static func display(quests: [QuestState],
                        runningEndsAt: [String: Date]) -> Display {
        if let claim = quests.first(where: { $0.claimable }) {
            return .claim(claim)
        }
        let incomplete = quests.filter { $0.incomplete }
        // A quest already being worked on outranks an unstarted one:
        // the pill's job mid-build is to show the build landing.
        for q in incomplete {
            if let kind = runningKind(forQuest: q.id),
               let endsAt = runningEndsAt[kind] {
                return .inProgress(q, endsAt: endsAt)
            }
        }
        if let next = incomplete.first { return .next(next) }
        return .allDone
    }
}

/// Local-only retention counters (kingdom slice 1, other-guys r2:
/// "no analytics exist, so retention is unmeasurable"). Pure value
/// type; GameState persists it to UserDefaults. NOTHING leaves the
/// device — no network, no SDK. Read via the debug summary.
struct LocalAnalytics: Codable, Equatable {
    var installAt: Date?
    var sessionCount: Int = 0
    var totalSessionSeconds: Double = 0
    /// Seconds each queue sat idle while the app was in use
    /// (sampled per refresh tick, dt capped — away time excluded).
    var queueIdleSeconds: [String: Double] = [:]
    /// Time from session start to the player's first action,
    /// most recent session + running average inputs.
    var lastTimeToFirstActionSeconds: Double?
    var firstActionSamples: Int = 0
    var totalTimeToFirstActionSeconds: Double = 0
    var eventCounts: [String: Int] = [:]
    /// Return rhythm (kingdom slice 2): how often the player comes
    /// back after a real absence, how long they were away, and
    /// whether the offline bank capped / got collected.
    var returnCount: Int = 0
    var totalAwaySeconds: Double = 0
    var lastAwaySeconds: Double?
    var cappedReturnCount: Int = 0
    var bankCollectCount: Int = 0

    // decodeIfPresent throughout: counters saved by an older build
    // (missing newer fields) must load, not reset.
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        installAt = try c.decodeIfPresent(Date.self, forKey: .installAt)
        sessionCount = try c.decodeIfPresent(Int.self, forKey: .sessionCount) ?? 0
        totalSessionSeconds = try c.decodeIfPresent(Double.self, forKey: .totalSessionSeconds) ?? 0
        queueIdleSeconds = try c.decodeIfPresent([String: Double].self, forKey: .queueIdleSeconds) ?? [:]
        lastTimeToFirstActionSeconds = try c.decodeIfPresent(Double.self, forKey: .lastTimeToFirstActionSeconds)
        firstActionSamples = try c.decodeIfPresent(Int.self, forKey: .firstActionSamples) ?? 0
        totalTimeToFirstActionSeconds = try c.decodeIfPresent(Double.self, forKey: .totalTimeToFirstActionSeconds) ?? 0
        eventCounts = try c.decodeIfPresent([String: Int].self, forKey: .eventCounts) ?? [:]
        returnCount = try c.decodeIfPresent(Int.self, forKey: .returnCount) ?? 0
        totalAwaySeconds = try c.decodeIfPresent(Double.self, forKey: .totalAwaySeconds) ?? 0
        lastAwaySeconds = try c.decodeIfPresent(Double.self, forKey: .lastAwaySeconds)
        cappedReturnCount = try c.decodeIfPresent(Int.self, forKey: .cappedReturnCount) ?? 0
        bankCollectCount = try c.decodeIfPresent(Int.self, forKey: .bankCollectCount) ?? 0
    }

    /// countsAsSession: only a same-process foreground return is a
    /// new session here; a cold launch already counted one in
    /// recordSessionStart, and counting both doubled sessions (r4 D6).
    mutating func recordReturn(awaySeconds: Double, capped: Bool,
                               countsAsSession: Bool = false) {
        guard awaySeconds >= OfflineBank.thresholdSeconds else { return }
        returnCount += 1
        if countsAsSession { sessionCount += 1 }
        totalAwaySeconds += awaySeconds
        lastAwaySeconds = awaySeconds
        if capped { cappedReturnCount += 1 }
        eventCounts["return", default: 0] += 1
    }

    mutating func recordBankCollect() {
        // No eventCounts here: GameState.recordAction("bank_collect")
        // owns the event, counting it in both places doubled it.
        bankCollectCount += 1
    }

    mutating func recordSessionStart(now: Date) {
        if installAt == nil { installAt = now }
        sessionCount += 1
        eventCounts["session_start", default: 0] += 1
    }

    mutating func recordEvent(_ name: String, count: Int = 1) {
        eventCounts[name, default: 0] += max(0, count)
    }

    mutating func recordFirstAction(sessionStart: Date, now: Date) {
        let dt = max(0, now.timeIntervalSince(sessionStart))
        lastTimeToFirstActionSeconds = dt
        firstActionSamples += 1
        totalTimeToFirstActionSeconds += dt
    }

    mutating func accumulateIdle(kind: String, seconds: Double) {
        guard seconds > 0 else { return }
        queueIdleSeconds[kind, default: 0] += seconds
    }

    func daysSinceInstall(now: Date) -> Int {
        guard let installAt else { return 0 }
        return max(0, Int(now.timeIntervalSince(installAt) / 86_400))
    }

    var averageTimeToFirstActionSeconds: Double? {
        firstActionSamples > 0
            ? totalTimeToFirstActionSeconds / Double(firstActionSamples) : nil
    }
}

/// Capped offline bank + welcome-back receipt (kingdom slice 2).
/// Away production banks up to the cap instead of accruing without
/// limit; jobs and marches still resolve on real elapsed time.
/// No punishment for missed days (nothing decays, streaks aside),
/// and no paid relief — the cap is the same for everyone and the
/// bank is collected free. Pure math so the offline harness can
/// lock the cap. Cap hours are a balance proposal (plan acceptance
/// example: 14h away → 8h banked, capped); Henry can retune the
/// one constant.
enum OfflineBank {
    /// Away production banks for at most this long.
    static let capSeconds: Double = 8 * 3600
    /// Shorter absences accrue directly — no receipt, no nag.
    static let thresholdSeconds: Double = 5 * 60

    static func bankedSeconds(awaySeconds: Double) -> Double {
        min(max(0, awaySeconds), capSeconds)
    }
    static func isCapped(awaySeconds: Double) -> Bool {
        awaySeconds > capSeconds
    }
    /// 0...1 for the visible fill meter.
    static func fillFraction(bankedSeconds: Double) -> Double {
        min(1, max(0, bankedSeconds / capSeconds))
    }
    /// "14h 02m" / "35m" / "8h 00m".
    static func formatDuration(_ seconds: Double) -> String {
        // Clamp before Int(): a persisted receipt is external data
        // and a pathological value must not trap (r4 D12).
        let total = Int(min(max(0, seconds.isFinite ? seconds : 0), 366 * 86_400).rounded())
        let h = total / 3600, m = (total % 3600) / 60
        if h > 0 { return String(format: "%dh %02dm", h, m) }
        return "\(m)m"
    }

    /// What the welcome-back sheet shows. Persisted with the bank
    /// until collected, so a relaunch never double-awards and
    /// dismissing the sheet never loses the gains.
    struct Receipt: Codable, Equatable {
        var awaySeconds: Double
        var bankedSeconds: Double
        /// Banked production by resource kind raw value.
        var gains: [String: Double]
        /// Work that finished while away (build/train/research).
        var completedLabels: [String]

        var capped: Bool { OfflineBank.isCapped(awaySeconds: awaySeconds) }
        var fillFraction: Double { OfflineBank.fillFraction(bankedSeconds: bankedSeconds) }
        /// "Away 14h 02m · Banked 8h 00m (capped)"
        var summaryLine: String {
            let away = OfflineBank.formatDuration(awaySeconds)
            // Short absence, nothing banked: the receipt exists for
            // the finished work, not a "Banked 0m" non-event (r4 D3).
            if bankedSeconds < 60 && gains.isEmpty {
                return "Away \(away) · Work finished"
            }
            let banked = OfflineBank.formatDuration(bankedSeconds)
            return capped
                ? "Away \(away) · Banked \(banked) (capped)"
                : "Away \(away) · Banked \(banked)"
        }
        var sortedGains: [(ResourceKind, Double)] {
            ResourceKind.allCases.compactMap { kind in
                guard let v = gains[kind.rawValue], v > 1 else { return nil }
                return (kind, v)
            }
        }
    }
}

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
enum WorldCamera {
    /// Ground-plane tilt: 1.0 is top-down flat, 0 is edge-on.
    static let tilt: Double = 0.62
    /// Vertical margin so tall buildings at the top don't clip.
    static let horizon: Double = 120
    /// The world frame the mock is drawn on (1920x1080 landscape).
    static let worldWidth: Double = 1920
    static let worldHeight: Double = 1080
    /// Pinch zoom limits (the camera never leaves the world).
    static let minZoom: Double = 0.15
    static let maxZoom: Double = 2.5
    /// The fit view never zooms past half scale on a phone.
    static let maxFitZoom: Double = 0.5
    /// Default city zoom: the middle ground between the close city
    /// view and the district view the review calls for.
    static let defaultCityZoom: Double = 1.5
    /// On-screen +/− step.
    static let zoomStepFactor: Double = 1.25

    /// Project a world point onto the tilted screen plane.
    static func project(x: Double, y: Double) -> (x: Double, y: Double) {
        (x, y * tilt + horizon)
    }

    /// Projected height of the world frame on the tilted plane.
    static var projectedHeight: Double { worldHeight * tilt + horizon + 40 }

    /// The scale that fits the whole world in a viewport of this size.
    static func fitScale(viewportWidth: Double, viewportHeight: Double) -> Double {
        let fit = min(viewportWidth / worldWidth, viewportHeight / projectedHeight)
        return min(maxFitZoom, max(minZoom, fit))
    }

    static func clampZoom(_ scale: Double) -> Double {
        min(maxZoom, max(minZoom, scale))
    }

    /// One on-screen +/− step from the current scale.
    static func zoomed(_ scale: Double, closer: Bool) -> Double {
        clampZoom(scale * (closer ? zoomStepFactor : 1 / zoomStepFactor))
    }
}

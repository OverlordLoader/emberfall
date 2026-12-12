import Foundation
import Combine
import CoreGraphics

// MARK: - LocalSim
//
// The OFFLINE game. When Henry's server isn't connected (no sign-in, no
// network), Emberfall Kingdom is fully playable as a local PvE game: city
// building, resource accrual with idle progress, troop training, research,
// frost-node marches with locally-resolved battles, commander summoning with
// pity, quests, and the welcome track.
//
// IMPORTANT SCOPE RULE: this sim only ever runs offline. When online, the
// server is authoritative and the client never computes outcomes —
// LocalSim is not consulted. The local battle resolver mirrors the server
// formula from SERVER_DESIGN §3.3 so the two games feel consistent, but
// local results never leave the device.

@MainActor
final class LocalSim: ObservableObject {

    // MARK: - Persisted state

    struct ResourceState: Codable {
        var amount: Double
        var ratePerSec: Double
        var cap: Double
        var updatedAt: Date
    }
    struct BuildingRec: Codable, Identifiable {
        var id: String
        var type: String
        var level: Int
        /// Top-left cell of the footprint (world cells). The old
        /// 8x8 slot lattice is gone (Claude A2.7).
        var cell: CGPoint
        var state: String

        enum CodingKeys: String, CodingKey { case id, type, level, cell, slot, state }

        init(id: String, type: String, level: Int, cell: CGPoint, state: String) {
            self.id = id; self.type = type; self.level = level; self.cell = cell; self.state = state
        }

        /// Old saves stored a slot (0..<64); new saves store the cell.
        /// Decode the cell when present, else migrate the slot through
        /// its old 2x2 plot origin.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            type = try c.decode(String.self, forKey: .type)
            level = try c.decode(Int.self, forKey: .level)
            state = try c.decode(String.self, forKey: .state)
            if let decoded = try c.decodeIfPresent(CGPoint.self, forKey: .cell) {
                cell = decoded
            } else {
                let slot = try c.decode(Int.self, forKey: .slot)
                let p = DistrictGrid.plotCell(slot: slot)
                cell = CGPoint(x: p.x, y: p.y)
            }
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(id, forKey: .id)
            try c.encode(type, forKey: .type)
            try c.encode(level, forKey: .level)
            try c.encode(cell, forKey: .cell)
            try c.encode(DistrictGrid.slotForCell((Double(cell.x), Double(cell.y))), forKey: .slot)
            try c.encode(state, forKey: .state)
        }
    }
    struct QueueRec: Codable, Identifiable {
        var id: String
        var kind: String        // build | train | research
        var refId: String       // building id (build) or "" (train)
        var label: String
        var extra: String       // build: "type:targetLevel" | train: "tier:infantry,cavalry,archers,siege"
        var startsAt: Date
        var endsAt: Date
        // Optional so existing saves remain readable; new queues refund exactly
        // what was paid, even if research changes before cancellation.
        var paidCost: LevelCost? = nil
    }
    struct NodeRec: Codable, Identifiable {
        var id: String
        var x: Int
        var y: Int
        var level: Int
        var name: String
        var amount: Int
        var defeated: Bool
        var weakened: Bool
        // Kingdom slice 4: encounter lifecycle. Custom decode so
        // saves from before slice 4 (no kind/respawn keys) load
        // as campaign dens — synthesized Codable would throw on
        // the missing keys despite the defaults.
        var kind: FrontierEncounters.Kind = .campaign
        var holdingName: String? = nil
        var role: String? = nil
        var respawnAt: Date? = nil
        var generation: Int = 1
        var campaignCleared: Bool = false

        enum CodingKeys: String, CodingKey {
            case id, x, y, level, name, amount, defeated, weakened
            case kind, holdingName, role, respawnAt, generation, campaignCleared
        }

        init(id: String, x: Int, y: Int, level: Int, name: String,
             amount: Int, defeated: Bool, weakened: Bool,
             kind: FrontierEncounters.Kind = .campaign,
             holdingName: String? = nil, role: String? = nil,
             respawnAt: Date? = nil, generation: Int = 1,
             campaignCleared: Bool = false) {
            self.id = id; self.x = x; self.y = y; self.level = level
            self.name = name; self.amount = amount
            self.defeated = defeated; self.weakened = weakened
            self.kind = kind; self.holdingName = holdingName
            self.role = role; self.respawnAt = respawnAt
            self.generation = generation
            self.campaignCleared = campaignCleared
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            x = try c.decode(Int.self, forKey: .x)
            y = try c.decode(Int.self, forKey: .y)
            level = try c.decode(Int.self, forKey: .level)
            name = try c.decode(String.self, forKey: .name)
            amount = try c.decode(Int.self, forKey: .amount)
            defeated = try c.decode(Bool.self, forKey: .defeated)
            weakened = try c.decode(Bool.self, forKey: .weakened)
            // Legacy relief packs (pre-slice-4, no kind key) are
            // the only weakened nodes ever written — campaign
            // dens are never weakened — so weakened identifies
            // them and they stay out of the Frostfront gate (r6).
            // r7: also repair saves the earlier decoder already
            // rewrote with explicit kind=campaign + weakened.
            let decodedKind = try c.decodeIfPresent(FrontierEncounters.Kind.self, forKey: .kind)
            kind = (weakened && (decodedKind == nil || decodedKind == .campaign))
                ? .relief : (decodedKind ?? .campaign)
            holdingName = try c.decodeIfPresent(String.self, forKey: .holdingName)
            role = try c.decodeIfPresent(String.self, forKey: .role)
            respawnAt = try c.decodeIfPresent(Date.self, forKey: .respawnAt)
            generation = try c.decodeIfPresent(Int.self, forKey: .generation) ?? 1
            // A pre-slice-4 defeated campaign den was a permanent
            // clear; keep it counted after migration.
            campaignCleared = try c.decodeIfPresent(Bool.self, forKey: .campaignCleared)
                ?? (kind == .campaign && defeated)
        }
    }
    struct MarchRec: Codable, Identifiable {
        var id: String
        var troops: [String: Int]
        var tier: Int
        var nodeId: String
        var departsAt: Date
        var arrivesAt: Date
        var returning: Bool
        var returnsAt: Date?
        // Old saves credited survivors immediately and have no pending return.
        // New saves keep survivors here until the return reaches the city.
        var pendingReturn: [String: Int]? = nil
        // Retention Package A (MATCH 2): commanders leading this march.
        var primaryCommanderId: String? = nil
        var secondaryCommanderId: String? = nil
    }
    struct QuestRec: Codable, Identifiable {
        var id: String
        var progress: Int
        var claimed: Bool
    }

    struct State: Codable {
        var resources: [String: ResourceState]
        var buildings: [BuildingRec]
        var buildQueues: [QueueRec]
        var trainQueues: [QueueRec]
        var researchQueue: QueueRec?
        var troops: [String: [String: Int]]
        var research: [String]
        var commanders: [Commander]
        var pity: Int
        var inventory: [String: Int]
        var nodes: [NodeRec]
        var marches: [MarchRec]
        var reports: [BattleReport]
        var quests: [QuestRec]
        var questDay: String
        var welcomeClaimed: [Int]
        var welcomeStart: Date
        var lossesByLevel: [String: Int]
        var reliefOfferedFor: [String]
        var lastSeenAt: Date
        var onboardingStep: Int
        var onboardingDone: Bool
        var cityName: String
        // Retention Package A (MATCH 4): Action Points for wilds fights.
        // Defaulted so saves from before Package A still decode.
        var actionPoints: Int = ActionPoints.cap
        var apUpdatedAt: Date = Date()
        // Retention Package A (MATCH 2): default march commanders.
        var marchPrimaryId: String? = nil
        var marchSecondaryId: String? = nil
        // Landscape foundation (JOB ZERO): daily login streak for the city
        // side panel. Defaulted so saves from before this still decode.
        var streakDays: Int = 0
        var lastLoginDay: String? = nil
        // Kingdom slice 2: capped offline bank. Defaulted so saves
        // from before the bank still decode (migration guard: an
        // old save's lastSeenAt just starts its first bank window;
        // nothing already credited is taken back).
        var bankedResources: [String: Double] = [:]
        var bankReceipt: OfflineBank.Receipt? = nil
        // Kingdom slice 5: earned banner cosmetics. Unlocks are
        // permanent once earned; equippedBanner is the banner id
        // flying on the walls (nil = plain walls). Earned only —
        // no purchase path writes these.
        var unlockedBanners: [String] = []
        var equippedBanner: String? = nil

        enum CodingKeys: String, CodingKey {
            case resources, buildings, buildQueues, trainQueues, researchQueue, troops, research, commanders, pity, inventory, nodes, marches, reports, quests, questDay, welcomeClaimed, welcomeStart, lossesByLevel, reliefOfferedFor, lastSeenAt, onboardingStep, onboardingDone, cityName, actionPoints, apUpdatedAt, marchPrimaryId, marchSecondaryId, streakDays, lastLoginDay, bankedResources, bankReceipt, unlockedBanners, equippedBanner
        }

        init(resources: [String: ResourceState],
                     buildings: [BuildingRec],
                     buildQueues: [QueueRec],
                     trainQueues: [QueueRec],
                     researchQueue: QueueRec?,
                     troops: [String: [String: Int]],
                     research: [String],
                     commanders: [Commander],
                     pity: Int,
                     inventory: [String: Int],
                     nodes: [NodeRec],
                     marches: [MarchRec],
                     reports: [BattleReport],
                     quests: [QuestRec],
                     questDay: String,
                     welcomeClaimed: [Int],
                     welcomeStart: Date,
                     lossesByLevel: [String: Int],
                     reliefOfferedFor: [String],
                     lastSeenAt: Date,
                     onboardingStep: Int,
                     onboardingDone: Bool,
                     cityName: String,
                     actionPoints: Int = ActionPoints.cap,
                     apUpdatedAt: Date = Date(),
                     marchPrimaryId: String? = nil,
                     marchSecondaryId: String? = nil,
                     streakDays: Int = 0,
                     lastLoginDay: String? = nil,
                     bankedResources: [String: Double] = [:],
                     bankReceipt: OfflineBank.Receipt? = nil,
                     unlockedBanners: [String] = [],
                     equippedBanner: String? = nil) {
            self.resources = resources
            self.buildings = buildings
            self.buildQueues = buildQueues
            self.trainQueues = trainQueues
            self.researchQueue = researchQueue
            self.troops = troops
            self.research = research
            self.commanders = commanders
            self.pity = pity
            self.inventory = inventory
            self.nodes = nodes
            self.marches = marches
            self.reports = reports
            self.quests = quests
            self.questDay = questDay
            self.welcomeClaimed = welcomeClaimed
            self.welcomeStart = welcomeStart
            self.lossesByLevel = lossesByLevel
            self.reliefOfferedFor = reliefOfferedFor
            self.lastSeenAt = lastSeenAt
            self.onboardingStep = onboardingStep
            self.onboardingDone = onboardingDone
            self.cityName = cityName
            self.actionPoints = actionPoints
            self.apUpdatedAt = apUpdatedAt
            self.marchPrimaryId = marchPrimaryId
            self.marchSecondaryId = marchSecondaryId
            self.streakDays = streakDays
            self.lastLoginDay = lastLoginDay
            self.bankedResources = bankedResources
            self.bankReceipt = bankReceipt
            self.unlockedBanners = unlockedBanners
            self.equippedBanner = equippedBanner
        }

        /// Migration decode: synthesized Codable throws on
        /// missing keys despite property defaults, so every
        /// post-v1 field decodes via decodeIfPresent.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        resources = try c.decode([String: LocalSim.ResourceState].self, forKey: .resources)
        buildings = try c.decode([LocalSim.BuildingRec].self, forKey: .buildings)
        buildQueues = try c.decode([LocalSim.QueueRec].self, forKey: .buildQueues)
        trainQueues = try c.decode([LocalSim.QueueRec].self, forKey: .trainQueues)
        researchQueue = try c.decodeIfPresent(LocalSim.QueueRec.self, forKey: .researchQueue)
        troops = try c.decode([String: [String: Int]].self, forKey: .troops)
        research = try c.decode([String].self, forKey: .research)
        commanders = try c.decode([Commander].self, forKey: .commanders)
        pity = try c.decode(Int.self, forKey: .pity)
        inventory = try c.decode([String: Int].self, forKey: .inventory)
        nodes = try c.decode([LocalSim.NodeRec].self, forKey: .nodes)
        marches = try c.decode([LocalSim.MarchRec].self, forKey: .marches)
        reports = try c.decode([BattleReport].self, forKey: .reports)
        quests = try c.decode([LocalSim.QuestRec].self, forKey: .quests)
        questDay = try c.decode(String.self, forKey: .questDay)
        welcomeClaimed = try c.decode([Int].self, forKey: .welcomeClaimed)
        welcomeStart = try c.decode(Date.self, forKey: .welcomeStart)
        lossesByLevel = try c.decode([String: Int].self, forKey: .lossesByLevel)
        reliefOfferedFor = try c.decode([String].self, forKey: .reliefOfferedFor)
        lastSeenAt = try c.decode(Date.self, forKey: .lastSeenAt)
        onboardingStep = try c.decode(Int.self, forKey: .onboardingStep)
        onboardingDone = try c.decode(Bool.self, forKey: .onboardingDone)
        cityName = try c.decode(String.self, forKey: .cityName)
        actionPoints = try c.decodeIfPresent(Int.self, forKey: .actionPoints) ?? ActionPoints.cap
        apUpdatedAt = try c.decodeIfPresent(Date.self, forKey: .apUpdatedAt) ?? Date()
        marchPrimaryId = try c.decodeIfPresent(String.self, forKey: .marchPrimaryId)
        marchSecondaryId = try c.decodeIfPresent(String.self, forKey: .marchSecondaryId)
        streakDays = try c.decodeIfPresent(Int.self, forKey: .streakDays) ?? 0
        lastLoginDay = try c.decodeIfPresent(String.self, forKey: .lastLoginDay)
        bankedResources = try c.decodeIfPresent([String: Double].self, forKey: .bankedResources) ?? [:]
        bankReceipt = try c.decodeIfPresent(OfflineBank.Receipt.self, forKey: .bankReceipt)
        unlockedBanners = try c.decodeIfPresent([String].self, forKey: .unlockedBanners) ?? []
        equippedBanner = try c.decodeIfPresent(String.self, forKey: .equippedBanner)
    }
    }

    let config = GameConfig.bundled()
    private(set) var state: State
    private let saveURL: URL
    private var timer: Timer?
    private let clock: () -> Date
    private(set) var startupGains: [(ResourceKind, Double)] = []
    /// Welcome-back receipt from the launch catch-up, if the
    /// absence cleared the bank threshold (kingdom slice 2).
    private(set) var startupReceipt: OfflineBank.Receipt?
    /// While set, production accruing inside this window banks
    /// (capped) instead of crediting storage directly. Transient:
    /// only during a launch/resume catch-up tick.
    private var bankWindow: (start: Date, end: Date)?
    private var awayCompletedLabels: [String] = []
    /// True only during a launch/resume catch-up tick: completions
    /// and march resolutions landing then are away work and belong
    /// on the receipt — including short (<5 min) absences, which
    /// previously swallowed them with neither FX nor receipt (r4 D3).
    private var inCatchUp = false
    private(set) var persistenceError: String?
    /// Kingdom slice 1: queue completions, for in-world FX. Transient
    /// (never persisted): a completion that landed while away is
    /// covered by the away sheet, not replayed as fireworks.
    struct CompletionEvent: Identifiable, Equatable {
        let id: String
        let kind: String        // build | train | research
        let label: String
        let buildingId: String? // build target; train/research anchor by kind
        let at: Date
    }
    private(set) var completions: [CompletionEvent] = []
    /// Foreground boundary (r3 blocker): a queue ending at/after
    /// this completed LIVE (FX). Advanced on every resume AFTER
    /// catch-up, so background→foreground completions are away
    /// work (receipt), never replayed fireworks. Process launch
    /// alone is not presence.
    private var liveSince: Date
    /// Completion event identities already recorded — catch-up is
    /// idempotent even if a tick replays a queue.
    private var recordedCompletionIds: Set<String> = []
    private var canSave = true
    var onTick: (() -> Void)?
    private var tickSuspended = false
    /// Online mode pauses the 1Hz sim entirely (r5 N7): no
    /// offline queues draining, no full-state JSON write every
    /// second under server state. lastSeenAt stays where offline
    /// play left it, so returning offline receipts the gap.
    private(set) var timerPaused = false
    func pauseTimer() { timerPaused = true }
    func resumeTimer() { timerPaused = false }

    static let wildsSize = 24
    static let cityTile = (x: 12, y: 12)

    // MARK: - Lifecycle

    init(saveURL overrideURL: URL? = nil, startTimer: Bool = true,
         clock: @escaping () -> Date = Date.init) {
        self.clock = clock
        self.liveSince = clock()
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        saveURL = overrideURL ?? dir.appendingPathComponent("emberfall_local.json")
        if FileManager.default.fileExists(atPath: saveURL.path) {
            do {
                let data = try Data(contentsOf: saveURL)
                state = try EmberJSON.decoder.decode(State.self, from: data)
            } catch {
                state = LocalSim.freshState(now: clock())
                canSave = false
                persistenceError = "Your saved realm could not be loaded. The original save is preserved; this temporary realm will not overwrite it."
            }
        } else {
            state = LocalSim.freshState(now: clock())
        }
        // Kingdom slice 4 migration: existing saves gain any
        // missing frontier holdings by stable id, exactly once.
        // Runs before the catch-up tick so a respawn that came
        // due while away resolves in the same pass.
        ensureFrontierHoldings()
        let before = state.resources.mapValues(\.amount)
        // Bring existing storage up to the new progression floor without
        // discarding balances or changing their last accrual timestamp.
        for building in state.buildings {
            if let kind = BuildingKey(rawValue: building.type)?.resource {
                let cap = Double(config.production.baseCap + config.production.capPerLevel * building.level)
                if let old = state.resources[kind.rawValue]?.cap {
                    state.resources[kind.rawValue]?.cap = max(old, cap)
                }
            }
        }
        // Kingdom slice 2: a real absence banks production up to
        // the cap; jobs/marches still resolve on real elapsed time
        // inside tick(). Fresh/corrupt saves have lastSeenAt == now
        // (or canSave false), so no window opens for them.
        let awaySeconds = clock().timeIntervalSince(state.lastSeenAt)
        let previousLabels = state.bankReceipt?.completedLabels ?? []
        if canSave, awaySeconds >= OfflineBank.thresholdSeconds {
            bankWindow = (start: state.lastSeenAt,
                          end: state.lastSeenAt.addingTimeInterval(OfflineBank.capSeconds))
        }
        awayCompletedLabels = []
        inCatchUp = true
        tick() // catch up on everything that finished while away
        inCatchUp = false
        bankWindow = nil
        // Cold start matches warm resume (r5): finished work in
        // a ≤60s absence still earns its receipt.
        if canSave, awaySeconds > 60 || !awayCompletedLabels.isEmpty,
           let receipt = makeAwayReceipt(awaySeconds: awaySeconds,
                                         previousLabels: previousLabels) {
            state.bankReceipt = receipt
            startupReceipt = receipt
            save()
        }
        // Old versions persisted completed research without applying its rate.
        // Recalculate after catch-up, preserving the already-earned balance.
        if !state.research.isEmpty { applyProduction(preserveExistingCaps: true); save() }
        startupGains = ResourceKind.allCases.compactMap { kind in
            let gained = (state.resources[kind.rawValue]?.amount ?? 0) - (before[kind.rawValue] ?? 0)
            return gained > 1 ? (kind, gained) : nil
        }
        if startTimer {
            timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, !self.tickSuspended, !self.timerPaused else { return }
                    self.tick()
                }
            }
        }
    }

    static func freshState(now: Date = Date()) -> State {
        let cfg = GameConfig.bundled()
        guard let starter = cfg.starter else {
            fatalError("Bundled offline configuration requires starter resources")
        }
        var resources: [String: ResourceState] = [:]
        for kind in ResourceKind.allCases {
            let rate = cfg.production.baseRatePerSec[kind.rawValue] ?? 0.2
            let cap = Double(cfg.production.baseCap)
            let amt: Double
            switch kind {
            case .wood: amt = Double(starter.wood)
            case .stone: amt = Double(starter.stone)
            case .food: amt = Double(starter.food)
            case .gold: amt = Double(starter.gold)
            }
            resources[kind.rawValue] = ResourceState(amount: amt, ratePerSec: rate, cap: cap, updatedAt: now)
        }
        var troops: [String: [String: Int]] = ["1": [:], "2": [:], "3": [:]]
        for (t, n) in starter.troops { troops["1"]?[t] = n }
        var nodes: [NodeRec] = []
        let theme = ThemePack.active
        var rng = SeededRNG(seed: 12345)
        for i in 0..<14 {
            let level = 1 + (i / 4)
            let x = 2 + rng.next(upper: wildsSize - 4)
            let y = 2 + rng.next(upper: wildsSize - 4)
            if abs(x - cityTile.x) + abs(y - cityTile.y) < 4 { continue }
            nodes.append(NodeRec(
                id: "node-\(i)", x: x, y: y, level: level,
                name: theme.enemy.nodeNames[i % theme.enemy.nodeNames.count],
                amount: 60 * level, defeated: false, weakened: false))
        }
        // Kingdom slice 4: named frontier holdings alongside the
        // campaign dens — landmark top-right, renewable contracts
        // spread through the dens region.
        nodes.append(contentsOf: LocalSim.holdingNodes())
        return State(
            resources: resources,
            buildings: [BuildingRec(id: "citadel-0", type: "citadel", level: 1, cell: CGPoint(x: 62, y: 62), state: "active")],
            buildQueues: [], trainQueues: [], researchQueue: nil,
            troops: troops, research: [],
            commanders: [], pity: cfg.summon.pityEpic,
            inventory: ["speedup_15m": 2],
            nodes: nodes, marches: [], reports: [],
            quests: LocalSim.dailyQuests().map { QuestRec(id: $0, progress: 0, claimed: false) },
            questDay: LocalSim.dayString(now),
            welcomeClaimed: [], welcomeStart: now,
            lossesByLevel: [:], reliefOfferedFor: [],
            lastSeenAt: now, onboardingStep: 0, onboardingDone: false,
            cityName: ThemePack.active.cityName,
            actionPoints: ActionPoints.cap, apUpdatedAt: now,
            marchPrimaryId: nil, marchSecondaryId: nil)
    }

    /// Frontier holding nodes from the catalog (slice 4).
    static func holdingNodes() -> [NodeRec] {
        FrontierEncounters.holdings.map { h in
            NodeRec(id: h.id, x: h.x, y: h.y, level: h.level,
                    name: h.name, amount: h.amount,
                    defeated: false, weakened: false,
                    kind: h.kind, holdingName: h.name, role: h.role)
        }
    }

    /// Migration: add any catalog holding the save doesn't have
    /// yet (by stable id). Idempotent — a second load adds none.
    func ensureFrontierHoldings() {
        let have = Set(state.nodes.map(\.id))
        for node in LocalSim.holdingNodes() where !have.contains(node.id) {
            state.nodes.append(node)
        }
    }

    /// Campaign-den counts for the Frostfront gate: campaign
    /// kind only. Renewable holdings and relief packs are never
    /// in either number, so a respawn cannot relock the region.
    func campaignCounts() -> (cleared: Int, total: Int) {
        let campaign = state.nodes.filter { $0.kind == .campaign }
        return (campaign.filter { $0.campaignCleared || $0.defeated }.count,
                campaign.count)
    }

    /// Renew defeated holdings whose respawn time has come.
    /// Deterministic from the persisted respawnAt, so relaunch
    /// and live tick agree; generation increments each cycle so
    /// successive encounters are distinguishable in reports.
    func processRespawns(now: Date) {
        for i in state.nodes.indices {
            let n = state.nodes[i]
            guard n.defeated, let at = n.respawnAt, at <= now else { continue }
            state.nodes[i].defeated = false
            state.nodes[i].weakened = false
            state.nodes[i].respawnAt = nil
            state.nodes[i].generation += 1
            if inCatchUp {
                awayCompletedLabels.append("\(n.holdingName ?? n.name) has renewed — a new contract waits")
            }
        }
    }

    func save() {
        guard canSave else { return }
        state.lastSeenAt = clock()
        do {
            let data = try EmberJSON.encoder.encode(state)
            try data.write(to: saveURL, options: .atomic)
            persistenceError = nil
        } catch {
            persistenceError = "Your realm could not be saved. Keep the app open and check available storage."
        }
    }

    // MARK: - Idle progress ("While you were away…")

    /// Gains accrued since `since`, per resource. Used for the away sheet.
    func awayGains() -> [(ResourceKind, Double)] {
        var before: [ResourceKind: Double] = [:]
        for kind in ResourceKind.allCases {
            before[kind] = state.resources[kind.rawValue]?.amount ?? 0
        }
        tick()
        var out: [(ResourceKind, Double)] = []
        for kind in ResourceKind.allCases {
            let gained = (state.resources[kind.rawValue]?.amount ?? 0) - (before[kind] ?? 0)
            if gained > 1 { out.append((kind, gained)) }
        }
        return out
    }

    // MARK: - Tick (1s): accrue, complete queues, move marches

    func tick() {
        let now = clock()
        regenerateAP(now: now)
        // Reset before awarding completions so today's completed work counts.
        // Monotonic: only a strictly later day re-rolls dailies.
        // Rolling the clock forward then back cannot re-farm them.
        if LocalSim.dayString(now) > state.questDay {
            state.questDay = LocalSim.dayString(now)
            state.quests = LocalSim.dailyQuests().map { QuestRec(id: $0, progress: 0, claimed: false) }
        }
        // Replay completions in time order so a farm/research completed while
        // away contributes its increased production for the remaining interval.
        let due = (state.buildQueues + state.trainQueues + [state.researchQueue].compactMap { $0 })
            .filter { $0.endsAt <= now }.sorted { $0.endsAt < $1.endsAt }
        for q in due {
            if inCatchUp { awayCompletedLabels.append(q.label) }
            accrueResources(until: q.endsAt)
            switch q.kind {
            case "build": completeBuild(q)
            case "train": completeTrain(q)
            case "research":
                state.research.append(q.refId)
                state.researchQueue = nil
                applyProduction()
                bumpQuest("research")
                recordCompletion(kind: "research", label: q.label, buildingId: nil, at: q.endsAt, eventId: "queue-\(q.id)")
            default: break
            }
        }
        state.buildQueues.removeAll { $0.endsAt <= now }
        state.trainQueues.removeAll { $0.endsAt <= now }
        accrueResources(until: now)
        // Marches
        for m in state.marches {
            if !m.returning, m.arrivesAt <= now {
                resolveMarch(m)
            }
        }
        for m in state.marches where m.returning && (m.returnsAt ?? .distantFuture) <= now {
            if inCatchUp { awayCompletedLabels.append("March returned home") }
            if let pending = m.pendingReturn {
                var dict = state.troops[String(m.tier)] ?? [:]
                for (t, n) in pending { dict[t, default: 0] += n }
                state.troops[String(m.tier)] = dict
            }
        }
        state.marches.removeAll { $0.returning && ($0.returnsAt ?? .distantFuture) <= now }
        // Kingdom slice 4: renewable encounters come back.
        processRespawns(now: now)
        save()
        objectWillChange.send()
        onTick?()
    }

    private func accrueResources(until now: Date) {
        for kind in ResourceKind.allCases {
            guard var r = state.resources[kind.rawValue] else { continue }
            bankKind = kind.rawValue
            accrue(&r, until: now)
            bankKind = nil
            state.resources[kind.rawValue] = r
        }
    }

    private func accrue(_ r: inout ResourceState, until now: Date) {
        // Kingdom slice 2: during a catch-up tick, the slice of
        // this interval inside the bank window banks (the window
        // is cap-long, so banked ≤ cap × rate); production past
        // the cap simply doesn't accrue — nothing already owned
        // decays. Outside the window, storage accrues as before.
        if let window = bankWindow, now > window.start {
            let bankStart = max(r.updatedAt, window.start)
            let bankEnd = min(now, window.end)
            if bankEnd > bankStart {
                if let kind = bankKind {
                    // Stock cap (r4 D1): the bank itself never holds
                    // more than capSeconds of production per kind,
                    // however many uncollected absences stack up.
                    // Grandfathered stock above a fallen rate is
                    // kept, just never grown.
                    let stockCap = OfflineBank.capSeconds * r.ratePerSec
                    let current = state.bankedResources[kind, default: 0]
                    let room = max(0, stockCap - current)
                    state.bankedResources[kind] = current + min(
                        room, r.ratePerSec * bankEnd.timeIntervalSince(bankStart))
                }
            }
            // No direct credit during catch-up at all: a segment
            // starting after the cap (e.g. after a queue that
            // completed past the cap) is still away time. Direct
            // accrual resumes on the first tick after resume,
            // from the updatedAt stamped here.
            r.updatedAt = max(r.updatedAt, now)
            return
        }
        let dt = max(0, now.timeIntervalSince(r.updatedAt))
        r.amount = min(r.cap, r.amount + r.ratePerSec * dt)
        r.updatedAt = max(r.updatedAt, now)
    }
    private var bankKind: String?

    // MARK: - Build

    func buildCost(type: BuildingKey, level: Int) -> LevelCost? {
        var cost = config.cost(building: type, level: level)
        if state.research.contains("masonry"), var c = cost {
            c = LevelCost(wood: Int(Double(c.wood) * 0.9), stone: Int(Double(c.stone) * 0.9),
                          food: Int(Double(c.food) * 0.9), gold: Int(Double(c.gold) * 0.9), seconds: c.seconds)
            cost = c
        }
        return cost
    }

    func canAfford(_ cost: LevelCost) -> Bool {
        (state.resources["wood"]?.amount ?? 0) >= Double(cost.wood)
            && (state.resources["stone"]?.amount ?? 0) >= Double(cost.stone)
            && (state.resources["food"]?.amount ?? 0) >= Double(cost.food)
            && (state.resources["gold"]?.amount ?? 0) >= Double(cost.gold)
    }

    private func spend(_ cost: LevelCost) {
        let now = clock()
        for (k, v) in [("wood", cost.wood), ("stone", cost.stone), ("food", cost.food), ("gold", cost.gold)] {
            if var r = state.resources[k] { r.amount = max(0, r.amount - Double(v)); r.updatedAt = max(r.updatedAt, now); state.resources[k] = r }
        }
    }

    /// First building ever is instant (onboarding generosity); citadel speeds all builds.
    private func buildSeconds(base: Int) -> Int {
        let citadel = state.buildings.first { $0.type == "citadel" }?.level ?? 1
        return max(5, Int(Double(base) * (1.0 - 0.05 * Double(citadel - 1))))
    }

    /// Build or upgrade at a CELL (Claude A2.7): the footprint is
    /// placed by its top-left cell, not by a slot in the old 8x8
    /// lattice. An upgrade targets the building whose footprint
    /// contains the cell; a new building needs a free footprint
    /// (DistrictGrid.canPlace) inside the district.
    @discardableResult
    func build(type: BuildingKey, cell: CGPoint) -> Bool {
        let theme = ThemePack.active
        let fp = theme.footprint(type)
        let footprint = (w: Double(fp.w), h: Double(fp.h))
        let cellD = (x: Double(cell.x), y: Double(cell.y))
        // MATCH 1: exactly ONE building queue. A second build waits.
        guard state.buildQueues.count < 1 else { return false }
        let existing = state.buildings.first { b in
            let bf = theme.footprint(BuildingKey(rawValue: b.type) ?? .citadel)
            return DistrictGrid.footprintContains(cell: cellD,
                                                  origin: (Double(b.cell.x), Double(b.cell.y)),
                                                  footprint: (Double(bf.w), Double(bf.h)))
        }
        if let existing {
            guard existing.type == type.rawValue,
                  !state.buildQueues.contains(where: { $0.refId == existing.id }) else { return false }
        } else {
            // MAP-SPEC §2: producers are duplicable — a second farm on
            // a free footprint is a new building, not an error. Unique
            // structures stay one-off.
            guard type.isDuplicable
                || !state.buildings.contains(where: { $0.type == type.rawValue }) else { return false }
            let placed = state.buildings.map { b -> (x: Double, y: Double, w: Double, h: Double) in
                let bf = theme.footprint(BuildingKey(rawValue: b.type) ?? .citadel)
                return (Double(b.cell.x), Double(b.cell.y), Double(bf.w), Double(bf.h))
            }
            guard DistrictGrid.canPlace(cell: cellD, footprint: footprint, existing: placed) else { return false }
        }
        let targetLevel = (existing?.level ?? 0) + 1
        guard let cost = buildCost(type: type, level: targetLevel), canAfford(cost) else { return false }
        spend(cost)
        let now = clock()
        let instant = existing == nil && state.buildings.count <= 1 && state.buildQueues.isEmpty
        let seconds = instant ? 0 : buildSeconds(base: cost.seconds)
        let rec: BuildingRec
        if let e = existing {
            rec = e
        } else {
            rec = BuildingRec(id: UUID().uuidString, type: type.rawValue, level: 0, cell: cell, state: "building")
            state.buildings.append(rec)
        }
        if seconds == 0 {
            if let i = state.buildings.firstIndex(where: { $0.id == rec.id }) {
                state.buildings[i].level = targetLevel
                state.buildings[i].state = "active"
            }
            applyProduction()
            bumpQuest("build")
            recordCompletion(kind: "build",
                             label: "\(theme.building(type).name) → Lv \(targetLevel)",
                             buildingId: rec.id, at: now)
        } else {
            let q = QueueRec(id: UUID().uuidString, kind: "build", refId: rec.id,
                             label: "\(theme.building(type).name) → Lv \(targetLevel)",
                             extra: "\(type.rawValue):\(targetLevel)",
                             startsAt: now, endsAt: now.addingTimeInterval(Double(seconds)), paidCost: cost)
            state.buildQueues.append(q)
            if let i = state.buildings.firstIndex(where: { $0.id == rec.id }) {
                state.buildings[i].state = "building"
            }
        }
        save(); objectWillChange.send()
        return true
    }

    /// Record a queue completion for in-world FX (kingdom slice 1).
    /// Only live completions count: a queue that ended before the
    /// current foreground stretch completed while away (away sheet covers it,
    /// no replayed fireworks). Session-based, not tick-delay-based:
    /// a slow first tick after launch must not swallow a completion
    /// the player was present for (CI 48775868678 completion lab).
    /// Event time is recording time so the toast ages from when it
    /// is shown, not from endsAt.
    private func recordCompletion(kind: String, label: String, buildingId: String?, at: Date,
                                  eventId: String? = nil) {
        guard at >= liveSince else { return }
        let id = eventId ?? "\(kind)-\(buildingId ?? label)-\(at.timeIntervalSince1970)"
        guard recordedCompletionIds.insert(id).inserted else { return }
        completions.append(CompletionEvent(id: id, kind: kind,
                                           label: label, buildingId: buildingId, at: clock()))
        completions = Array(completions.suffix(6))
    }

    private func completeBuild(_ q: QueueRec) {
        let parts = q.extra.split(separator: ":")
        guard parts.count == 2, let level = Int(parts[1]) else { return }
        if let i = state.buildings.firstIndex(where: { $0.id == q.refId }) {
            state.buildings[i].level = level
            state.buildings[i].state = "active"
        }
        applyProduction()
        bumpQuest("build")
        recordCompletion(kind: "build", label: q.label, buildingId: q.refId, at: q.endsAt, eventId: "queue-\(q.id)")
    }

    func cancelBuild(queueId: String) {
        guard let q = state.buildQueues.first(where: { $0.id == queueId }) else { return }
        // Generous: full refund.
        let parts = q.extra.split(separator: ":")
        if parts.count == 2, let level = Int(parts[1]),
           let type = BuildingKey(rawValue: String(parts[0])),
           let cost = q.paidCost ?? buildCost(type: type, level: level) {
            refund(cost)
        }
        state.buildQueues.removeAll { $0.id == queueId }
        if let i = state.buildings.firstIndex(where: { $0.id == q.refId && $0.level == 0 }) {
            state.buildings.remove(at: i)
        } else if let i = state.buildings.firstIndex(where: { $0.id == q.refId }) {
            state.buildings[i].state = "active"
        }
        save(); objectWillChange.send()
    }

    private func refund(_ cost: LevelCost) {
        let now = clock()
        for (k, v) in [("wood", cost.wood), ("stone", cost.stone), ("food", cost.food), ("gold", cost.gold)] {
            if var r = state.resources[k] { r.amount = min(r.cap, r.amount + Double(v)); r.updatedAt = max(r.updatedAt, now); state.resources[k] = r }
        }
    }

    /// Subtracts the requested duration from an active queue, including research.
    @discardableResult
    func speedup(queueId: String, minutes: Int = 15) -> Bool {
        let queues = state.buildQueues + state.trainQueues + [state.researchQueue].compactMap { $0 }
        let now = clock()
        guard minutes > 0, var q = queues.first(where: { $0.id == queueId }),
              q.endsAt > now else { return false }
        q.endsAt = max(now, q.endsAt.addingTimeInterval(-Double(minutes) * 60))
        if let i = state.buildQueues.firstIndex(where: { $0.id == queueId }) { state.buildQueues[i] = q }
        if let i = state.trainQueues.firstIndex(where: { $0.id == queueId }) { state.trainQueues[i] = q }
        if let rq = state.researchQueue, rq.id == queueId { state.researchQueue = q }
        bumpQuest("speedup")
        tick(); save(); objectWillChange.send()
        return true
    }

    func useSpeedupItem(queueId: String) -> Bool {
        let queues = state.buildQueues + state.trainQueues + [state.researchQueue].compactMap { $0 }
        guard (state.inventory["speedup_15m"] ?? 0) > 0,
              queues.contains(where: { $0.id == queueId && $0.endsAt > clock() }) else { return false }
        state.inventory["speedup_15m"]! -= 1
        return speedup(queueId: queueId, minutes: 15)
    }

    private func applyProduction(preserveExistingCaps: Bool = false) {
        for kind in ResourceKind.allCases {
            guard var r = state.resources[kind.rawValue] else { continue }
            let producer: BuildingKey? = {
                switch kind { case .wood: return .lumber; case .stone: return .quarry; case .food: return .farm; case .gold: return .goldmint }
            }()
            // Duplicates add up: every producer of this kind contributes
            // its level, so a second farm raises the rate (MAP-SPEC §2).
            let level = state.buildings
                .filter { $0.type == producer?.rawValue }
                .map(\.level).reduce(0, +)
            var rate = (config.production.baseRatePerSec[kind.rawValue] ?? 0.2)
                * (1.0 + config.production.ratePerLevel * Double(level))
            let cap = Double(config.production.baseCap + config.production.capPerLevel * level)
            if kind == .food, state.research.contains("harvest") { rate *= 1.15 }
            if kind != .food, state.research.contains("iron_tools") { rate *= 1.10 }
            r.ratePerSec = rate; r.cap = preserveExistingCaps ? max(r.cap, cap) : cap
            state.resources[kind.rawValue] = r
        }
    }

    // MARK: - Train

    func maxTier() -> Int {
        // MATCH 3: tiers are gated by Academy level AND the matching research.
        let academy = state.buildings.first { $0.type == "academy" }?.level ?? 0
        if academy >= 5, state.research.contains("inferno_arms") { return 3 }
        if academy >= 3, state.research.contains("tier2_arms") { return 2 }
        return 1
    }

    /// Human-readable reason a tier is locked, for the Train sheet.
    func tierLockReason(tier: Int) -> String? {
        guard tier > maxTier() else { return nil }
        let academy = state.buildings.first { $0.type == "academy" }?.level ?? 0
        let needLevel = tier == 2 ? 3 : 5
        let researchKey = tier == 2 ? "tier2_arms" : "inferno_arms"
        let researchName = ThemePack.active.research(researchKey)?.name ?? researchKey
        if academy < needLevel {
            return "Needs Academy Lv \(needLevel) (now Lv \(academy))"
        }
        return "Needs research: \(researchName)"
    }

    /// The next thing to unlock, for the city side panel: the nearest troop
    /// tier gate first, then the next unresearched technology, then the
    /// next Citadel level. Always derived from real state — never a stub.
    func nextUnlock() -> (title: String, detail: String) {
        let academy = state.buildings.first { $0.type == "academy" }?.level ?? 0
        if maxTier() < 2 {
            return ("Blazing troops", "Academy Lv 3 (now Lv \(academy)) + Tier-2 Arms research")
        }
        if maxTier() < 3 {
            return ("Inferno troops", "Academy Lv 5 (now Lv \(academy)) + Inferno Arms research")
        }
        for def in ThemePack.active.research where !state.research.contains(def.key) {
            return ("Research: \(def.name)", def.description)
        }
        let citadel = state.buildings.first { $0.type == "citadel" }?.level ?? 0
        if citadel > 0 {
            return ("Citadel Lv \(citadel + 1)", "Raise the Citadel to unlock more")
        }
        return ("All unlocks earned", "Your kingdom is fully unlocked — for now.")
    }

    /// Record today's login for the streak (called once per app launch).
    /// Same day: unchanged. Yesterday: +1. A gap: back to 1.
    func recordLoginDay() {
        let today = LocalSim.dayString(clock())
        // Calendar yesterday, not -86400s: DST days are 23/25 hours,
        // and a fixed offset lands on the wrong day twice a year.
        let yesterdayDate = Calendar(identifier: .gregorian)
            .date(byAdding: .day, value: -1, to: clock()) ?? clock()
        let yesterday = LocalSim.dayString(yesterdayDate)
        state.streakDays = LoginStreak.next(current: state.streakDays,
                                            lastLoginDay: state.lastLoginDay,
                                            today: today, yesterday: yesterday)
        state.lastLoginDay = today
        grantBanners(EarnedCosmetics.earnedByStreak(state.streakDays))
        save(); objectWillChange.send()
    }

    @discardableResult
    func train(troops: [TroopType: Int], tier: Int) -> Bool {
        guard (1...maxTier()).contains(tier),
              // MATCH 1: one troop queue per Barracks (there is one Barracks).
              state.trainQueues.count < 1,
              troops.values.allSatisfy({ $0 >= 0 && $0 <= 500 }) else { return false }
        let total = troops.values.reduce(0, +)
        guard total > 0, total <= 500 else { return false }
        var cost = LevelCost(wood: 0, stone: 0, food: 0, gold: 0, seconds: 0)
        for (t, n) in troops {
            guard let s = config.troopStats(t) else { return false }
            cost = LevelCost(wood: cost.wood, stone: cost.stone,
                             food: cost.food + (s.cost["food"] ?? 0) * n,
                             gold: cost.gold + (s.cost["gold"] ?? 0) * n,
                             seconds: cost.seconds + s.secondsPerUnit * n)
        }
        var seconds = cost.seconds
        if state.research.contains("medicine") { seconds = Int(Double(seconds) * 0.85) }
        let barracks = state.buildings.first { $0.type == "barracks" }?.level ?? 0
        if barracks > 0 { seconds = Int(Double(seconds) * (1.0 - 0.04 * Double(barracks))) }
        guard canAfford(cost) else { return false }
        spend(cost)
        let now = clock()
        let theme = ThemePack.active
        let desc = troops.map { "\(n2($0.value))× \(theme.troop($0.key).name)" }.joined(separator: ", ")
        let q = QueueRec(id: UUID().uuidString, kind: "train", refId: "",
                         label: "\(desc) (\(theme.tierName(tier)))",
                         extra: "\(tier):" + TroopType.allCases.map { "\($0.rawValue)=\(troops[$0] ?? 0)" }.joined(separator: ","),
                         startsAt: now, endsAt: now.addingTimeInterval(Double(max(5, seconds))))
        state.trainQueues.append(q)
        save(); objectWillChange.send()
        return true
    }

    private func completeTrain(_ q: QueueRec) {
        let parts = q.extra.split(separator: ":", maxSplits: 1)
        guard parts.count == 2, let tier = Int(parts[0]), (1...3).contains(tier) else { return }
        var dict = state.troops[String(tier)] ?? [:]
        var trained = 0
        for pair in parts[1].split(separator: ",") {
            let kv = pair.split(separator: "=")
            if kv.count == 2, TroopType(rawValue: String(kv[0])) != nil,
               let n = Int(kv[1]), (0...500).contains(n) {
                dict[String(kv[0])] = (dict[String(kv[0])] ?? 0) + n
                trained += n
            }
        }
        state.troops[String(tier)] = dict
        bumpQuest("train", by: trained)
        recordCompletion(kind: "train", label: q.label, buildingId: nil, at: q.endsAt, eventId: "queue-\(q.id)")
    }

    // MARK: - Research

    func researchCost(key: String) -> LevelCost? { config.researchCost(key: key) }

    @discardableResult
    func startResearch(key: String) -> Bool {
        guard !state.research.contains(key), state.researchQueue == nil,
              let cost = researchCost(key: key), canAfford(cost) else { return false }
        if key == "tier2_arms" {
            guard (state.buildings.first { $0.type == "academy" }?.level ?? 0) >= 3 else { return false }
        }
        if key == "inferno_arms" {
            guard (state.buildings.first { $0.type == "academy" }?.level ?? 0) >= 5,
                  state.research.contains("tier2_arms") else { return false }
        }
        spend(cost)
        let now = clock()
        let theme = ThemePack.active
        state.researchQueue = QueueRec(id: UUID().uuidString, kind: "research", refId: key,
                                      label: theme.research(key)?.name ?? key,
                                      extra: key, startsAt: now,
                                      endsAt: now.addingTimeInterval(Double(cost.seconds)))
        save(); objectWillChange.send()
        return true
    }

    // MARK: - Marches & battles (offline)

    func launchMarch(troops: [TroopType: Int], tier: Int, nodeId: String,
                     primaryCommanderId: String? = nil, secondaryCommanderId: String? = nil) -> Bool {
        // A holding whose renewal came due is marchable even if
        // no tick has run since (clock jump / relaunch edge).
        processRespawns(now: clock())
        guard !troops.isEmpty, (1...maxTier()).contains(tier),
              !state.marches.contains(where: { $0.nodeId == nodeId && !$0.returning }) else { return false }
        guard let node = state.nodes.first(where: { $0.id == nodeId && !$0.defeated }) else { return false }
        // MATCH 4: a wilds march costs Action Points. Never a paywall —
        // the bar refills on its own and the march simply waits if empty.
        guard currentAP() >= ActionPoints.marchCost else { return false }
        let primaryId = primaryCommanderId ?? state.marchPrimaryId
        let secondaryId = secondaryCommanderId ?? state.marchSecondaryId
        // Two different wardens may lead; either slot may be empty — but
        // never the same warden in both slots.
        guard primaryId == nil || secondaryId == nil || primaryId != secondaryId else { return false }
        if let p = primaryId, state.commanders.first(where: { $0.id == p }) == nil { return false }
        if let s = secondaryId, state.commanders.first(where: { $0.id == s }) == nil { return false }
        // Validate the troops BEFORE charging AP (Codex flag, Dec 10:
        // AP was deducted ahead of this guard, so a march rejected
        // for missing troops still cost 10 AP). Counts must be
        // positive — a negative count would have ADDED troops.
        var dict = state.troops[String(tier)] ?? [:]
        for (t, n) in troops {
            guard n > 0, (dict[t.rawValue] ?? 0) >= n else { return false }
        }
        state.actionPoints = currentAP() - ActionPoints.marchCost
        state.apUpdatedAt = clock()
        // Deduct troops from city
        for (t, n) in troops { dict[t.rawValue] = (dict[t.rawValue] ?? 0) - n }
        state.troops[String(tier)] = dict
        let slowest = troops.keys.compactMap { config.troopStats($0)?.speedTilesPerMin }.min() ?? 6
        var speed = slowest
        if state.research.contains("scouting") { speed *= 1.10 }
        let dist = Double(abs(node.x - Self.cityTile.x) + abs(node.y - Self.cityTile.y))
        let minutes = max(0.25, dist / speed)
        let now = clock()
        var strDict: [String: Int] = [:]
        for (t, n) in troops { strDict[t.rawValue] = n }
        state.marches.append(MarchRec(id: UUID().uuidString, troops: strDict, tier: tier, nodeId: nodeId,
                                      departsAt: now, arrivesAt: now.addingTimeInterval(minutes * 60),
                                      returning: false, returnsAt: nil,
                                      primaryCommanderId: primaryId, secondaryCommanderId: secondaryId))
        save(); objectWillChange.send()
        return true
    }

    func recallMarch(id: String) {
        guard let i = state.marches.firstIndex(where: { $0.id == id }), !state.marches[i].returning else { return }
        // Troops turn around: return them immediately (generous offline rule).
        returnTroops(state.marches[i])
        state.marches.remove(at: i)
        save(); objectWillChange.send()
    }

    private func returnTroops(_ m: MarchRec) {
        var dict = state.troops[String(m.tier)] ?? [:]
        for (t, n) in m.troops { dict[t] = (dict[t] ?? 0) + n }
        state.troops[String(m.tier)] = dict
    }

    private func resolveMarch(_ m: MarchRec) {
        guard let node = state.nodes.first(where: { $0.id == m.nodeId }) else { return }
        let theme = ThemePack.active
        let tierMult: [Int: Double] = [1: 1.0, 2: 1.6, 3: 2.5]
        // Attacker power. MATCH 3: each troop type fights at a counter
        // multiplier against the node's dominant garrison type.
        let dominant = TroopCounters.dominantType(nodeLevel: node.level)
        var atk: Double = 0
        var atkCounts: [String: Int] = [:]
        for (t, n) in m.troops {
            guard let type = TroopType(rawValue: t), let s = config.troopStats(type) else { continue }
            let counter = TroopCounters.multiplier(attacker: type, defender: dominant)
            atk += Double(n) * Double(s.basePower) * (tierMult[m.tier] ?? 1.0) * counter
            atkCounts[t] = n
        }
        // MATCH 2: commanders add their level/skill power. Primary-only
        // talents and role bonuses apply on top.
        let primary = m.primaryCommanderId.flatMap { id in state.commanders.first { $0.id == id } }
        let secondary = m.secondaryCommanderId.flatMap { id in state.commanders.first { $0.id == id } }
        if let p = primary {
            var power = CommanderProgression.battlePower(level: p.level, skillLevels: p.skills, primary: true)
            let might = Double(p.talents["might"] ?? 0) * 0.02
            let vigor = Double(p.talents["vigor"] ?? 0) * 0.02
            let cunning = Double(p.talents["cunning"] ?? 0) * 0.03
            power *= 1.0 + might + vigor + cunning
            if p.role == "field" { power *= 1.05 }
            if p.role == "wilds" { power *= 1.10 }
            atk += power
        }
        if let s = secondary {
            atk += CommanderProgression.battlePower(level: s.level, skillLevels: s.skills, primary: false)
        }
        if state.research.contains("war_drills") { atk *= 1.10 }
        // Node power: scripted garrison scaled by level
        let garrison = 8 + 6 * node.level
        let nodeBase = 9.0
        var def = Double(garrison) * nodeBase * (1.0 + 0.12 * Double(node.level))
        if node.weakened { def *= 0.7 }
        // Siege bonus vs fortified nodes
        if let siege = atkCounts["siege"], siege > 0 {
            atk += Double(siege) * Double(config.troopStats(.siege)?.basePower ?? 30) * 0.5
        }
        let r = atk / max(1, atk + def)
        // Swift's hashValue is randomized per process; a persisted march must
        // resolve the same way after a relaunch.
        let seed = m.id.utf8.reduce(UInt64(14695981039346656037)) { ($0 ^ UInt64($1)) &* 1099511628211 }
        var rng = SeededRNG(seed: seed)
        let jitter = 0.9 + rng.nextDouble() * 0.2
        let atkLossPct = min(0.95, (0.05 + 0.65 * (1 - r)) * jitter)
        let defLossPct = min(1.0, (0.05 + 0.65 * r) * jitter)
        let victory = r > 0.5

        var atkLosses: [String: Int] = [:]
        var survivors: [String: Int] = [:]
        for (t, n) in m.troops {
            let lost = Int((Double(n) * atkLossPct).rounded())
            atkLosses[t] = lost
            survivors[t] = max(0, n - lost)
        }
        var loot: [String: Int] = [:]
        if victory {
            if let i = state.nodes.firstIndex(where: { $0.id == node.id }) {
                state.nodes[i].defeated = true
                // Kingdom slice 4 lifecycle: campaign dens and the
                // landmark's first clear are permanent; holdings
                // schedule their renewal from the battle time, so
                // a long absence renews them deterministically.
                if node.kind == .campaign || node.kind == .landmark {
                    state.nodes[i].campaignCleared = true
                }
                if let interval = FrontierEncounters.respawnSeconds(kind: node.kind, holdingId: node.id) {
                    state.nodes[i].respawnAt = m.arrivesAt.addingTimeInterval(interval)
                }
            }
            state.lossesByLevel[String(node.level)] = 0
            loot = FrontierEncounters.resourceLoot(kind: node.kind, role: node.role,
                                                   amount: node.amount)
            grant(loot)
            bumpQuest("battle")
            // Kingdom slice 1: tomes drop from den victories — the
            // source that makes skill upgrades reachable in normal
            // play. Slice 4: holdings pay by kind/role and renew,
            // so the source never exhausts. No warden led, no
            // tomes: recruit first, then hunt.
            let tomes = FrontierEncounters.tomeReward(kind: node.kind, role: node.role)
            if let p = primary {
                let key = CommanderProgression.materialKey(for: p.key)
                state.inventory[key, default: 0] += tomes.primary
                loot[key, default: 0] += tomes.primary
            }
            if let s = secondary {
                let key = CommanderProgression.materialKey(for: s.key)
                state.inventory[key, default: 0] += tomes.secondary
                loot[key, default: 0] += tomes.secondary
            }
            // MATCH 2: commanders who led the fight learn from it.
            if let p = primary { grantCommanderXP(id: p.id, amount: CommanderProgression.victoryXP(primary: true)) }
            if let s = secondary { grantCommanderXP(id: s.id, amount: CommanderProgression.victoryXP(primary: false)) }
        } else {
            let key = String(node.level)
            state.lossesByLevel[key] = (state.lossesByLevel[key] ?? 0) + 1
            offerReliefIfNeeded(level: node.level)
        }
        let report = BattleReport(
            id: UUID().uuidString, createdAt: clock(),
            outcome: victory ? "victory" : "defeat",
            title: "\(node.name) — Level \(node.level)",
            summary: victory ? theme.enemy.victoryLine : theme.enemy.defeatLine,
            attackerLosses: atkLosses,
            defenderLosses: ["frost": Int(Double(garrison) * defLossPct)],
            loot: loot.isEmpty ? nil : loot,
            nodeId: node.id, nodeName: node.holdingName ?? node.name,
            generation: node.generation)
        state.reports.insert(report, at: 0)
        state.reports = Array(state.reports.prefix(50))
        if inCatchUp {
            // Away marches belong on the receipt (r4 D10): outcome
            // plus loot, which otherwise lands silently in storage.
            let lootText = loot.isEmpty ? ""
                : " (+" + loot.sorted { $0.key < $1.key }
                    .map { "\($0.value) \($0.key)" }.joined(separator: ", ") + ")"
            awayCompletedLabels.append(
                "March \(victory ? "won" : "lost") at \(node.name) — Level \(node.level)\(lootText)")
        }
        // March returns
        if let i = state.marches.firstIndex(where: { $0.id == m.id }) {
            state.marches[i].returning = true
            state.marches[i].troops = survivors
            state.marches[i].pendingReturn = survivors
            let back = m.arrivesAt.timeIntervalSince(m.departsAt)
            state.marches[i].returnsAt = m.arrivesAt.addingTimeInterval(min(back, 300))
        }
        save(); objectWillChange.send()
    }

    /// Difficulty relief: after 2 consecutive losses at a node level, scouts
    /// find a weakened (easier) pack. Generous, never punishing.
    private func offerReliefIfNeeded(level: Int) {
        let key = String(level)
        guard (state.lossesByLevel[key] ?? 0) >= 2,
              !state.reliefOfferedFor.contains(key), level > 1 else { return }
        state.reliefOfferedFor.append(key)
        let theme = ThemePack.active
        state.nodes.append(NodeRec(
            id: UUID().uuidString,
            x: Self.cityTile.x + 3, y: Self.cityTile.y - 3,
            level: level - 1, name: theme.enemy.nodeNames.randomElement() ?? theme.enemy.fallbackNodeName,
            amount: 40 * (level - 1), defeated: false, weakened: true,
            kind: .relief))
    }

    func addSpeedups(_ n: Int) {
        state.inventory["speedup_15m", default: 0] += n
        save(); objectWillChange.send()
    }

    func grant(_ amounts: [String: Int]) {
        let now = clock()
        for (k, v) in amounts {
            if var r = state.resources[k] { r.amount = min(r.cap, r.amount + Double(v)); r.updatedAt = max(r.updatedAt, now); state.resources[k] = r }
        }
    }

    // MARK: - Retention Package A: Action Points (MATCH 4)

    /// Current AP, including regeneration since the last stored update.
    /// Never sold, never a paywall: the bar refills on its own.
    func currentAP(now: Date? = nil) -> Int {
        let at = now ?? clock()
        return ActionPoints.regenerated(current: state.actionPoints,
                                        elapsed: at.timeIntervalSince(state.apUpdatedAt))
    }

    func secondsUntilAPFull(now: Date? = nil) -> TimeInterval {
        ActionPoints.secondsUntilFull(current: currentAP(now: now))
    }

    private func regenerateAP(now: Date) {
        let elapsed = now.timeIntervalSince(state.apUpdatedAt)
        guard elapsed > 0, state.actionPoints < ActionPoints.cap else { return }
        let gained = Int(elapsed / ActionPoints.regenSecondsPerPoint)
        guard gained > 0 else { return }
        state.actionPoints = min(ActionPoints.cap, state.actionPoints + gained)
        // Keep the fractional remainder so regen timing stays exact.
        state.apUpdatedAt = state.apUpdatedAt.addingTimeInterval(Double(gained) * ActionPoints.regenSecondsPerPoint)
    }

    // MARK: - Retention Package A: queue discipline (MATCH 1)

    /// Slot state per queue kind (kingdom slice 1): busy/total +
    /// soonest completion, for the left-edge slot column.
    func slotStates() -> [QueueSlots.SlotState] {
        [
            QueueSlots.state(kind: .build, busyEndsAt: state.buildQueues.map(\.endsAt)),
            QueueSlots.state(kind: .train, busyEndsAt: state.trainQueues.map(\.endsAt)),
            QueueSlots.state(kind: .research,
                             busyEndsAt: [state.researchQueue].compactMap { $0?.endsAt }),
        ]
    }

    /// Warm "keep every queue busy" nudge: one line per idle queue.
    /// Never a punishment visual — idle time is an invitation, not a failure.
    func idleQueueNudges() -> [String] {
        slotStates().filter { $0.hasIdle }.map { $0.kind.idleNudge }
    }

    // MARK: - Retention Package A: commander depth (MATCH 2)

    func commanderLevelCap(_ commander: Commander) -> Int {
        CommanderProgression.levelCap(stars: commander.stars)
    }

    /// Adds XP, levelling up while the cap allows. Each level gained grants
    /// one talent point. XP past the cap is kept but never levels further.
    @discardableResult
    func grantCommanderXP(id: String, amount: Int) -> Bool {
        guard amount > 0, let i = state.commanders.firstIndex(where: { $0.id == id }) else { return false }
        var c = state.commanders[i]
        c.xp += amount
        let cap = commanderLevelCap(c)
        var gained = 0
        while c.level < cap, c.xp >= CommanderProgression.xpForLevel(c.level) {
            c.xp -= CommanderProgression.xpForLevel(c.level)
            c.level += 1
            gained += 1
        }
        if c.level >= cap {
            // At the cap, bank XP only up to the next level's cost — no
            // silent hoard that would jump several levels after a star-up.
            c.xp = min(c.xp, CommanderProgression.xpForLevel(c.level))
        }
        c.talentPoints += gained * CommanderProgression.talentPointsPerLevel
        state.commanders[i] = c
        save(); objectWillChange.send()
        return true
    }

    /// Repeatable drill: spend food to train a commander (+50 XP). The
    /// level cap still applies, so drilling can never overshoot the stars.
    @discardableResult
    func drillCommander(id: String) -> Bool {
        guard let i = state.commanders.firstIndex(where: { $0.id == id }) else { return false }
        let c = state.commanders[i]
        guard c.level < commanderLevelCap(c) else { return false }
        let cost = LevelCost(wood: 0, stone: 0, food: 100, gold: 0, seconds: 0)
        guard canAfford(cost) else { return false }
        spend(cost)
        _ = grantCommanderXP(id: id, amount: 50)
        return true
    }

    /// Raises one of the commander's four skills with commander-specific
    /// materials (tomes) plus gold. Max Lv 5 per skill.
    @discardableResult
    func upgradeCommanderSkill(id: String, slot: Int) -> Bool {
        guard let i = state.commanders.firstIndex(where: { $0.id == id }),
              (0..<CommanderProgression.skillNames.count).contains(slot) else { return false }
        var c = state.commanders[i]
        guard c.skills.count == CommanderProgression.skillNames.count else { return false }
        let current = c.skills[slot]
        guard current < CommanderProgression.maxSkillLevel else { return false }
        let cost = CommanderProgression.skillUpgradeCost(currentLevel: current)
        let matKey = CommanderProgression.materialKey(for: c.key)
        guard (state.inventory[matKey] ?? 0) >= cost.materials else { return false }
        let goldCost = LevelCost(wood: 0, stone: 0, food: 0, gold: cost.gold, seconds: 0)
        guard canAfford(goldCost) else { return false }
        state.inventory[matKey]! -= cost.materials
        spend(goldCost)
        c.skills[slot] = current + 1
        state.commanders[i] = c
        save(); objectWillChange.send()
        return true
    }

    /// Spends one talent point on a branch. Talents only apply when the
    /// commander marches as primary.
    @discardableResult
    func spendTalentPoint(id: String, branch: String) -> Bool {
        guard let b = CommanderProgression.TalentBranch(rawValue: branch),
              let i = state.commanders.firstIndex(where: { $0.id == id }) else { return false }
        var c = state.commanders[i]
        guard c.talentPoints > 0, (c.talents[branch] ?? 0) < b.maxPoints else { return false }
        c.talentPoints -= 1
        c.talents[branch] = (c.talents[branch] ?? 0) + 1
        state.commanders[i] = c
        save(); objectWillChange.send()
        return true
    }

    @discardableResult
    func setCommanderRole(id: String, role: String) -> Bool {
        guard CommanderProgression.CommanderRole(rawValue: role) != nil,
              let i = state.commanders.firstIndex(where: { $0.id == id }) else { return false }
        state.commanders[i].role = role
        save(); objectWillChange.send()
        return true
    }

    /// Sets the default primary/secondary commanders for future marches.
    /// Passing nil clears a slot. Primary and secondary must differ.
    @discardableResult
    func setMarchCommanders(primaryId: String?, secondaryId: String?) -> Bool {
        if let p = primaryId, state.commanders.first(where: { $0.id == p }) == nil { return false }
        if let s = secondaryId, state.commanders.first(where: { $0.id == s }) == nil { return false }
        guard primaryId == nil || secondaryId == nil || primaryId != secondaryId else { return false }
        state.marchPrimaryId = primaryId
        state.marchSecondaryId = secondaryId
        save(); objectWillChange.send()
        return true
    }

    /// Grants commander-specific skill materials (used by the acceptance
    /// seed; real sources arrive with later packages).
    func grantCommanderMaterials(id: String, count: Int) {
        guard let c = state.commanders.first(where: { $0.id == id }), count > 0 else { return }
        let key = CommanderProgression.materialKey(for: c.key)
        state.inventory[key, default: 0] += count
        save(); objectWillChange.send()
    }

    // MARK: - Retention acceptance seed (launch-arg only, never in normal play)

    /// Builds a realistic mid-run realm for the retention acceptance UI
    /// test: busy queues, levelled commanders, troops, a march out, full AP.
    /// Only runs on a fresh realm so it never overwrites real progress.
    /// Acceptance only (--show-bank): a pending capped bank so the
    /// welcome-back receipt + collect chip are capturable.
    func seedBankReceipt() {
        state.bankedResources = ["wood": 5760, "stone": 4320, "food": 2880, "gold": 1440]
        // Storage headroom so collect drains fully (overflow stays
        // banked by design; the acceptance flow asserts the chip
        // disappears after one collect).
        for (kind, banked) in state.bankedResources {
            if var r = state.resources[kind] {
                // Realistic drain (r5 N3): live rate kept, cap
                // raised only to amount + banked + 10 minutes of
                // live accrual — settle-on-collect runs for real
                // and overflow remains possible in principle; the
                // non-degenerate overflow case is offline-tested
                // separately, not masked by this seed.
                r.cap = max(r.cap, r.amount + banked + r.ratePerSec * 600)
                r.updatedAt = clock()
                state.resources[kind] = r
            }
        }
        state.bankReceipt = OfflineBank.Receipt(
            awaySeconds: 14 * 3600 + 120,
            bankedSeconds: OfflineBank.capSeconds,
            gains: state.bankedResources,
            completedLabels: ["Stone Walls → Lv 3", "Train 10 Infantry"])
        save(); objectWillChange.send()
    }

    /// Acceptance re-arm (slice 5): the suite reuses one
    /// simulator, so earlier tests consume the seeded state —
    /// the completion lab lands the walls before the queues
    /// test runs (Stone Walls queue gone, CI 48859615879) and a
    /// launched march drains troops/AP. Screens under test
    /// re-arm exactly what they assert, on the existing realm.
    func seedAcceptance(completionInSeconds: Double? = nil,
                        rearmQueues: Bool = false,
                        rearmMarch: Bool = false,
                        seedCosmetics: Bool = false) {
        if rearmQueues || rearmMarch || seedCosmetics {
            let now = clock()
            if rearmQueues, state.buildings.contains(where: { $0.id == "acc-walls" }) {
                if let i = state.buildings.firstIndex(where: { $0.id == "acc-walls" }) {
                    state.buildings[i].state = "building"
                }
                state.buildQueues = [QueueRec(id: "acc-build", kind: "build", refId: "acc-walls",
                                              label: "Stone Walls → Lv 3", extra: "walls:3",
                                              startsAt: now, endsAt: now.addingTimeInterval(45 * 60))]
                state.researchQueue = QueueRec(id: "acc-research", kind: "research", refId: "war_drills",
                                               label: "War Drills", extra: "war_drills",
                                               startsAt: now, endsAt: now.addingTimeInterval(30 * 60))
                state.trainQueues = [QueueRec(id: "acc-train", kind: "train", refId: "",
                                              label: "10× Ashguard, 5× Sparkshot Archers (Blazing)",
                                              extra: "2:infantry=10,cavalry=0,archers=5,siege=0",
                                              startsAt: now, endsAt: now.addingTimeInterval(20 * 60))]
            }
            if rearmMarch {
                state.actionPoints = ActionPoints.cap
                state.apUpdatedAt = now
                var t1 = state.troops["1"] ?? [:]
                t1["infantry"] = max(t1["infantry"] ?? 0, 40)
                state.troops["1"] = t1
            }
            if seedCosmetics {
                // Two earned banners, first equipped: the equip
                // flow and the wall pennants are capturable.
                grantBanners(["banner-emberfall", "banner-frostwatch"])
                if state.equippedBanner == nil {
                    state.equippedBanner = "banner-emberfall"
                }
            }
            save(); objectWillChange.send()
            // Fall through: a fresh realm still needs the full
            // seed below; the guard there skips a seeded realm.
        }
        // Completion lab: the suite reuses one simulator, so earlier
        // tests already seeded the realm and the fresh-realm guard
        // below would skip re-seeding — the walls would never land
        // during this launch (CI 48775868678/48782418863). Force
        // just the completion queue on the existing seeded realm.
        if let completionInSeconds,
           state.buildings.contains(where: { $0.id == "acc-walls" }) {
            let now = clock()
            if let i = state.buildings.firstIndex(where: { $0.id == "acc-walls" }) {
                state.buildings[i].state = "building"
            }
            state.buildQueues = [QueueRec(id: "acc-build", kind: "build", refId: "acc-walls",
                                          label: "Stone Walls → Lv 3", extra: "walls:3",
                                          startsAt: now,
                                          endsAt: now.addingTimeInterval(completionInSeconds))]
            save(); objectWillChange.send()
            return
        }
        guard state.commanders.isEmpty, state.buildings.count <= 1 else { return }
        let now = clock()
        for kind in ResourceKind.allCases {
            state.resources[kind.rawValue]?.amount = 50_000
            state.resources[kind.rawValue]?.cap = 100_000
            state.resources[kind.rawValue]?.ratePerSec = 0
            state.resources[kind.rawValue]?.updatedAt = now
        }
        // Ring composition (round 4, Claude Pass 2): the old seed
        // put the producers in a 2x2 grid that overlapped
        // (quarry<->barracks 24pt) and touched the Citadel. The
        // Citadel holds the centre on its 3x3 footprint; the seven
        // producers ring it with >=13pt clear ground between every
        // pair (all footprints verified non-overlapping by
        // DistrictGrid.canPlace in the offline suite). Cells are
        // footprint origins, not slot indices. (60,62) stays free:
        // the retention test taps it for the Build sheet.
        state.buildings = [
            BuildingRec(id: "citadel-0", type: "citadel", level: 3, cell: CGPoint(x: 62, y: 62), state: "active"),
            BuildingRec(id: "acc-farm", type: "farm", level: 3, cell: CGPoint(x: 57, y: 61), state: "active"),
            BuildingRec(id: "acc-lumber", type: "lumber", level: 3, cell: CGPoint(x: 61, y: 57), state: "active"),
            BuildingRec(id: "acc-quarry", type: "quarry", level: 2, cell: CGPoint(x: 68, y: 56), state: "active"),
            BuildingRec(id: "acc-goldmint", type: "goldmint", level: 2, cell: CGPoint(x: 56, y: 68), state: "active"),
            BuildingRec(id: "acc-barracks", type: "barracks", level: 3, cell: CGPoint(x: 62, y: 68), state: "active"),
            BuildingRec(id: "acc-academy", type: "academy", level: 4, cell: CGPoint(x: 68, y: 68), state: "active"),
            BuildingRec(id: "acc-walls", type: "walls", level: 2, cell: CGPoint(x: 68, y: 62), state: "building"),
        ]
        state.research = ["iron_tools", "harvest", "tier2_arms"]
        state.buildQueues = [QueueRec(id: "acc-build", kind: "build", refId: "acc-walls",
                                      label: "Stone Walls → Lv 3", extra: "walls:3",
                                      startsAt: now,
                                      // Completion-lab variant (kingdom
                                      // slice 1): the walls land seconds
                                      // after launch so the completion FX
                                      // capture is deterministic.
                                      endsAt: now.addingTimeInterval(completionInSeconds ?? 45 * 60))]
        state.researchQueue = QueueRec(id: "acc-research", kind: "research", refId: "war_drills",
                                       label: "War Drills", extra: "war_drills",
                                       startsAt: now, endsAt: now.addingTimeInterval(30 * 60))
        state.trainQueues = [QueueRec(id: "acc-train", kind: "train", refId: "",
                                      label: "10× Ashguard, 5× Sparkshot Archers (Blazing)",
                                      extra: "2:infantry=10,cavalry=0,archers=5,siege=0",
                                      startsAt: now, endsAt: now.addingTimeInterval(20 * 60))]
        state.troops = ["1": ["infantry": 40, "archers": 25, "cavalry": 20, "siege": 5],
                        "2": ["infantry": 25, "archers": 15, "cavalry": 5, "siege": 0],
                        "3": [:]]
        let theme = ThemePack.active
        let epicName = theme.commanderPool(rarity: .epic).first ?? "Pyra the Dawnkeeper"
        let rareName = theme.commanderPool(rarity: .rare).first ?? "Kaelis"
        let commonName = theme.commanderPool(rarity: .common).first ?? "Bram"
        var pyra = Commander(id: "acc-pyra", key: epicName, level: 12, xp: 40, stars: 5,
                             rarity: CommanderRarity.epic.rawValue)
        pyra.skills = [3, 2, 1, 0]
        pyra.talentPoints = 2
        pyra.talents = ["might": 4, "cunning": 3, "vigor": 2]
        pyra.role = "wilds"
        var kaelis = Commander(id: "acc-kaelis", key: rareName, level: 8, xp: 120, stars: 3,
                               rarity: CommanderRarity.rare.rawValue)
        kaelis.skills = [2, 1, 0, 0]
        kaelis.talentPoints = 1
        kaelis.talents = ["might": 2]
        kaelis.role = "field"
        var bram = Commander(id: "acc-bram", key: commonName, level: 5, xp: 0, stars: 1,
                             rarity: CommanderRarity.common.rawValue)
        bram.skills = [1, 0, 0, 0]
        bram.role = "gathering"
        state.commanders = [pyra, kaelis, bram]
        state.marchPrimaryId = "acc-pyra"
        state.marchSecondaryId = "acc-kaelis"
        for c in state.commanders {
            state.inventory[CommanderProgression.materialKey(for: c.key), default: 0] += 25
        }
        state.inventory["speedup_15m"] = 2
        state.actionPoints = ActionPoints.cap
        state.apUpdatedAt = now
        state.streakDays = 7
        state.lastLoginDay = LocalSim.dayString(now)
        if let node = state.nodes.first(where: { !$0.defeated }) {
            state.marches = [MarchRec(id: "acc-march", troops: ["infantry": 15, "archers": 5],
                                      tier: 2, nodeId: node.id,
                                      // Arrives +600s, not +120s: the
                                      // suite takes ~8 minutes, and a
                                      // +120s arrival resolves DURING the
                                      // commander test — Pyra gains +100
                                      // victory XP (40 -> 140) mid-wait
                                      // and the exact-XP assertions fail
                                      // (CI run 48296964822). The march
                                      // stays in flight for the whole
                                      // suite; the march test launches its
                                      // own march and does not need this
                                      // one to resolve.
                                      departsAt: now.addingTimeInterval(-60),
                                      arrivesAt: now.addingTimeInterval(600),
                                      returning: false, returnsAt: nil,
                                      primaryCommanderId: "acc-pyra",
                                      secondaryCommanderId: "acc-kaelis")]
            var t2 = state.troops["2"] ?? [:]
            t2["infantry"] = max(0, (t2["infantry"] ?? 0) - 15)
            t2["archers"] = max(0, (t2["archers"] ?? 0) - 5)
            state.troops["2"] = t2
        }
        state.onboardingDone = true
        state.onboardingStep = 3
        applyProduction()
        save(); objectWillChange.send()
    }

    // MARK: - Summon (offline gacha with pity)

    /// Gold one pull costs (config; kingdom slice 1).
    var summonCostGold: Int { config.summon.pullCostGold }

    func summon(count: Int) -> [Commander] {
        let theme = ThemePack.active
        var out: [Commander] = []
        guard (1...10).contains(count) else { return [] }
        // Kingdom slice 1: summon actually charges. Gold is earned
        // in play (mint, quests, dens); purchases stay disabled, so
        // there is no paid shortcut around the cost. Insufficient
        // gold: no pulls, no charge, pity untouched.
        let cost = LevelCost(wood: 0, stone: 0, food: 0,
                             gold: summonCostGold * count, seconds: 0)
        guard canAfford(cost) else { return [] }
        spend(cost)
        var rng = SeededRNG(seed: UInt64(max(0, clock().timeIntervalSince1970)) ^ 0x9E3779B9)
        for _ in 0..<count {
            state.pity -= 1
            let roll = rng.nextDouble()
            let rarity: CommanderRarity
            if state.pity <= 0 {
                rarity = .epic; state.pity = config.summon.pityEpic
            } else if roll < (config.summon.rates["epic"] ?? 0.05) {
                rarity = .epic; state.pity = config.summon.pityEpic
            } else if roll < (config.summon.rates["epic"] ?? 0.05) + (config.summon.rates["rare"] ?? 0.25) {
                rarity = .rare
            } else {
                rarity = .common
            }
            let pool = theme.commanderPool(rarity: rarity)
            let name = pool.randomElement() ?? "Warden"
            let c = Commander(id: UUID().uuidString, key: name, level: 1, xp: 0,
                              stars: rarity == .epic ? 5 : rarity == .rare ? 3 : 1,
                              rarity: rarity.rawValue)
            state.commanders.append(c)
            out.append(c)
        }
        bumpQuest("summon")
        save(); objectWillChange.send()
        return out
    }

    // MARK: - Earned banners (kingdom slice 5)

    /// Unlock any banners the milestone earns; returns the newly
    /// unlocked ids. Idempotent — re-earning never duplicates.
    @discardableResult
    func grantBanners(_ ids: [String]) -> [String] {
        var fresh: [String] = []
        for id in ids where EarnedCosmetics.banner(id: id) != nil
            && !state.unlockedBanners.contains(id) {
            state.unlockedBanners.append(id)
            fresh.append(id)
        }
        return fresh
    }

    /// Equip an unlocked banner on the walls (nil = plain walls).
    /// A locked or unknown banner can never equip — there is no
    /// purchase path around the milestone.
    @discardableResult
    func equipBanner(_ id: String?) -> Bool {
        if let id {
            guard state.unlockedBanners.contains(id),
                  EarnedCosmetics.banner(id: id) != nil else { return false }
        }
        state.equippedBanner = id
        save(); objectWillChange.send()
        return true
    }

    // MARK: - Quests / welcome

    /// Grants guaranteed-epic commanders (e.g. the Warden's Cache bundle).
    /// Follows the summon convention: pity resets on every epic pull.
    func summonEpics(count: Int) -> [Commander] {
        let theme = ThemePack.active
        var out: [Commander] = []
        for _ in 0..<count {
            let pool = theme.commanderPool(rarity: .epic)
            let name = pool.randomElement() ?? "Warden"
            let c = Commander(id: UUID().uuidString, key: name, level: 1, xp: 0,
                              stars: 5, rarity: CommanderRarity.epic.rawValue)
            state.commanders.append(c)
            out.append(c)
            state.pity = config.summon.pityEpic
        }
        bumpQuest("summon")
        save(); objectWillChange.send()
        return out
    }

    static func dailyQuests() -> [String] { ["build", "train", "battle", "summon", "speedup", "research"] }

    /// Player-local calendar day ("yyyy-MM-dd") for daily resets.
    /// Local midnight is the genre convention (Tiles Survive/RoK
    /// reset on the player's day); the formatter is pinned to a
    /// Gregorian calendar + POSIX locale so a non-Gregorian device
    /// calendar or locale digits can never corrupt the stored day
    /// string (Codex flag, Dec 10).
    static func dayString(_ d: Date) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }

    func questTitle(_ id: String) -> String {
        switch id {
        case "build": return "Raise a building"
        case "train": return "Train 10 troops"
        case "battle": return "Win a battle"
        case "summon": return "Recruit a commander"
        case "speedup": return "Use a speedup"
        case "research": return "Research a technology"
        default: return id
        }
    }

    func questTarget(_ id: String) -> Int {
        switch id {
        case "train": return 10
        default: return 1
        }
    }

    private func bumpQuest(_ id: String, by n: Int = 1) {
        guard let i = state.quests.firstIndex(where: { $0.id == id }) else { return }
        state.quests[i].progress = min(questTarget(id), state.quests[i].progress + n)
    }

    func claimQuest(_ id: String) -> Bool {
        guard let i = state.quests.firstIndex(where: { $0.id == id }),
              !state.quests[i].claimed, state.quests[i].progress >= questTarget(id) else { return false }
        state.quests[i].claimed = true
        // Daily milestone -> banner (slice 5): claimed count is
        // today's, quests reset at local midnight; the unlock
        // itself is permanent.
        grantBanners(EarnedCosmetics.earnedByDailyClaims(
            state.quests.filter(\.claimed).count))
        grant(["gold": 150, "wood": 100])
        state.inventory["speedup_15m", default: 0] += 1
        save(); objectWillChange.send()
        return true
    }

    /// Generous welcome track: day N is claimable once day N-1 is claimed and
    /// at least N-1 days passed since start. Missed days never expire.
    func welcomeDays() -> [WelcomeDay] {
        let days = Int(clock().timeIntervalSince(state.welcomeStart) / 86400) + 1
        return (1...7).map { d in
            let reward: [String: Int]
            switch d {
            case 1: reward = ["wood": 300, "food": 300]
            case 2: reward = ["gold": 300]
            case 3: reward = ["speedup_15m": 2]
            case 4: reward = ["stone": 500, "wood": 500]
            case 5: reward = ["gold": 800]
            case 6: reward = ["speedup_15m": 3]
            default: reward = ["gold": 1500]
            }
            let prevClaimed = d == 1 || state.welcomeClaimed.contains(d - 1)
            return WelcomeDay(id: d, reward: reward,
                              claimed: state.welcomeClaimed.contains(d),
                              available: !state.welcomeClaimed.contains(d) && prevClaimed && d <= max(days, 1))
        }
    }

    func claimWelcome(day: Int) -> Bool {
        guard welcomeDays().first(where: { $0.id == day })?.available == true else { return false }
        state.welcomeClaimed.append(day)
        let reward = welcomeDays().first(where: { $0.id == day })?.reward ?? [:]
        for (k, v) in reward {
            if k == "speedup_15m" { state.inventory[k, default: 0] += v }
            else { grant([k: v]) }
        }
        save(); objectWillChange.send()
        return true
    }

    // MARK: - Snapshot for UI

    func snapshot() -> CitySnapshot {
        var res: [ResourceKind: ResourceView] = [:]
        for kind in ResourceKind.allCases {
            if let r = state.resources[kind.rawValue] {
                res[kind] = ResourceView(kind: kind, amount: r.amount, cap: r.cap, ratePerSec: r.ratePerSec, updatedAt: r.updatedAt)
            }
        }
        let buildings = state.buildings.map { b -> BuildingView in
            let end = state.buildQueues.first { $0.refId == b.id }?.endsAt
            let key = BuildingKey(rawValue: b.type) ?? .citadel
            let fp = ThemePack.active.footprint(key)
            return BuildingView(id: b.id, type: key,
                                level: b.level, cell: b.cell,
                                footprint: CGSize(width: fp.w, height: fp.h),
                                state: b.state, endsAt: end)
        }
        var troops: [Int: [TroopType: Int]] = [:]
        for (tierStr, dict) in state.troops {
            guard let tier = Int(tierStr) else { continue }
            var inner: [TroopType: Int] = [:]
            for (t, n) in dict { if let type = TroopType(rawValue: t) { inner[type] = n } }
            troops[tier] = inner
        }
        let buildQ = state.buildQueues.map { q in QueueView(id: q.id, kind: "build", label: q.label, endsAt: q.endsAt, startsAt: q.startsAt) }
        let trainQ = state.trainQueues.map { q in QueueView(id: q.id, kind: "train", label: q.label, endsAt: q.endsAt, startsAt: q.startsAt) }
        return CitySnapshot(resources: res, buildings: buildings, troops: troops,
                            power: power(), buildQueues: buildQ, trainQueues: trainQ,
                            research: Set(state.research), cityId: "local", cityName: state.cityName)
    }

    func power() -> Int {
        let tierMult: [Int: Double] = [1: 1.0, 2: 1.6, 3: 2.5]
        var p = 0
        for (tierStr, dict) in state.troops {
            let mult = tierMult[Int(tierStr) ?? 1] ?? 1.0
            for (t, n) in dict {
                if let type = TroopType(rawValue: t), let s = config.troopStats(type) {
                    p += Int(Double(n * s.basePower) * mult)
                }
            }
        }
        p += state.buildings.reduce(0) { $0 + $1.level * 10 }
        p += state.commanders.reduce(0) { $0 + $1.stars * 50 }
        return p
    }

    func nodeViews() -> [NodeView] {
        state.nodes.map {
            NodeView(id: $0.id, x: $0.x, y: $0.y, level: $0.level, name: $0.name,
                     amount: $0.amount, defeated: $0.defeated, kind: $0.kind,
                     holdingName: $0.holdingName, role: $0.role,
                     respawnAt: $0.respawnAt, generation: $0.generation,
                     campaignCleared: $0.campaignCleared)
        }
    }

    func marchViews() -> [MarchView] {
        state.marches.map { m in
            var t: [TroopType: Int] = [:]
            for (k, v) in m.troops { if let type = TroopType(rawValue: k) { t[type] = v } }
            let node = state.nodes.first { $0.id == m.nodeId }
            return MarchView(id: m.id, troops: t, tier: m.tier, tx: node?.x ?? 0, ty: node?.y ?? 0,
                             purpose: "attack", departsAt: m.departsAt, arrivesAt: m.arrivesAt,
                             status: m.returning ? "returning" : "marching",
                             returnsAt: m.returnsAt, nodeId: m.nodeId,
                             nodeName: node?.holdingName ?? node?.name)
        }
    }

    func reportViews() -> [BattleReport] { state.reports }

    // MARK: - Onboarding

    func suspend() {
        // Idempotent: a repeated suspend must not tick again and
        // stamp lastSeenAt forward, shrinking the away window.
        guard !tickSuspended else { return }
        tick()
        tickSuspended = true
        // Presence ends here: anything landing after this is away
        // work until resume() advances liveSince past catch-up.
        liveSince = .distantFuture
    }

    /// Foreground return: same capped bank as launch. Returns the
    /// welcome-back receipt, or nil for a short absence.
    func resume() -> OfflineBank.Receipt? {
        let awaySeconds = clock().timeIntervalSince(state.lastSeenAt)
        let previousLabels = state.bankReceipt?.completedLabels ?? []
        if awaySeconds >= OfflineBank.thresholdSeconds {
            bankWindow = (start: state.lastSeenAt,
                          end: state.lastSeenAt.addingTimeInterval(OfflineBank.capSeconds))
        }
        awayCompletedLabels = []
        inCatchUp = true
        tick()
        inCatchUp = false
        bankWindow = nil
        // Short absences with finished work still receipt (r4 D3);
        // a short absence with nothing finished stays silent.
        var receipt: OfflineBank.Receipt?
        if awaySeconds > 60 || !awayCompletedLabels.isEmpty {
            receipt = makeAwayReceipt(awaySeconds: awaySeconds,
                                      previousLabels: previousLabels)
            if let receipt {
                state.bankReceipt = receipt
                save()
            }
        }
        tickSuspended = false
        liveSince = clock()
        return receipt
    }

    /// Pending bank expressed as seconds of production at current
    /// rates — the truthful fill for meter/chip/receipt (r4 D2),
    /// derived from the stock itself, never from one absence.
    var pendingBankSeconds: Double {
        var seconds = 0.0
        for kind in ResourceKind.allCases {
            guard let banked = state.bankedResources[kind.rawValue], banked > 0
            else { continue }
            let rate = state.resources[kind.rawValue]?.ratePerSec ?? 0
            // Positive stock at zero rate is still a full bank
            // (r5): never report an empty meter over real stock.
            seconds = max(seconds, rate > 0 ? banked / rate
                                            : OfflineBank.capSeconds)
        }
        return min(seconds, OfflineBank.capSeconds)
    }

    /// Build the welcome-back receipt from the pending bank stock:
    /// gains are what collect will actually credit, bankedSeconds
    /// is the stock's fill, and labels merge with any uncollected
    /// previous receipt instead of destroying it (r4 D1/D2).
    private func makeAwayReceipt(awaySeconds: Double,
                                 previousLabels: [String]) -> OfflineBank.Receipt? {
        var gains: [String: Double] = [:]
        for kind in ResourceKind.allCases {
            if let v = state.bankedResources[kind.rawValue], v > 0.5 {
                gains[kind.rawValue] = v
            }
        }
        var labels = previousLabels
        for label in awayCompletedLabels where !labels.contains(label) {
            labels.append(label)
        }
        guard !gains.isEmpty || !labels.isEmpty else { return nil }
        return OfflineBank.Receipt(
            awaySeconds: awaySeconds,
            bankedSeconds: pendingBankSeconds,
            gains: gains, completedLabels: labels)
    }

    /// Banked production waiting to collect (kind, amount), and
    /// the pending receipt. Dismissing the sheet keeps both.
    var pendingBank: [(ResourceKind, Double)] {
        ResourceKind.allCases.compactMap { kind in
            guard let v = state.bankedResources[kind.rawValue], v > 0.5 else { return nil }
            return (kind, v)
        }
    }

    /// Collect the bank into storage. Overflow past the storage
    /// cap stays banked (never destroyed); the receipt clears
    /// only when the bank empties, so collect is once-only per
    /// banked unit and a relaunch cannot double-award.
    @discardableResult
    func collectBank() -> [(ResourceKind, Double)] {
        // Settle live production first so room is computed from
        // current storage, not a stale pre-tick amount.
        if bankWindow == nil { accrueResources(until: clock()) }
        var credited: [(ResourceKind, Double)] = []
        for kind in ResourceKind.allCases {
            guard var r = state.resources[kind.rawValue],
                  let banked = state.bankedResources[kind.rawValue], banked > 0
            else { continue }
            let room = max(0, r.cap - r.amount)
            let take = min(room, banked)
            if take > 0 {
                r.amount += take
                state.resources[kind.rawValue] = r
                credited.append((kind, take))
            }
            let left = banked - take
            if left > 0.5 {
                state.bankedResources[kind.rawValue] = left
            } else {
                state.bankedResources[kind.rawValue] = nil
            }
        }
        // Partial collect: the receipt is REBUILT from what
        // remains banked (r5 N5) — chip/meter must never report
        // the pre-collect snapshot over a drained bank.
        if pendingBank.isEmpty {
            state.bankReceipt = nil
        } else if let old = state.bankReceipt {
            state.bankReceipt = OfflineBank.Receipt(
                awaySeconds: old.awaySeconds,
                bankedSeconds: pendingBankSeconds,
                gains: Dictionary(uniqueKeysWithValues:
                    pendingBank.map { ($0.0.rawValue, $0.1) }),
                completedLabels: old.completedLabels)
        }
        save(); objectWillChange.send()
        return credited
    }

    func advanceOnboarding() {
        state.onboardingStep += 1
        if state.onboardingStep >= 3 { state.onboardingDone = true }
        save(); objectWillChange.send()
    }

    func skipOnboarding() {
        state.onboardingDone = true
        save(); objectWillChange.send()
    }

    func resetOnboarding() {
        state.onboardingDone = false
        state.onboardingStep = 0
        save(); objectWillChange.send()
    }

    func resetAll() {
        state = Self.freshState(now: clock())
        save(); objectWillChange.send()
    }
}

// MARK: - Deterministic RNG (stable node/battle generation)

struct SeededRNG {
    private var s: UInt64
    init(seed: UInt64) { s = seed == 0 ? 0x9E3779B97F4A7C15 : seed }
    mutating func next() -> UInt64 {
        s ^= s >> 12; s ^= s << 25; s ^= s >> 27
        return s &* 2685821657736338717
    }
    mutating func next(upper: Int) -> Int { Int(next() % UInt64(max(1, upper))) }
    mutating func nextDouble() -> Double { Double(next() % 1_000_000) / 1_000_000.0 }
}

private func n2(_ n: Int) -> String { "\(n)" }


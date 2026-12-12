import Foundation
import SwiftUI
import AuthenticationServices

// MARK: - GameState
//
// The single source of truth for the UI. Two modes:
//
//   .offline — LocalSim. Full PvE city game, no sign-in, works on a plane.
//   .online  — Henry's server. Dumb terminal: renders server state, sends
//              intents, never computes outcomes.
//
// The UI only ever sees mode-agnostic snapshots (CitySnapshot, NodeView,
// MarchView). Features that need the server are badged in the UI.

@MainActor
final class GameState: ObservableObject {
    enum Mode: Equatable { case offline, online }

    static let shared = GameState()

    @Published private(set) var mode: Mode = .offline
    @Published var snapshot: CitySnapshot?
    @Published var nodes: [NodeView] = []
    @Published var marches: [MarchView] = []
    @Published var reports: [BattleReport] = []
    @Published var commanders: [Commander] = []
    @Published var quests: [Quest] = []
    @Published var welcomeDays: [WelcomeDay] = []
    @Published var inventory: [InventoryItem] = []
    // Retention Package A (MATCH 4): Action Points, published for the AP bar.
    @Published var actionPoints: Int = ActionPoints.cap
    @Published var apFullInSeconds: TimeInterval = 0
    /// Default march commanders (primary / secondary), published for pickers.
    @Published var marchPrimaryId: String?
    @Published var marchSecondaryId: String?
    @Published var worlds: [World] = []
    @Published var pity: Int = 30
    @Published private(set) var onlineConfig: ServerGameConfig?
    @Published private(set) var mapOriginX = 0
    @Published private(set) var mapOriginY = 0
    @Published private(set) var onlineCityX = 0
    @Published private(set) var onlineCityY = 0
    @Published var lastError: String?
    @Published var isBusy = false
    @Published var awaySheet: AwayGainsBox?
    @Published var onboardingDone = false
    /// Filled when a summon-10x consumable is granted offline; SummonView presents it.
    @Published var pendingSummonResults: [Commander]?
    /// Kingdom slice 1: recent queue completions for in-world FX
    /// (toast + building glow). Live completions only.
    @Published var completions: [LocalSim.CompletionEvent] = []
    /// Kingdom slice 2: pending offline bank (collect chip + meter).
    @Published var bankReceipt: OfflineBank.Receipt?
    @Published var pendingBank: [(ResourceKind, Double)] = []
    /// Live bank fill (seconds of production) — the chip reads
    /// this, never a frozen receipt snapshot (r5 N5).
    @Published var pendingBankSeconds: Double = 0
    /// Kingdom slice 5: earned banner ids + equipped banner.
    @Published var unlockedBanners: [String] = []
    @Published var equippedBanner: String?

    let local = LocalSim()
    let api = APIClient.shared
    let ws = WSClient()
    let store = StoreManager.shared

    /// Local-only retention counters (slice 1). Persisted to
    /// UserDefaults; nothing leaves the device.
    private(set) var analytics = LocalAnalytics()
    private let sessionStart = Date()
    private var firstActionRecorded = false
    private var lastIdleSample = Date()
    private var previousIdleKinds: Set<String>?
    private var foregroundSeconds: Double = 0
    private var lastAnalyticsSave = Date.distantPast

    private var cityId: String?
    private var worldId: Int?
    private var pollTask: Task<Void, Never>?
    private var wasBackgrounded = false

    private init() {
        // Retention acceptance: a launch-arg-only seeded mid-run realm for
        // the UI test. Never runs in normal play; never overwrites progress.
        if ProcessInfo.processInfo.arguments.contains("--emberfall-acceptance") {
            // Completion lab: walls land ~75s after launch (CI AX
            // snapshot delays ate a 6s window + 12s toast, runs
            // 48775868678-48788999804) so the
            // completion FX is capturable deterministically.
            let completionSoon = ProcessInfo.processInfo.arguments.contains("--show-completion")
            local.seedAcceptance(
                completionInSeconds: completionSoon ? 75 : nil,
                rearmQueues: ProcessInfo.processInfo.arguments.contains("--show-queues") || ProcessInfo.processInfo.arguments.contains("--rearm-queues"),
                rearmMarch: ProcessInfo.processInfo.arguments.contains("--show-march"),
                seedCosmetics: ProcessInfo.processInfo.arguments.contains("--show-cosmetics"))
            if ProcessInfo.processInfo.arguments.contains("--show-bank") {
                local.seedBankReceipt()
            }
        }
        // Landscape foundation (JOB ZERO): daily login streak for the city
        // side panel. Runs on every launch, after the seed, so the seeded
        // realm keeps its 7-day streak.
        local.recordLoginDay()
        if let data = UserDefaults.standard.data(forKey: "emberfall.analytics.v1"),
           let saved = try? JSONDecoder().decode(LocalAnalytics.self, from: data) {
            analytics = saved
        }
        analytics.recordSessionStart(now: sessionStart)
        saveAnalytics()
        onboardingDone = local.state.onboardingDone
        refreshLocal()
        // Away sheet: gains since last session. Suppressed under the
        // acceptance launch arg: a modal at launch races the acceptance
        // auto-open sheets — a child sheet presenting while the away sheet
        // is up dismisses both (CI run 48262949105, march + troops) — and
        // the away sheet is orthogonal to the retention screens verified
        // here. Normal play is unaffected.
        if ProcessInfo.processInfo.arguments.contains("--show-bank"),
           let receipt = local.state.bankReceipt {
            awaySheet = AwayGainsBox(id: UUID(), receipt: receipt)
        } else if let receipt = local.startupReceipt {
            analytics.recordReturn(awaySeconds: receipt.awaySeconds, capped: receipt.capped)
            saveAnalytics()
            if UserDefaults.standard.bool(forKey: "emberfall.launchedBefore")
                && !ProcessInfo.processInfo.arguments.contains("--emberfall-acceptance") {
                awaySheet = AwayGainsBox(id: UUID(), receipt: receipt)
            }
        }
        UserDefaults.standard.set(Date(), forKey: "emberfall.lastLaunch")
        UserDefaults.standard.set(true, forKey: "emberfall.launchedBefore")
        local.save()
        local.onTick = { [weak self] in
            guard let self, self.mode == .offline else { return }
            self.refreshLocal()
        }

        ws.onEvent = { [weak self] event in
            Task { @MainActor [weak self] in self?.handleServerEvent(event) }
        }
    }

    // MARK: - Mode switching

    func goOnline(worldId: Int, cityId: String) {
        self.worldId = worldId
        self.cityId = cityId
        mode = .online
        awaySheet = nil
        // r5 N7/N8: pause the offline sim timer under online
        // mode, and drain completion FX so the 20Hz glow layer
        // cannot pin itself on stale events refreshLocal will
        // never age out while online.
        local.pauseTimer()
        completions = []
        onlineConfig = nil
        UserDefaults.standard.set(worldId, forKey: "emberfall.worldId")
        UserDefaults.standard.set(cityId, forKey: "emberfall.cityId")
        ws.start()
        Task { await refreshOnline() }
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 15_000_000_000) }
                catch { break }
                await self?.refreshOnlineQuiet()
            }
        }
    }

    func goOffline() {
        pollTask?.cancel()
        ws.stop()
        api.signOut()
        mode = .offline
        cityId = nil
        worldId = nil
        UserDefaults.standard.removeObject(forKey: "emberfall.cityId")
        UserDefaults.standard.removeObject(forKey: "emberfall.worldId")
        local.resumeTimer()
        local.tick()
        refreshLocal()
    }

    // MARK: - Local refresh

    func refreshLocal() {
        if let error = local.persistenceError { lastError = error }
        onboardingDone = local.state.onboardingDone
        snapshot = local.snapshot()
        nodes = local.nodeViews()
        marches = local.marchViews()
        reports = local.reportViews()
        commanders = local.state.commanders
        pity = local.state.pity
        quests = local.state.quests.map { q in
            Quest(id: q.id, title: local.questTitle(q.id), description: "",
                  progress: q.progress, target: local.questTarget(q.id),
                  reward: ["gold": 150, "wood": 100, "speedup_15m": 1], claimed: q.claimed)
        }
        welcomeDays = local.welcomeDays()
        inventory = local.state.inventory.map { (k, v) in
            InventoryItem(id: k, itemKey: k, name: itemDisplayName(k),
                          description: itemDisplayDescription(k), qty: v)
        }
        actionPoints = local.currentAP()
        apFullInSeconds = local.secondsUntilAPFull()
        marchPrimaryId = local.state.marchPrimaryId
        marchSecondaryId = local.state.marchSecondaryId
        // Completion FX: publish new live completions with a sound +
        // haptic hook. Old events age out of the toast on their own.
        let fresh = local.completions.filter { Date().timeIntervalSince($0.at) < 12 }
        // Identity, not count: a new completion landing as an old
        // one ages out must still sound (r3).
        if fresh.contains(where: { f in !completions.contains { $0.id == f.id } }) {
            SoundManager.shared.play(.victory)
            Haptics.success()
        }
        completions = fresh
        bankReceipt = local.state.bankReceipt
        pendingBank = local.pendingBank
        pendingBankSeconds = local.pendingBankSeconds
        unlockedBanners = local.state.unlockedBanners
        equippedBanner = local.state.equippedBanner
        // Queue-idle sampling (r3-corrected): the interval belongs
        // to the PREVIOUS sample's idle set; away time contributes
        // zero (sample clock resets on foreground return); saves
        // throttled, not per-second.
        let now = Date()
        let dt = min(5, max(0, now.timeIntervalSince(lastIdleSample)))
        lastIdleSample = now
        if dt > 0 {
            if let previousIdleKinds {
                for kind in previousIdleKinds {
                    analytics.accumulateIdle(kind: kind, seconds: dt)
                }
            }
            analytics.totalSessionSeconds += dt
            foregroundSeconds += dt
            saveAnalytics()
        }
        previousIdleKinds = idleQueueKinds
    }

    /// Running-work end times by kind, for the quest pill's
    /// in-progress state (kingdom slice 1).
    var runningEndsAt: [String: Date] {
        var out: [String: Date] = [:]
        if let e = snapshot?.buildQueues.map(\.endsAt).min() { out["build"] = e }
        if let e = snapshot?.trainQueues.map(\.endsAt).min() { out["train"] = e }
        if mode == .offline, let e = local.state.researchQueue?.endsAt { out["research"] = e }
        if let e = marches.filter({ $0.status == "marching" }).map(\.arrivesAt).min() { out["march"] = e }
        return out
    }

    /// What the home quest pill shows (claimable > in-progress >
    /// next > done). One source for City strip + World chip.
    var questPillDisplay: QuestPill.Display {
        QuestPill.display(
            quests: quests.map {
                QuestPill.QuestState(id: $0.id, title: $0.title,
                                     progress: $0.progress, target: $0.target,
                                     claimed: $0.claimed)
            },
            runningEndsAt: runningEndsAt)
    }

    /// Queue kinds currently idle — drives the amber badges on the
    /// existing bottom-bar icons (slice 1 trimmed; no slot column).
    /// Slot state per queue kind — counts for the Queues sheet,
    /// idle kinds for the bottom-bar badges.
    var queueSlotStates: [QueueSlots.SlotState] {
        mode == .offline ? local.slotStates() : [
            QueueSlots.state(kind: .build,
                             busyEndsAt: (snapshot?.buildQueues ?? []).map(\.endsAt)),
            QueueSlots.state(kind: .train,
                             busyEndsAt: (snapshot?.trainQueues ?? []).map(\.endsAt)),
            // Research is unavailable online — never badge it (r3:
            // permanent unresolvable nag). Busy-forever = no idle.
            QueueSlots.state(kind: .research, busyEndsAt: [.distantFuture]),
        ]
    }

    var idleQueueKinds: Set<String> {
        // Only badge work the player can actually start (r3):
        // training needs a Barracks, research an Academy.
        let buildingTypes: Set<String> = mode == .offline
            ? Set(local.state.buildings.filter { $0.level >= 1 }.map(\.type))
            : Set((snapshot?.buildings ?? []).map { $0.type.rawValue })
        return Set(queueSlotStates.filter(\.hasIdle).map { $0.kind.rawValue }.filter { kind in
            switch kind {
            case "train": return buildingTypes.contains("barracks")
            case "research": return mode == .offline && buildingTypes.contains("academy")
            default: return true
            }
        })
    }

    private func saveAnalytics(force: Bool = false) {
        // Throttled (r3): sampling calls this every tick; the
        // encode+write happens at most every 30s, forced on
        // actions and backgrounding.
        guard force || Date().timeIntervalSince(lastAnalyticsSave) >= 30 else { return }
        lastAnalyticsSave = Date()
        if let data = try? JSONEncoder().encode(analytics) {
            UserDefaults.standard.set(data, forKey: "emberfall.analytics.v1")
        }
    }

    /// Record a player action for the local counters; the first
    /// action of the session also stamps time-to-first-action.
    func recordAction(_ name: String, quantity: Int = 1) {
        analytics.recordEvent(name, count: quantity)
        if !firstActionRecorded {
            firstActionRecorded = true
            // Foreground seconds only — background absence never
            // inflates time-to-first-action (r3).
            analytics.lastTimeToFirstActionSeconds = foregroundSeconds
            analytics.firstActionSamples += 1
            analytics.totalTimeToFirstActionSeconds += foregroundSeconds
        }
        saveAnalytics(force: true)
    }

    private func itemDisplayName(_ key: String) -> String {
        switch key {
        case "speedup_15m": return "15-min Speedup"
        case "speedup_1h": return "1-hour Speedup"
        default:
            if key.hasPrefix("tome_") {
                return key.dropFirst(5).replacingOccurrences(of: "-", with: " ").capitalized + " Tome"
            }
            return key
        }
    }

    private func itemDisplayDescription(_ key: String) -> String {
        switch key {
        case "speedup_15m": return "Instantly advances a build, training, or research queue by 15 minutes."
        case "speedup_1h": return "Instantly advances a queue by 1 hour."
        default: return ""
        }
    }

    func buildCost(type: BuildingKey, level: Int) -> LevelCost? {
        mode == .offline ? local.buildCost(type: type, level: level)
            : onlineConfig?.buildings[type.serverKey]?.displayedCost(level: level)
    }

    func maximumBuildingLevel(_ type: BuildingKey) -> Int {
        mode == .offline ? ThemePack.maxBuildingLevel : (onlineConfig?.buildings[type.serverKey]?.maxLevel ?? 0)
    }

    var maximumTroopTier: Int {
        // Current server city payload aggregates troop counts without tier.
        // Do not use offline research to authorize online tier selection.
        mode == .offline ? local.maxTier() : 1
    }

    // MARK: - Online refresh (server is authoritative)

    func refreshOnline() async {
        guard mode == .online, let cityId else { return }
        let cid = cityId
        let wid = worldId
        isBusy = true
        defer { isBusy = false }
        do {
            async let city = api.city(cityId)
            async let ms = api.marches()
            async let reps = api.reports()
            async let cmds = api.commanders()
            async let qs = api.quests()
            async let wel = api.welcome()
            async let inv = api.inventory()
            async let config = api.worldConfig(wid ?? 0)
            var (c, m, r, cm, q, w, iv, cfg) = try await (city, ms, reps, cmds, qs, wel, inv, config)
            guard mode == .online, self.cityId == cid, self.worldId == wid else { return }
            if c.id == nil { c.id = cid }
            applyCity(c)
            marches = m.map(marchView(from:))
            reports = r
            commanders = cm
            quests = q
            welcomeDays = w
            inventory = iv
            onlineConfig = cfg
            // Map nodes come from the map bbox; refresh a default bbox around the city.
            if let wid {
                let x = max(0, c.x - 32), y = max(0, c.y - 32)
                let map = try await api.map(world: wid, x1: x, y1: y, x2: x + 63, y2: y + 63)
                guard mode == .online, self.cityId == cid, self.worldId == wid else { return }
                mapOriginX = x; mapOriginY = y
                onlineCityX = c.x; onlineCityY = c.y
                ws.subscribeMap(.init(x1: x, y1: y, x2: x + 63, y2: y + 63))
                nodes = map.tiles.compactMap { t -> NodeView? in
                    guard t.nodeKind != nil, (t.nodeAmount ?? 0) > 0 else { return nil }
                    return NodeView(id: "\(t.x),\(t.y)", x: t.x, y: t.y,
                                    level: t.nodeLevel ?? 1, name: nodeName(for: t),
                                    amount: t.nodeAmount, defeated: false)
                }
            }
            lastError = nil
        } catch {
            guard mode == .online, self.cityId == cid, self.worldId == wid else { return }
            lastError = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func refreshOnlineQuiet() async { await refreshOnline() }

    private func nodeName(for tile: MapTile) -> String {
        let theme = ThemePack.active
        return theme.enemy.nodeNames[(tile.x + tile.y) % theme.enemy.nodeNames.count]
    }

    private func applyCity(_ c: CityDetail) {
        var res: [ResourceKind: ResourceView] = [:]
        for kind in ResourceKind.allCases {
            if let r = c.resources[kind.rawValue] {
                res[kind] = ResourceView(kind: kind, amount: r.amount, cap: r.cap,
                                         ratePerSec: r.ratePerSec, updatedAt: r.updatedAt)
            }
        }
        let buildings = c.buildings.compactMap { b -> BuildingView? in
            guard let type = BuildingKey.fromServer(b.type) else { return nil }
            // The server still speaks slots; the client places by
            // cell + footprint (Claude A2.7) — the slot maps to its
            // old 2x2 plot origin.
            let origin = DistrictGrid.plotCell(slot: b.slot)
            let fp = ThemePack.active.footprint(type)
            return BuildingView(id: b.id, type: type,
                         level: b.level, cell: CGPoint(x: origin.x, y: origin.y),
                         footprint: CGSize(width: fp.w, height: fp.h),
                         state: b.state,
                         endsAt: c.buildQueue.first { $0.buildingId == b.id }?.endsAt)
        }
        var troops: [Int: [TroopType: Int]] = [:]
        for (tier, dict) in c.troops.byTier {
            var inner: [TroopType: Int] = [:]
            for (t, n) in dict { if let type = TroopType(rawValue: t) { inner[type] = n } }
            troops[tier] = inner
        }
        let buildQueues = c.buildQueue.map { q in
            QueueView(id: q.id, kind: "build", label: "\(q.buildingType.replacingOccurrences(of: "_", with: " ").capitalized) → Lv \(q.targetLevel)",
                      endsAt: q.endsAt, startsAt: q.startsAt, refId: q.buildingId)
        }
        let trainQueues = c.trainQueue.map { q in
            QueueView(id: q.id, kind: "train", label: "\(troopCountLabel(q.troops.values.reduce(0, +))) (Tier \(q.tier))",
                      endsAt: q.endsAt, startsAt: q.startsAt)
        }
        snapshot = CitySnapshot(resources: res, buildings: buildings, troops: troops,
                                power: c.power, buildQueues: buildQueues, trainQueues: trainQueues,
                                research: [], cityId: c.id ?? "",
                                cityName: CitySnapshot.displayCityName(
                                    serverName: c.name,
                                    themeName: ThemePack.active.cityName))
    }

    private func marchView(from m: March) -> MarchView {
        var t: [TroopType: Int] = [:]
        if let troops = m.troops {
            for (_, dict) in troops.byTier {
                for (k, v) in dict { if let type = TroopType(rawValue: k) { t[type] = (t[type] ?? 0) + v } }
            }
        }
        return MarchView(id: m.id, troops: t, tier: m.tier ?? 1, tx: m.targetX, ty: m.targetY,
                         purpose: m.purpose, departsAt: m.departsAt, arrivesAt: m.arrivesAt,
                         status: m.status)
    }

    // MARK: - Server events (WS)

    private func handleServerEvent(_ event: ServerEvent) {
        guard mode == .online else { return }
        switch event.type {
        case "city_delta":
            Task { await refreshOnline() }
        case "march_update", "march_resolved":
            Task { await refreshOnline() }
        case "battle_report":
            Task { await refreshOnline() }
        case "notification":
            struct Notice: Decodable { let text: String }
            if let n: Notice = event.decode() { lastError = n.text }
        case "tile_delta":
            break // map refresh handles it on next poll
        case "error":
            break
        default:
            break
        }
    }

    // MARK: - Intents (online: server decides; offline: local sim)

    /// Build or upgrade at a CELL (Claude A2.7). Offline the sim
    /// places the footprint; online the server still takes a slot,
    /// so the cell maps back to its plot for the API call.
    /// Returns whether the build actually started — callers must not
    /// play success feedback or dismiss on failure (Codex flag,
    /// Dec 10: sheets celebrated builds that never queued).
    @discardableResult
    func build(type: BuildingKey, cell: CGPoint) async -> Bool {
        if mode == .offline {
            let ok = local.build(type: type, cell: cell)
            if ok { recordAction("build_start") }
            if !ok { lastError = "Can't build there right now." }
            refreshLocal()
            return ok
        }
        guard let cityId else { return false }
        guard onlineConfig?.buildings[type.serverKey] != nil else {
            lastError = "This building is not available on this server."
            return false
        }
        isBusy = true; defer { isBusy = false }
        do {
            _ = try await api.build(cityId: cityId, type: type,
                                    slot: DistrictGrid.slotForCell((Double(cell.x), Double(cell.y))),
                                    transactionId: store.lastTransactionId)
            store.lastTransactionId = nil
            await refreshOnline()
            return true
        } catch {
            lastError = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    /// Can this type's footprint be placed at this cell (offline:
    /// DistrictGrid; online: the server decides, so always offered)?
    func canPlace(type: BuildingKey, cell: CGPoint) -> Bool {
        guard mode == .offline else { return true }
        let fp = ThemePack.active.footprint(type)
        let placed = local.state.buildings.map { b -> (x: Double, y: Double, w: Double, h: Double) in
            let bf = ThemePack.active.footprint(BuildingKey(rawValue: b.type) ?? .citadel)
            return (Double(b.cell.x), Double(b.cell.y), Double(bf.w), Double(bf.h))
        }
        return DistrictGrid.canPlace(cell: (Double(cell.x), Double(cell.y)),
                                     footprint: (Double(fp.w), Double(fp.h)), existing: placed)
    }

    func cancelBuild(queueId: String) async {
        if mode == .offline { local.cancelBuild(queueId: queueId); refreshLocal(); return }
        do { try await api.cancelBuild(queueId: queueId); await refreshOnline() }
        catch { lastError = (error as? APIError)?.errorDescription ?? error.localizedDescription }
    }

    /// Speedup: consumes a 15-min inventory speedup. Free speedups are earned
    /// from daily quests and the 7-day welcome track — the game is ad-free.
    func speedup(queueId: String) async {
        if mode == .offline {
            if !local.useSpeedupItem(queueId: queueId) {
                lastError = "No speedups left — earn more from daily quests and the welcome track."
            }
            refreshLocal()
            return
        }
        do {
            guard snapshot?.buildQueues.contains(where: { $0.id == queueId }) == true else {
                lastError = "This server supports speedups for building queues only."
                return
            }
            let available = ["speedup_small", "speedup_15m", "speedup_large"].compactMap { key in
                inventory.first { $0.itemKey == key && $0.qty > 0 }
            }
            guard let item = available.first else {
                lastError = "No server speedups available. Earn them from server quests and welcome rewards."
                return
            }
            try await api.speedup(queueId: queueId, itemKey: item.itemKey,
                                  transactionId: store.lastTransactionId)
            store.lastTransactionId = nil
            await refreshOnline()
        } catch { lastError = (error as? APIError)?.errorDescription ?? error.localizedDescription }
    }

    @discardableResult
    func train(troops: [TroopType: Int], tier: Int) async -> Bool {
        if mode == .offline {
            let ok = local.train(troops: troops, tier: tier)
            if ok { recordAction("train_start") }
            if !ok { lastError = "Can't train those troops yet." }
            refreshLocal()
            return ok
        }
        guard let cityId else { return false }
        do {
            _ = try await api.train(cityId: cityId, troops: troops, tier: tier,
                                    transactionId: store.lastTransactionId)
            store.lastTransactionId = nil
            await refreshOnline()
            return true
        } catch {
            lastError = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    @discardableResult
    func startResearch(key: String) async -> Bool {
        if mode == .offline {
            let ok = local.startResearch(key: key)
            if ok { recordAction("research_start") }
            if !ok { lastError = "Research unavailable." }
            refreshLocal()
            return ok
        }
        lastError = "Research on the server arrives with the phase-1 server build."
        return false
    }

    func launchMarch(troops: [TroopType: Int], tier: Int, node: NodeView,
                     primaryCommanderId: String? = nil, secondaryCommanderId: String? = nil) async {
        if mode == .offline {
            if !local.launchMarch(troops: troops, tier: tier, nodeId: node.id,
                                 primaryCommanderId: primaryCommanderId,
                                 secondaryCommanderId: secondaryCommanderId) {
                lastError = local.currentAP() < ActionPoints.marchCost
                    ? "Out of Action Points — the bar refills on its own. Come back soon!"
                    : "Not enough troops for that march."
            }
            refreshLocal()
            return
        }
        guard let cityId else { return }
        do {
            _ = try await api.launchMarch(originCityId: cityId, troops: troops, tier: tier,
                                          tx: node.x, ty: node.y, purpose: "attack")
            await refreshOnline()
        } catch { lastError = (error as? APIError)?.errorDescription ?? error.localizedDescription }
    }

    func recallMarch(id: String) async {
        if mode == .offline { local.recallMarch(id: id); refreshLocal(); return }
        do { try await api.recallMarch(id); await refreshOnline() }
        catch { lastError = (error as? APIError)?.errorDescription ?? error.localizedDescription }
    }

    func summon(count: Int) async -> [Commander] {
        if mode == .offline {
            let got = local.summon(count: count)
            if !got.isEmpty { recordAction("summon_pull", quantity: got.count) }
            if got.isEmpty, (1...10).contains(count) {
                lastError = "Recruiting costs \(local.summonCostGold * count) gold — earn more from the mint, quests and frost dens."
            }
            refreshLocal()
            return got
        }
        do {
            let res = try await api.summon(count: count, transactionId: store.lastTransactionId)
            store.lastTransactionId = nil
            if let remaining = res.pity { pity = remaining }
            await refreshOnline()
            return res.commanders
        } catch {
            lastError = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return []
        }
    }

    // MARK: - Retention Package A: commander progression (offline only)

    func drillCommander(id: String) async {
        if mode == .offline {
            if !local.drillCommander(id: id) { lastError = "That warden can't train right now." }
            refreshLocal()
            return
        }
        lastError = "Commander training lives in your offline realm for now."
    }

    func upgradeCommanderSkill(id: String, slot: Int) async {
        if mode == .offline {
            if !local.upgradeCommanderSkill(id: id, slot: slot) {
                lastError = "Not enough tomes or gold for that skill yet."
            }
            refreshLocal()
            return
        }
        lastError = "Commander skills live in your offline realm for now."
    }

    func spendTalentPoint(id: String, branch: String) async {
        if mode == .offline {
            if !local.spendTalentPoint(id: id, branch: branch) {
                lastError = "No talent points to spend — wardens earn one per level."
            }
            refreshLocal()
            return
        }
        lastError = "Talents live in your offline realm for now."
    }

    func setCommanderRole(id: String, role: String) async {
        if mode == .offline { _ = local.setCommanderRole(id: id, role: role); refreshLocal(); return }
        lastError = "Commander roles live in your offline realm for now."
    }

    func setMarchCommanders(primaryId: String?, secondaryId: String?) async {
        if mode == .offline {
            if !local.setMarchCommanders(primaryId: primaryId, secondaryId: secondaryId) {
                lastError = "Pick two different wardens to lead the march."
            }
            refreshLocal()
            return
        }
        lastError = "March commanders live in your offline realm for now."
    }

    func claimQuest(id: String) async {
        if mode == .offline {
            if local.claimQuest(id) { recordAction("quest_claim") }
            refreshLocal(); return
        }
        do { try await api.claimQuest(id); await refreshOnline() }
        catch { lastError = (error as? APIError)?.errorDescription ?? error.localizedDescription }
    }

    /// Equip an earned banner (offline realm owns cosmetics;
    /// online keeps the local wall dress — earned, never sold).
    func equipBanner(_ id: String?) {
        if local.equipBanner(id) { refreshLocal() }
    }

    func claimWelcome(day: Int) async {
        if mode == .offline { _ = local.claimWelcome(day: day); refreshLocal(); return }
        do { try await api.claimWelcome(day: day); await refreshOnline() }
        catch { lastError = (error as? APIError)?.errorDescription ?? error.localizedDescription }
    }

    func useItem(itemKey: String, queueId: String?) async {
        if mode == .offline {
            if itemKey.hasPrefix("speedup"), let q = queueId { _ = local.useSpeedupItem(queueId: q) }
            refreshLocal()
            return
        }
        do { try await api.useItem(itemKey: itemKey); await refreshOnline() }
        catch { lastError = (error as? APIError)?.errorDescription ?? error.localizedDescription }
    }

    // MARK: - IAP grants (consumables)

    /// Called by StoreManager after a verified consumable purchase.
    /// Offline: granted locally. Online receipt transmission and durable
    /// fulfillment are not implemented; StoreManager keeps checkout disabled.
    func grantConsumable(_ productId: String, transactionId: String) {
        store.lastTransactionId = transactionId
        if mode == .offline {
            switch productId {
            case StoreManager.speedupBundleID:
                local.addSpeedups(3)
            case StoreManager.summonEpic10ID:
                pendingSummonResults = local.summon(count: 10)
            case StoreManager.wardenBundleID:
                // Warden's Cache: large speedup bundle + 3 guaranteed epic summons.
                local.addSpeedups(8)
                pendingSummonResults = local.summonEpics(count: 3)
            default: break
            }
            refreshLocal()
        }
        // No online grant occurs here. APIClient does not transmit this ID.
        // Do not enable checkout until verified server fulfillment is wired.
    }

    // MARK: - Auth flows

    func loadWorlds() async {
        do { worlds = try await api.worlds(); lastError = nil }
        catch { lastError = (error as? APIError)?.errorDescription ?? error.localizedDescription }
    }

    func joinWorld(_ world: World) async {
        do {
            let res = try await api.joinWorld(world.id)
            goOnline(worldId: world.id, cityId: res.cityId)
        } catch { lastError = (error as? APIError)?.errorDescription ?? error.localizedDescription }
    }

    func tryRestoreSession() async {
        guard api.hasSavedSession, api.isConfigured else { return }
        do {
            try await api.refreshSession()
            if let wid = UserDefaults.standard.object(forKey: "emberfall.worldId") as? Int,
               let cid = UserDefaults.standard.string(forKey: "emberfall.cityId") {
                goOnline(worldId: wid, cityId: cid)
            }
        } catch {
            // Stay offline; the user can sign in again from Settings.
        }
    }

    func dismissAway() { awaySheet = nil }

    /// Collect the offline bank (free, once per banked unit).
    func collectBank() {
        // The bank is an offline-mode system; never act through it
        // while online state is on screen (r4 D5).
        guard mode == .offline else { awaySheet = nil; return }
        let credited = local.collectBank()
        if !credited.isEmpty {
            analytics.recordBankCollect()
            saveAnalytics()
            recordAction("bank_collect")
        }
        awaySheet = nil
        refreshLocal()
        // Chip truth: no pending bank, no receipt, no chip —
        // even if a stale receipt survived the drain.
        if pendingBank.isEmpty { bankReceipt = nil }
    }

    func sceneChanged(_ phase: ScenePhase) {
        if phase == .background {
            wasBackgrounded = true
            saveAnalytics(force: true)
            // Mode gate (r4 D5): the local sim/bank must not run
            // underneath online mode.
            if mode == .offline { local.suspend() }
        } else if phase == .active, wasBackgrounded {
            wasBackgrounded = false
            lastIdleSample = Date()
            previousIdleKinds = nil
            if mode == .offline {
                let receipt = local.resume()
                if let receipt {
                    analytics.recordReturn(awaySeconds: receipt.awaySeconds,
                                           capped: receipt.capped,
                                           countsAsSession: true)
                    saveAnalytics()
                    // A real return starts a fresh first-action sample.
                    if receipt.awaySeconds >= OfflineBank.thresholdSeconds {
                        firstActionRecorded = false
                        foregroundSeconds = 0
                    }
                    awaySheet = AwayGainsBox(id: UUID(), receipt: receipt)
                }
                refreshLocal()
            } else {
                // Online: refresh server state only — refreshLocal
                // would replace the shared snapshot with local data.
                Task { await refreshOnline() }
            }
        }
    }
    func clearError() { lastError = nil }

    func completeOnboarding() {
        local.skipOnboarding()
        onboardingDone = true
    }

    func replayTutorial() {
        local.resetOnboarding()
        onboardingDone = false
    }
}

// MARK: - Sign in with Apple coordinator

final class AppleSignInCoordinator: NSObject, ASAuthorizationControllerDelegate {
    var onToken: ((String) -> Void)?
    var onError: ((String) -> Void)?

    func start() {
        let provider = ASAuthorizationAppleIDProvider()
        let request = provider.createRequest()
        request.requestedScopes = []
        let controller = ASAuthorizationController(authorizationRequests: [request])
        controller.delegate = self
        controller.performRequests()
    }

    func authorizationController(controller: ASAuthorizationController,
                                 didCompleteWithAuthorization authorization: ASAuthorization) {
        guard let cred = authorization.credential as? ASAuthorizationAppleIDCredential,
              let data = cred.identityToken,
              let token = String(data: data, encoding: .utf8) else {
            onError?("Couldn't read the Apple identity token.")
            return
        }
        onToken?(token)
    }

    func authorizationController(controller: ASAuthorizationController,
                                 didCompleteWithError error: Error) {
        onError?("Apple sign-in failed: \(error.localizedDescription)")
    }
}

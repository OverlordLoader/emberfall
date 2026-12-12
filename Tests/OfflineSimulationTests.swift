import Foundation
import CoreGraphics

// Executes production LocalSim, Models and ThemePack; no copied game logic.
@main
struct OfflineSimulationTests {
    @MainActor static func main() throws {
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".ai/tmp/offline-tests/saves")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var now = ISO8601.parse("2026-12-07T12:00:00Z")!
        var checks = 0
        func expect(_ value: Bool, _ message: String) {
            precondition(value, "FAIL: \(message)")
            checks += 1
            print("PASS: \(message)")
        }
        func fixture(_ change: (inout LocalSim.State) -> Void = { _ in }) throws -> (LocalSim, URL) {
            var state = LocalSim.freshState(now: now)
            for kind in ResourceKind.allCases {
                state.resources[kind.rawValue]?.amount = 50_000
                state.resources[kind.rawValue]?.cap = 100_000
                state.resources[kind.rawValue]?.ratePerSec = 0
            }
            change(&state)
            let url = root.appendingPathComponent(UUID().uuidString + ".json")
            try EmberJSON.encoder.encode(state).write(to: url)
            return (LocalSim(saveURL: url, startTimer: false, clock: { now }), url)
        }
        func queue(_ id: String, kind: String = "train", seconds: Double = 3600) -> LocalSim.QueueRec {
            LocalSim.QueueRec(id: id, kind: kind, refId: kind == "research" ? "harvest" : "",
                              label: id, extra: kind == "research" ? "harvest" : "1:infantry=10",
                              startsAt: now, endsAt: now.addingTimeInterval(seconds))
        }

        let (speed, _) = try fixture { $0.trainQueues = [queue("long")] }
        let end = speed.state.trainQueues[0].endsAt
        expect(speed.useSpeedupItem(queueId: "long"), "15-minute item applies")
        expect(speed.state.trainQueues[0].endsAt == end.addingTimeInterval(-900), "15 minutes subtracts exactly 900 seconds")
        expect(speed.state.inventory["speedup_15m"] == 1, "successful speedup consumes one item")
        expect(!speed.useSpeedupItem(queueId: "missing"), "missing queue rejected")
        expect(speed.state.inventory["speedup_15m"] == 1, "failed speedup preserves inventory")
        expect(!speed.speedup(queueId: "long", minutes: -1), "negative speedup rejected")

        let (research, _) = try fixture { $0.researchQueue = queue("harvest", kind: "research", seconds: 600) }
        expect(research.useSpeedupItem(queueId: "harvest"), "research accepts earned speedup")
        expect(research.state.researchQueue == nil && research.state.research.contains("harvest"), "research completes once")
        let foodBase = research.config.production.baseRatePerSec["food"]!
        expect(abs(research.state.resources["food"]!.ratePerSec - foodBase * 1.15) < 0.0001, "harvest updates production immediately")
        expect(!research.useSpeedupItem(queueId: "harvest"), "completed research cannot consume another item")

        let (training, trainingURL) = try fixture()
        let before = training.state.troops["1"]!["infantry"]!
        expect(training.train(troops: [.infantry: 10], tier: 1), "train 10 accepted")
        now = training.state.trainQueues[0].endsAt.addingTimeInterval(1)
        var publishes = 0
        training.onTick = { publishes += 1 }
        training.tick()
        expect(training.state.troops["1"]!["infantry"] == before + 10, "completed batch adds exactly 10 troops")
        expect(training.state.quests.first { $0.id == "train" }?.progress == 10, "Train 10 counts units")
        expect(publishes == 1, "timer completion publishes one refreshed state")
        let inventoryBefore = training.state.inventory["speedup_15m"]!
        expect(training.claimQuest("train"), "completed training quest is claimable")
        expect(training.state.inventory["speedup_15m"] == inventoryBefore + 1, "daily reward includes promised speedup")
        expect(!training.claimQuest("train"), "quest reward cannot be claimed twice")
        let reopened = LocalSim(saveURL: trainingURL, startTimer: false, clock: { now })
        expect(reopened.state.troops["1"]!["infantry"] == before + 10, "trained troops survive relaunch without duplication")
        expect(reopened.state.quests.first { $0.id == "train" }?.claimed == true, "quest claim survives relaunch")
        expect(!training.train(troops: [.infantry: -5, .cavalry: 10], tier: 1), "negative troop input rejected")
        expect(!training.train(troops: [.infantry: 5], tier: 0), "invalid tier rejected")
        expect(!training.train(troops: [.infantry: 501], tier: 1), "oversized training rejected")

        let (building, buildingURL) = try fixture()
        expect(building.build(type: .farm, cell: CGPoint(x: 56, y: 56)), "first new building is instant")
        expect(building.state.buildings.first { $0.type == "farm" }?.level == 1, "first farm completes")
        // MAP-SPEC §2: producers are duplicable — a second farm on a
        // free footprint is a new building, and its level adds to production.
        expect(building.build(type: .farm, cell: CGPoint(x: 58, y: 56)), "second farm on a free footprint is allowed")
        expect(building.state.buildings.filter { $0.type == "farm" }.count == 2, "two farms exist")
        now = building.state.buildQueues[0].endsAt.addingTimeInterval(1)
        building.tick()
        expect(building.state.buildings.filter { $0.type == "farm" && $0.level == 1 }.count == 2,
               "second farm completes at Lv 1")
        let foodBase2 = building.config.production.baseRatePerSec["food"]!
        let perLevel = building.config.production.ratePerLevel
        expect(abs(building.state.resources["food"]!.ratePerSec - foodBase2 * (1 + perLevel * 2)) < 0.0001,
               "two Lv 1 farms produce twice the per-level rate")
        // Unique structures stay one-off (citadel is in the fresh realm).
        expect(!building.build(type: .citadel, cell: CGPoint(x: 66, y: 56)), "second citadel rejected: unique structure")
        expect(!building.build(type: .quarry, cell: CGPoint(x: 56, y: 56)), "occupied footprint cannot change building type")
        expect(!building.build(type: .lumber, cell: CGPoint(x: 72, y: 72)), "out-of-district cell rejected")
        expect(building.build(type: .farm, cell: CGPoint(x: 56, y: 56)), "existing farm can upgrade")
        expect(!building.build(type: .farm, cell: CGPoint(x: 56, y: 56)), "duplicate concurrent upgrade rejected")
        let reloadBuilding = LocalSim(saveURL: buildingURL, startTimer: false, clock: { now })
        expect(reloadBuilding.state.buildQueues.count == 1, "active queue survives relaunch")
        let (discount, _) = try fixture { $0.research = ["masonry"] }
        let wood = discount.state.resources["wood"]!.amount
        expect(discount.build(type: .citadel, cell: CGPoint(x: 62, y: 62)), "citadel upgrade uses a queue")
        discount.cancelBuild(queueId: discount.state.buildQueues[0].id)
        expect(discount.state.resources["wood"]!.amount == wood, "cancel refunds actual discounted spend")

        let (away, _) = try fixture {
            $0.resources["wood"]?.amount = 100
            $0.resources["wood"]?.ratePerSec = 2
            $0.resources["wood"]?.updatedAt = now.addingTimeInterval(-600)
        }
        expect(away.startupGains.first { $0.0 == .wood }?.1 == 1200, "startup records gains before catch-up consumes them")
        expect(away.state.resources["wood"]?.amount == 1300, "away resources credited exactly once")
        away.tick()
        expect(away.state.resources["wood"]?.amount == 1300, "same-time tick does not double-credit")

        let (migratedResearch, _) = try fixture { $0.research = ["harvest"] }
        expect(abs(migratedResearch.state.resources["food"]!.ratePerSec - foodBase * 1.15) < 0.0001, "old completed research receives corrected production rate")
        let (invalidLegacy, _) = try fixture {
            var invalid = queue("old-negative", seconds: -1)
            invalid.extra = "1:infantry=-5,unknown=10"
            $0.trainQueues = [invalid]
        }
        expect(invalidLegacy.state.troops["1"]?["infantry"] == LocalSim.freshState(now: now).troops["1"]?["infantry"], "legacy negative troop queue cannot remove soldiers")

        let (midnight, _) = try fixture {
            $0.questDay = "1900-01-01"
            $0.trainQueues = [queue("due", seconds: -1)]
        }
        expect(midnight.state.quests.first { $0.id == "train" }?.progress == 10, "day reset preserves newly completed training progress")

        let (march, _) = try fixture()
        let node = march.state.nodes[0]
        expect(!march.launchMarch(troops: [:], tier: 1, nodeId: node.id), "empty march rejected")
        let troopsBefore = march.state.troops["1"]!["infantry"]!
        expect(march.launchMarch(troops: [.infantry: 5], tier: 1, nodeId: node.id), "valid march accepted")
        expect(!march.launchMarch(troops: [.infantry: 5], tier: 1, nodeId: node.id), "duplicate attack on same node rejected")
        march.recallMarch(id: march.state.marches[0].id)
        expect(march.state.troops["1"]!["infantry"] == troopsBefore, "recall restores exactly dispatched troops")
        expect(march.launchMarch(troops: [.infantry: 5], tier: 1, nodeId: node.id), "node available after recall")
        now = march.state.marches[0].arrivesAt.addingTimeInterval(1000)
        march.tick()
        expect(march.state.reports.count == 1, "away battle resolves once")
        expect(march.state.marches.isEmpty, "elapsed return removed during catch-up")
        march.tick()
        expect(march.state.reports.count == 1, "later tick does not repeat battle")

        let (welcome, welcomeURL) = try fixture()
        expect(welcome.claimWelcome(day: 1), "welcome day one claim")
        expect(!welcome.claimWelcome(day: 1), "welcome reward is once only")
        expect(!welcome.claimWelcome(day: 2), "future welcome day locked")
        now = now.addingTimeInterval(10 * 86400)
        let welcomeReload = LocalSim(saveURL: welcomeURL, startTimer: false, clock: { now })
        expect(welcomeReload.claimWelcome(day: 2), "missed welcome rewards do not expire")

        let (pity, _) = try fixture { $0.pity = 1 }
        expect(pity.summon(count: 1).first?.rarity == "epic", "visible pity guarantees epic")
        expect(pity.summon(count: -1).isEmpty, "invalid summon count rejected")

        // Start from the actual shipped economy and wait for resources between
        // builds. This catches storage caps that make higher tiers impossible.
        let progressionURL = root.appendingPathComponent(UUID().uuidString + ".json")
        let progression = LocalSim(saveURL: progressionURL, startTimer: false, clock: { now })
        let order: [BuildingKey] = [.farm, .lumber, .quarry, .goldmint, .barracks, .academy, .walls, .citadel]
        // Spread cells (same composition as the acceptance seed):
        // citadel on its 3x3 centre, producers ringing it.
        let cells: [BuildingKey: CGPoint] = [
            .farm: CGPoint(x: 58, y: 58), .lumber: CGPoint(x: 68, y: 58),
            .quarry: CGPoint(x: 58, y: 66), .goldmint: CGPoint(x: 68, y: 66),
            .barracks: CGPoint(x: 60, y: 68), .academy: CGPoint(x: 66, y: 68),
            .walls: CGPoint(x: 70, y: 60), .citadel: CGPoint(x: 62, y: 62),
        ]
        for level in 1...5 {
            for type in order {
                if type == .citadel && level == 1 { continue }
                now = now.addingTimeInterval(14 * 86400)
                progression.tick()
                expect(progression.build(type: type, cell: cells[type]!), "shipped economy reaches \(type.rawValue) level \(level)")
                now = now.addingTimeInterval(86400)
                progression.tick()
            }
        }
        expect(progression.state.buildings.allSatisfy { $0.level == 5 }, "all eight buildings reach max level with earned resources")
        now = now.addingTimeInterval(14 * 86400)
        progression.tick()
        expect(progression.startResearch(key: "tier2_arms"), "tier two research reachable")
        now = now.addingTimeInterval(14 * 86400)
        progression.tick()
        expect(progression.startResearch(key: "inferno_arms"), "tier three research reachable")
        now = now.addingTimeInterval(86400)
        progression.tick()
        expect(progression.maxTier() == 3, "tier three troops unlock through normal progression")

        // Return timing: survivors cannot be dispatched again while still away.
        let (returning, returningURL) = try fixture { $0.troops["1"] = ["infantry": 100] }
        expect(returning.launchMarch(troops: [.infantry: 100], tier: 1, nodeId: returning.state.nodes[0].id), "strong march launches")
        now = returning.state.marches[0].arrivesAt
        returning.tick()
        let pending = returning.state.marches[0].pendingReturn!["infantry"]!
        expect(pending > 0 && returning.state.troops["1"]?["infantry"] == 0, "survivors withheld during return")
        let returnReload = LocalSim(saveURL: returningURL, startTimer: false, clock: { now })
        expect(returnReload.state.troops["1"]?["infantry"] == 0, "relaunch does not prematurely return troops")
        now = returnReload.state.marches[0].returnsAt!
        returnReload.tick()
        expect(returnReload.state.troops["1"]?["infantry"] == pending, "survivors credited on return")
        returnReload.tick()
        expect(returnReload.state.troops["1"]?["infantry"] == pending, "survivors credited exactly once")
        let (legacy, _) = try fixture {
            $0.marches = [.init(id: "old", troops: ["infantry": 5], tier: 1, nodeId: $0.nodes[0].id,
                                departsAt: now.addingTimeInterval(-120), arrivesAt: now.addingTimeInterval(-60),
                                returning: true, returnsAt: now.addingTimeInterval(-1))]
        }
        expect(legacy.state.troops["1"]?["infantry"] == LocalSim.freshState(now: now).troops["1"]?["infantry"], "legacy already-returned troops are not duplicated")

        let (chronology, _) = try fixture {
            $0.resources["food"] = .init(amount: 0, ratePerSec: 1, cap: 100_000, updatedAt: now)
            $0.buildings.append(.init(id: "timed-farm", type: "farm", level: 0, cell: CGPoint(x: 56, y: 56), state: "building"))
            $0.buildQueues = [.init(id: "farm-due", kind: "build", refId: "timed-farm", label: "Farm", extra: "farm:1",
                                    startsAt: now, endsAt: now.addingTimeInterval(600))]
        }
        now = now.addingTimeInterval(1200)
        chronology.tick()
        let boostedRate = chronology.state.resources["food"]!.ratePerSec
        expect(abs(chronology.state.resources["food"]!.amount - (600 + 600 * boostedRate)) < 0.001, "away production uses exact building completion time")
        chronology.suspend()
        let balance = chronology.state.resources["food"]!.amount
        now = now.addingTimeInterval(60)
        let resumed = chronology.resume()
        expect(resumed == nil, "short background resume accrues directly, no bank receipt")
        expect(abs(chronology.state.resources["food"]!.amount - balance - 60 * boostedRate) < 0.001, "resume credits gains once")

        func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
            try EmberJSON.decoder.decode(type, from: Data(json.utf8))
        }
        for key in ["worlds", "marches", "reports", "commanders", "quests", "track", "items"] {
            expect(try decode(ServerList<Int>.self, "{\"\(key)\":null}").values.isEmpty, "null \(key) envelope decodes")
            expect(try decode(ServerList<Int>.self, "{\"\(key)\":[1]}").values == [1], "\(key) envelope unwraps")
        }
        expect((try? decode(ServerList<Int>.self, "{\"unexpected\":[]}")) == nil, "malformed envelope is an error, not a false empty state")
        let cityWire = #"{"city":{"id":"city-1","name":"Realm","power":120,"x":140,"y":91},"resources":{"amounts":{"wood":123},"rates":{"wood":0.5},"caps":{"wood":5000}},"buildings":[{"id":"hall","type":"town_hall","level":1,"slot":27,"state":"active"}],"troops":{"infantry":10},"build_queue":[{"id":"bq","building_id":"hall","building_type":"town_hall","target_level":2,"starts_at":"2026-12-07T12:00:00Z","ends_at":"2026-12-07T12:02:00.125Z"}],"train_queue":null}"#
        let onlineCity = try decode(ServerCity.self, cityWire).detail(receivedAt: now)
        expect(onlineCity.resources["wood"]?.amount == 123 && onlineCity.resources["wood"]?.ratePerSec == 0.5, "server nested resources retain authoritative amounts and rates")
        expect(onlineCity.buildQueue.count == 1 && onlineCity.trainQueue.isEmpty, "server queues and null queue decode")
        expect(onlineCity.x == 140 && onlineCity.y == 91 && onlineCity.troops.count(tier: 1, type: .infantry) == 10, "server city coordinates and flat troop counts decode")
        expect(BuildingKey.fromServer("town_hall") == .citadel && BuildingKey.goldmint.serverKey == "gold_mine", "building aliases match Go server")
        expect(BuildingKey.fromServer("watchtower") == .watchtower && BuildingKey.fromServer("unknown") == nil, "watchtower is distinct from offline academy")
        let quest = try decode(ServerQuest.self, #"{"key":"train","description":"Train troops","progress":10,"target":10,"reward":{"gold":50},"claimed":false}"#).view
        expect(quest.id == "train" && quest.progress == 10 && quest.reward["gold"] == 50, "server quest identity and rewards retained")
        let welcomeWire = try decode(ServerWelcomeDay.self, #"{"day":2,"reward":{"food":100},"reward_items":{"summon_ticket":1},"claimed":false}"#)
        expect(welcomeWire.view(nextDay: 2).available && !welcomeWire.view(nextDay: 1).available, "server welcome uses next unclaimed reward")
        expect(welcomeWire.view(nextDay: 2).reward["summon_ticket"] == 1, "welcome item rewards remain visible")
        let item = try decode(ServerInventoryItem.self, #"{"key":"speedup_small","qty":2,"kind":"speedup","data":{}}"#).view
        expect(item.itemKey == "speedup_small" && item.name == "5-min Speedup", "server small speedup is five minutes, not offline fifteen")
        expect(try decode(ServerInventoryItem.self, #"{"key":"speedup_15m","qty":1}"#).view.name == "15-min Speedup", "server catalog also supports explicit fifteen-minute items")
        let report = try decode(ServerBattleReport.self, #"{"id":"report-1","created_at":"2026-12-07T12:00:00Z","summary":{"type":"node_attack","won":false,"node":{"x":2,"y":3,"kind":"wood"}}}"#).view
        expect(report.outcome == "defeat" && report.attackerLosses == nil, "report displays server result without fabricated losses")
        let map = try decode(ServerMap.self, #"{"tiles":[{"x":140,"y":90,"terrain":"forest","node_kind":"wood","node_amount":120}],"cities":[{"city_id":"city-1","name":"Realm","x":140,"y":91}],"marches":[{"march_id":"public","x":1,"y":2,"progress":0.5}]}"#).view
        expect(map.cities[0].id == "city-1" && map.tiles[0].nodeKind == "wood" && map.marches.isEmpty, "map keeps coordinates and separates public march markers")
        let summon = try decode(ServerSummon.self, #"{"results":[{"key":"warden","name":"Warden","rarity":"epic"}]}"#).view
        expect(summon.commanders[0].key == "Warden" && summon.pity == nil, "summon reveal does not invent online pity")
        let config = try decode(ServerGameConfig.self, #"{"buildings":{"farm":{"max_level":25,"base_wood":100,"base_stone":60,"base_food":0,"base_gold":20,"base_seconds":60,"cost_growth":1.45,"time_growth":1.5}}}"#)
        expect(config.buildings["farm"]?.displayedCost(level: 2)?.wood == 145, "online costs follow server growth curve")
        expect(config.buildings["farm"]?.displayedCost(level: 26) == nil, "online max level enforced")
        expect(KingdomServerURL.base("https://kingdom.example.com:8443/game/v1/")?.absoluteString == "https://kingdom.example.com:8443/game/v1", "HTTPS server port and base path preserved")
        expect(KingdomServerURL.base("http://kingdom.example.com") == nil && KingdomServerURL.base("https://user:password@kingdom.example.com") == nil, "insecure and credential-bearing endpoints rejected")
        let socketURL = KingdomServerURL.websocket("kingdom.example.com:8443/game", token: "fixture token")!
        expect(socketURL.scheme == "wss" && socketURL.port == 8443 && socketURL.path == "/game/v1/ws", "WebSocket shares REST endpoint path and port")
        struct Notice: Decodable { let text: String }
        let event = ServerEvent.parse(Data(#"{"type":"notification","kind":"reward","text":"Granted"}"#.utf8))!
        expect(event.decode(Notice.self)?.text == "Granted", "inline WebSocket payload is retained")
        expect(ServerEvent.parse(Data("{}".utf8)) == nil, "untyped WebSocket frames ignored")

        // Retention Package A (MATCH 1): exactly one queue of each kind.
        let (queues, _) = try fixture()
        expect(queues.idleQueueNudges().count == 3, "fresh realm nudges all three idle queues")
        expect(queues.build(type: .lumber, cell: CGPoint(x: 58, y: 56)), "second building is instant")
        expect(queues.build(type: .quarry, cell: CGPoint(x: 60, y: 56)), "third building queues")
        expect(!queues.build(type: .farm, cell: CGPoint(x: 62, y: 56)), "second concurrent build rejected: one building queue")
        expect(queues.train(troops: [.infantry: 10], tier: 1), "first training queues")
        expect(!queues.train(troops: [.archers: 10], tier: 1), "second concurrent training rejected: one troop queue per Barracks")
        expect(queues.startResearch(key: "harvest"), "research starts")
        expect(queues.idleQueueNudges().isEmpty, "busy queues produce no nudge")
        expect(!queues.startResearch(key: "iron_tools"), "second concurrent research rejected: one research queue")

        // Retention Package A (MATCH 2): commander depth math.
        expect(CommanderProgression.levelCap(stars: 1) == 10, "one star caps at level 10")
        expect(CommanderProgression.levelCap(stars: 3) == 30, "three stars cap at level 30")
        expect(CommanderProgression.levelCap(stars: 5) == 50, "five stars cap at level 50")
        expect(CommanderProgression.levelCap(stars: 6) == 60, "six stars cap at level 60, the hard cap")
        expect(CommanderProgression.levelCap(stars: 9) == 60, "stars beyond six never raise the cap past 60")
        expect(CommanderProgression.xpForLevel(1) == 100 && CommanderProgression.xpForLevel(5) == 500, "XP curve is 100 per level")
        let (cmds, _) = try fixture {
            $0.commanders = [Commander(id: "cmd-1", key: "Bram", level: 1, xp: 0, stars: 1,
                                       rarity: CommanderRarity.common.rawValue)]
            $0.inventory[CommanderProgression.materialKey(for: "Bram")] = 30
        }
        expect(cmds.grantCommanderXP(id: "cmd-1", amount: 250), "XP grant accepted")
        let bram = cmds.state.commanders[0]
        expect(bram.level == 2 && bram.xp == 150, "250 XP buys level 2 with 150 left over")
        expect(bram.talentPoints == 1, "one talent point per level gained")
        expect(cmds.spendTalentPoint(id: "cmd-1", branch: "might"), "talent point spends")
        expect(cmds.state.commanders[0].talents["might"] == 1 && cmds.state.commanders[0].talentPoints == 0, "talent recorded and point consumed")
        expect(!cmds.spendTalentPoint(id: "cmd-1", branch: "might"), "talent spend without points rejected")
        expect(!cmds.spendTalentPoint(id: "cmd-1", branch: "nope"), "unknown talent branch rejected")
        expect(cmds.grantCommanderXP(id: "cmd-1", amount: 100_000), "large XP grant accepted")
        expect(cmds.state.commanders[0].level == 10, "level stops at the one-star cap of 10")
        expect(!cmds.drillCommander(id: "cmd-1"), "drill at the star cap rejected")
        expect(cmds.setCommanderRole(id: "cmd-1", role: "wilds"), "role change accepted")
        expect(cmds.state.commanders[0].role == "wilds", "wilds role recorded")
        expect(!cmds.setCommanderRole(id: "cmd-1", role: "nope"), "unknown role rejected")
        expect(cmds.setMarchCommanders(primaryId: "cmd-1", secondaryId: nil), "primary assignment accepted")
        expect(!cmds.setMarchCommanders(primaryId: "cmd-1", secondaryId: "cmd-1"), "same commander cannot lead both slots")
        expect(!cmds.setMarchCommanders(primaryId: "ghost", secondaryId: nil), "unknown commander rejected")
        // Skill upgrades spend commander-specific tomes + gold.
        let matKey = CommanderProgression.materialKey(for: "Bram")
        expect(matKey == "tome_bram", "material key is the commander slug")
        expect(cmds.upgradeCommanderSkill(id: "cmd-1", slot: 0), "skill upgrade spends tomes")
        expect(cmds.state.commanders[0].skills[0] == 2, "first skill rises to level 2")
        expect(cmds.state.inventory[matKey] == 20, "skill upgrade costs 10 tomes at level 2")
        expect(!cmds.upgradeCommanderSkill(id: "cmd-1", slot: 9), "skill slot out of range rejected")

        // Drill: repeatable XP for food, still capped by stars.
        let (drill, _) = try fixture {
            $0.commanders = [Commander(id: "cmd-2", key: "Sella", level: 1, xp: 0, stars: 1,
                                       rarity: CommanderRarity.common.rawValue)]
        }
        let foodBefore = drill.state.resources["food"]!.amount
        expect(drill.drillCommander(id: "cmd-2"), "drill accepted")
        expect(drill.state.commanders[0].xp == 50, "drill grants 50 XP")
        expect(drill.state.resources["food"]!.amount == foodBefore - 100, "drill costs 100 food")

        // Retention Package A (MATCH 3): counter triangle + tier gating.
        expect(TroopCounters.multiplier(attacker: .infantry, defender: .cavalry) == 1.25, "infantry counter cavalry")
        expect(TroopCounters.multiplier(attacker: .cavalry, defender: .archers) == 1.25, "cavalry counter archers")
        expect(TroopCounters.multiplier(attacker: .archers, defender: .infantry) == 1.25, "archers counter infantry")
        expect(TroopCounters.multiplier(attacker: .siege, defender: .infantry) == 1.25, "siege bombards infantry")
        expect(TroopCounters.multiplier(attacker: .infantry, defender: .archers) == 0.8, "infantry weak into archers")
        expect(TroopCounters.multiplier(attacker: .siege, defender: .cavalry) == 0.8, "cavalry runs siege down")
        expect(TroopCounters.multiplier(attacker: .infantry, defender: .infantry) == 1.0, "mirror match is even")
        expect(TroopCounters.weakAgainst(.cavalry) == .infantry, "bring infantry against cavalry")
        expect(TroopCounters.strongAgainst(.cavalry) == .archers, "cavalry beats archers")
        expect(TroopCounters.strongAgainst(.infantry) == .cavalry, "infantry beats cavalry")
        expect(TroopCounters.weakAgainst(.infantry) == .archers, "infantry loses to archers")
        expect(TroopCounters.dominantType(nodeLevel: 1) == .infantry && TroopCounters.dominantType(nodeLevel: 2) == .cavalry
               && TroopCounters.dominantType(nodeLevel: 5) == .infantry, "node dominant type cycles every four levels")
        // The counter decides a close fight: 10 archers beat a level-1 den
        // (1.25x vs its infantry garrison) where 10 infantry lose.
        let (counterWin, _) = try fixture { $0.troops["1"] = ["archers": 10] }
        let node1 = counterWin.state.nodes.first { $0.level == 1 }!
        expect(counterWin.launchMarch(troops: [.archers: 10], tier: 1, nodeId: node1.id), "archer march launches")
        now = counterWin.state.marches[0].arrivesAt.addingTimeInterval(10)
        counterWin.tick()
        expect(counterWin.state.reports[0].outcome == "victory", "counter troops win the close fight")
        let (counterLose, _) = try fixture { $0.troops["1"] = ["infantry": 10] }
        let node1b = counterLose.state.nodes.first { $0.level == 1 }!
        expect(counterLose.launchMarch(troops: [.infantry: 10], tier: 1, nodeId: node1b.id), "infantry march launches")
        now = counterLose.state.marches[0].arrivesAt.addingTimeInterval(10)
        counterLose.tick()
        expect(counterLose.state.reports[0].outcome == "defeat", "even troops lose the same fight")
        // Tier gating: Academy level first, research second.
        let (gating, _) = try fixture { $0.research = ["tier2_arms", "inferno_arms"] }
        expect(gating.maxTier() == 1, "research alone does not unlock tier 2 without the Academy")
        expect(gating.tierLockReason(tier: 2) == "Needs Academy Lv 3 (now Lv 0)", "tier 2 lock names the Academy level")
        expect(!gating.train(troops: [.infantry: 5], tier: 2), "tier 2 training rejected below Academy 3")
        let (gating3, _) = try fixture {
            $0.research = ["tier2_arms", "inferno_arms"]
            $0.buildings.append(LocalSim.BuildingRec(id: "acc", type: "academy", level: 3, cell: CGPoint(x: 66, y: 56), state: "active"))
        }
        expect(gating3.maxTier() == 2, "Academy 3 plus research unlocks tier 2")
        expect(gating3.tierLockReason(tier: 3)?.contains("Academy Lv 5") == true, "tier 3 lock names Academy 5")
        let (gating5, _) = try fixture {
            $0.research = ["tier2_arms", "inferno_arms"]
            $0.buildings.append(LocalSim.BuildingRec(id: "acc", type: "academy", level: 5, cell: CGPoint(x: 66, y: 56), state: "active"))
        }
        expect(gating5.maxTier() == 3, "Academy 5 plus research unlocks tier 3")

        // Commanders earn victory XP when they lead a march.
        let (led, _) = try fixture {
            $0.troops["1"] = ["infantry": 100]
            $0.commanders = [Commander(id: "cmd-3", key: "Mira", level: 1, xp: 0, stars: 1,
                                       rarity: CommanderRarity.common.rawValue),
                             Commander(id: "cmd-4", key: "Odo", level: 1, xp: 0, stars: 1,
                                       rarity: CommanderRarity.common.rawValue)]
            $0.marchPrimaryId = "cmd-3"
            $0.marchSecondaryId = "cmd-4"
        }
        let ledNode = led.state.nodes.first { $0.level == 1 }!
        expect(led.launchMarch(troops: [.infantry: 100], tier: 1, nodeId: ledNode.id), "commander-led march launches")
        now = led.state.marches[0].arrivesAt.addingTimeInterval(10)
        led.tick()
        expect(led.state.reports[0].outcome == "victory", "overwhelming march wins")
        let ledPrimary = led.state.commanders.first { $0.id == "cmd-3" }!
        expect(ledPrimary.level == 2 && ledPrimary.xp == 0 && ledPrimary.talentPoints == 1, "primary earns 100 XP: level 2 plus one talent point")
        expect(led.state.commanders.first { $0.id == "cmd-4" }?.xp == 50, "secondary earns 50 XP for the victory")

        // Retention Package A (MATCH 4): Action Points.
        expect(ActionPoints.cap == 100 && ActionPoints.marchCost == 10, "AP cap 100, march costs 10")
        expect(ActionPoints.regenerated(current: 90, elapsed: 600) == 92, "one AP every five minutes")
        expect(ActionPoints.regenerated(current: 99, elapsed: 3600) == 100, "regen never exceeds the cap")
        expect(ActionPoints.regenerated(current: 50, elapsed: -60) == 50, "negative elapsed time regens nothing")
        expect(ActionPoints.secondsUntilFull(current: 100) == 0, "full bar needs no wait")
        expect(ActionPoints.secondsUntilFull(current: 98) == 600, "two missing AP take ten minutes")
        let (ap, _) = try fixture()
        expect(ap.currentAP() == 100, "fresh realm starts with a full AP bar")
        let apNode = ap.state.nodes[0]
        expect(ap.launchMarch(troops: [.infantry: 5], tier: 1, nodeId: apNode.id), "march launches on a full bar")
        expect(ap.currentAP() == 90, "march spends exactly 10 AP")
        let (apLow, _) = try fixture {
            $0.actionPoints = 5
            $0.apUpdatedAt = now
        }
        expect(!apLow.launchMarch(troops: [.infantry: 5], tier: 1, nodeId: apLow.state.nodes[0].id), "march rejected below 10 AP")
        expect(apLow.state.marches.isEmpty, "rejected march leaves no march behind")
        // Regen is exact across a relaunch: 90 AP + 10 minutes away = 92.
        let (apRegen, apRegenURL) = try fixture {
            $0.actionPoints = 90
            $0.apUpdatedAt = now.addingTimeInterval(-600)
        }
        expect(apRegen.currentAP() == 92, "ten minutes away regens two AP")
        now = now.addingTimeInterval(3600)
        let apReload = LocalSim(saveURL: apRegenURL, startTimer: false, clock: { now })
        expect(apReload.currentAP() == 100, "an hour away refills the bar to the cap")

        // Landscape foundation (JOB ZERO): daily login streak + next unlock.
        let today = LocalSim.dayString(now)
        let yesterday = LocalSim.dayString(now.addingTimeInterval(-86400))
        let (streak, _) = try fixture()
        streak.recordLoginDay()
        expect(streak.state.streakDays == 1, "first login starts a 1-day streak")
        expect(streak.state.lastLoginDay == today, "login day is recorded")
        streak.recordLoginDay()
        expect(streak.state.streakDays == 1, "a second login the same day does not grow the streak")
        now = now.addingTimeInterval(86400)
        streak.recordLoginDay()
        expect(streak.state.streakDays == 2, "logging in the next day grows the streak")
        now = now.addingTimeInterval(3 * 86400)
        streak.recordLoginDay()
        expect(streak.state.streakDays == 1, "a missed day restarts the streak at 1")
        expect(LoginStreak.next(current: 5, lastLoginDay: nil, today: today, yesterday: yesterday) == 1, "streak math: no last login starts at 1")
        expect(LoginStreak.next(current: 5, lastLoginDay: today, today: today, yesterday: yesterday) == 5, "streak math: same day is unchanged")
        expect(LoginStreak.next(current: 5, lastLoginDay: yesterday, today: today, yesterday: yesterday) == 6, "streak math: yesterday grows by one")
        let (unlockFresh, _) = try fixture()
        expect(unlockFresh.nextUnlock().title == "Blazing troops", "fresh realm's next unlock is Blazing troops")
        let (unlockT2, _) = try fixture {
            $0.buildings.append(LocalSim.BuildingRec(id: "academy-0", type: "academy", level: 3, cell: CGPoint(x: 66, y: 56), state: "active"))
            $0.research = ["tier2_arms"]
        }
        expect(unlockT2.nextUnlock().title == "Inferno troops", "Academy 3 + Tier-2 Arms leaves Inferno troops next")
        expect(unlockT2.nextUnlock().detail.contains("now Lv 3"), "next unlock names the current Academy level")
        let (unlockAll, _) = try fixture {
            $0.buildings.append(LocalSim.BuildingRec(id: "academy-0", type: "academy", level: 5, cell: CGPoint(x: 66, y: 56), state: "active"))
            $0.research = ["harvest", "inferno_arms", "iron_tools", "masonry", "medicine", "scouting", "tier2_arms", "war_drills"]
        }
        expect(unlockAll.nextUnlock().title == "Citadel Lv 2", "all research done leaves the next Citadel level")

        // World map expansion order (Dec 9): Capital → Near Wilds →
        // Frost Dens → Alliance → Frostfront → Thaw War.
        func expansion(_ citadel: Int, _ barracks: Bool, _ alliance: Bool,
                       _ defeated: Int, _ total: Int, _ season: Bool) -> [Bool] {
            WorldMapExpansion.stages(citadelLevel: citadel, hasBarracks: barracks,
                                     allianceJoined: alliance, campaignClearedCount: defeated,
                                     campaignTotalCount: total, seasonSystemsReady: season)
                .map { $0.unlocked }
        }
        expect(expansion(1, false, false, 0, 12, false) == [true, false, false, false, false, false],
               "fresh realm: only the Capital is open")
        expect(expansion(3, true, false, 0, 12, false) == [true, true, true, false, false, false],
               "seeded realm: Capital, Near Wilds and Frost Dens open; Alliance, Frostfront, Thaw War locked")
        expect(expansion(3, true, false, 12, 12, false) == [true, true, true, false, true, false],
               "clearing every den thaws the Frostfront")
        expect(expansion(3, true, false, 11, 12, false)[4] == false,
               "one den standing keeps the Frostfront frozen")
        expect(expansion(5, true, true, 12, 12, false) == [true, true, true, true, true, false],
               "alliance opens its territory but Thaw War still needs the season systems")
        expect(expansion(5, true, true, 12, 12, true) == [true, true, true, true, true, true],
               "alliance plus season systems opens the Thaw War")
        expect(WorldMapExpansion.Stage.allCases.map { $0.title } ==
               ["Capital", "Near Wilds", "Frost Dens", "Alliance Territory", "Frostfront", "Thaw War"],
               "expansion stages are in build order")
        expect(WorldMapExpansion.Stage.alliance.requirement == "Unlocks with Alliance (Package B)",
               "the locked alliance stage names Package B")

        // Camera math (review §3.3): 2:1 isometric P(u,v) =
        // (32*(u-v)+4096, 16*(u+v)); tile 64x32; world 128x128 cells,
        // canvas 8192x4096; zoom 0.18-2.20, City derived (round 4), World 0.30.
        expect(abs(WorldCamera.project(x: 64, y: 64).x - 4096) < 0.001 &&
               abs(WorldCamera.project(x: 64, y: 64).y - 2048) < 0.001,
               "isometric projection centres the world at (4096, 2048)")
        expect(abs(WorldCamera.project(x: 0, y: 0).x - 4096) < 0.001 &&
               abs(WorldCamera.project(x: 0, y: 0).y - 0) < 0.001,
               "isometric north corner projects to (4096, 0)")
        expect(abs(WorldCamera.project(x: 128, y: 128).x - 4096) < 0.001 &&
               abs(WorldCamera.project(x: 128, y: 128).y - 4096) < 0.001,
               "isometric south corner projects to (4096, 4096)")
        expect(abs(WorldCamera.project(x: 128, y: 0).x - 8192) < 0.001 &&
               abs(WorldCamera.project(x: 0, y: 128).x - 0) < 0.001,
               "isometric east/west corners project to x 8192 / 0")
        let rt = WorldCamera.unproject(x: WorldCamera.project(x: 37, y: 91).x,
                                       y: WorldCamera.project(x: 37, y: 91).y)
        expect(abs(rt.u - 37) < 0.001 && abs(rt.v - 91) < 0.001,
               "unproject is the inverse of project")
        expect(abs(WorldCamera.projectedHeight - 4096) < 0.001,
               "projected world height is 4096pt")
        expect(abs(WorldCamera.fitScale(viewportWidth: 1920, viewportHeight: 1080) - 0.230769) < 0.001,
               "fit scale fits the world in a 1920x1080 viewport")
        expect(abs(WorldCamera.fitScale(viewportWidth: 768, viewportHeight: 360) - 0.18) < 0.001,
               "fit scale clamps to the minimum zoom on a phone viewport")
        expect(abs(WorldCamera.cityZoom(viewportWidth: 844, viewportHeight: 390) - 0.548438) < 0.001
               && WorldCamera.worldPreset == 0.36,
               "City zoom derived (844x390 -> 0.548 height-bound), World preset 0.36")
        expect(abs(WorldCamera.cityZoom(viewportWidth: 600, viewportHeight: 900) - 0.46875) < 0.001,
               "City zoom width-bound case 600x900 -> 0.46875")
        expect(WorldCamera.clampZoom(3.0) == 2.2 && WorldCamera.clampZoom(0.1) == 0.18,
               "pinch zoom clamps to 0.18-2.20")
        expect(abs(WorldCamera.zoomed(0.65, closer: true) - 0.78) < 0.001,
               "zoom-in steps by 1.20x")
        expect(abs(WorldCamera.zoomed(0.65, closer: false) - 0.541667) < 0.001,
               "zoom-out steps by 1/1.20x")

        // Region focus (review §6(i)): the camera target comes from the
        // live POI bounds, not from a scroll-view offset or the region's
        // geometric centre (the Frost Dens centre is mostly empty snow).
        let nodePts: [(x: Double, y: Double)] = [(5600, 1900), (5900, 2100), (5750, 2400)]
        let nodeBounds = WorldCamera.bounds(of: nodePts, padding: 80)
        expect(abs(nodeBounds.x - 5520) < 0.001 && abs(nodeBounds.width - 460) < 0.001,
               "node bounds pad the live POI extent, not the biome rect")
        expect(abs(nodeBounds.y - 1820) < 0.001 && abs(nodeBounds.height - 660) < 0.001,
               "node bounds cover the full POI height")
        let densFocus = WorldCamera.focusRegion(bounds: nodeBounds, viewportWidth: 800, viewportHeight: 300)
        expect(abs(densFocus.centerX - 5750) < 0.001 && abs(densFocus.centerY - 2150) < 0.001,
               "region focus centres on the POI bounds centroid")
        // Codex v2 Priority 1: the old 0.45 legibility floor is REMOVED
        // — it prevented fitting the intended cluster (fit here is
        // (300-64)/660 = 0.3576). The caller selects a readable cluster
        // instead (MapCamera.cluster); this function only clamps to the
        // camera zoom range.
        expect(abs(densFocus.zoom - 0.357576) < 0.001,
               "region focus fits the bounds without a 0.45 floor (v2)")

        // Deterministic offset camera (Codex v2 Priority 1): one camera
        // target — screen = viewportCentre + zoom * (world - centre).
        let camCenter = (x: 4096.0, y: 2048.0)
        let camViewport = (width: 844.0, height: 294.0)
        let camOffset = MapCamera.offset(center: camCenter, zoom: 0.65, viewport: camViewport)
        expect(abs(camOffset.x - (422 - 0.65 * 4096)) < 0.001 && abs(camOffset.y - (147 - 0.65 * 2048)) < 0.001,
               "camera offset is viewport centre minus zoom times centre")
        let screenPt = MapCamera.screenPoint(world: (4096, 2048), center: camCenter, zoom: 0.65, viewport: camViewport)
        expect(abs(screenPt.x - 422) < 0.001 && abs(screenPt.y - 147) < 0.001,
               "the camera centre projects to the viewport centre")
        let back = MapCamera.worldPoint(screen: screenPt, center: camCenter, zoom: 0.65, viewport: camViewport)
        expect(abs(back.x - 4096) < 0.001 && abs(back.y - 2048) < 0.001,
               "worldPoint is the exact inverse of screenPoint (picking)")
        let vis = MapCamera.visibleRect(center: camCenter, zoom: 0.65, viewport: camViewport)
        expect(abs(vis.width - 844 / 0.65) < 0.001 && abs(vis.height - 294 / 0.65) < 0.001,
               "visible rect is the viewport over zoom, centred on the camera")
        let clamped = MapCamera.clampCenter((x: 0, y: 0), zoom: 0.65, viewport: camViewport)
        expect(abs(clamped.x - 844 / 1.3) < 0.001 && abs(clamped.y - 294 / 1.3) < 0.001,
               "clamping a corner centre keeps the viewport inside the world")
        let wideClamp = MapCamera.clampCenter((x: 100, y: 100), zoom: 0.18, viewport: (width: 2000, height: 1000))
        expect(abs(wideClamp.x - 4096) < 0.001 && abs(wideClamp.y - 2048) < 0.001,
               "a viewport wider than the world centres on the world")
        let pinch = MapCamera.pinchCenter(anchorWorld: (4096, 2048), centroid: (500, 200), newZoom: 1.3, viewport: camViewport)
        let pinchBack = MapCamera.screenPoint(world: (4096, 2048), center: pinch, zoom: 1.3, viewport: camViewport)
        expect(abs(pinchBack.x - 500) < 0.001 && abs(pinchBack.y - 200) < 0.001,
               "pinch keeps the world point under the gesture centroid")
        let panned = MapCamera.pannedCenter(camCenter, translation: (x: 65, y: -32.5), zoom: 0.65)
        expect(abs(panned.x - (4096 - 100)) < 0.001 && abs(panned.y - (2048 + 50)) < 0.001,
               "panning moves the centre by the negative screen delta over zoom")
        let fit = MapCamera.fitBounds((x: 5000, y: 1800, width: 1800, height: 900), viewport: camViewport)
        expect(abs(fit.centerX - 5900) < 0.001 && abs(fit.centerY - 2250) < 0.001,
               "fitBounds centres on the bounds centroid")
        let fitZoomX = (844.0 - 64.0) / 1800.0
        let fitZoomY = (294.0 - 64.0) / 900.0
        expect(abs(fit.zoom - min(fitZoomX, fitZoomY)) < 0.001,
               "fitBounds fits the bounds without a legibility floor")
        let clusterPts: [(x: Double, y: Double)] = [(100, 100), (150, 120), (120, 90), (5000, 5000), (5050, 5050)]
        let cluster = MapCamera.cluster(points: clusterPts, radius: 100)
        expect(cluster.members.count == 3 && abs(cluster.seed.x - 100) < 0.001,
               "cluster picks the densest group within the radius")
        let emptyCluster = MapCamera.cluster(points: [], radius: 100)
        expect(emptyCluster.members.isEmpty && abs(emptyCluster.seed.x - 4096) < 0.001,
               "an empty point set clusters to the world centre")

        // Continuous material field (Codex v2 Priority 3): region table
        // and chunk math. The visual masks are irregular; this table is
        // the logical biome used for detail tints.
        expect(TerrainField.biomeAt(u: 64, v: 64) == .grass, "the capital cell is grass (round 4: green floor)")
        expect(TerrainField.biomeAt(u: 60, v: 40) == .grass, "the near wilds are grass")
        expect(TerrainField.biomeAt(u: 96, v: 88) == .grass, "alliance territory is grass")
        expect(TerrainField.biomeAt(u: 120, v: 16) == .ice, "the frostfront is ice")
        expect(TerrainField.biomeAt(u: 96, v: 40) == .snow, "the frost dens read as snow")
        expect(TerrainField.biomeAt(u: 10, v: 10) == .snow, "outside the regions is snow")
        expect(TerrainField.chunkID(u: 0, v: 0) == "c0-0" && TerrainField.chunkID(u: 17, v: 33) == "c1-2",
               "a cell belongs to exactly one 16x16 chunk")
        expect(TerrainField.chunksPerSide == 8, "eight 16-cell chunks span the 128-cell world")
        let smallChunks = TerrainField.chunksIntersecting(canvasRect: (x: 4096, y: 2100, width: 64, height: 32))
        expect(smallChunks.count == 1 && smallChunks[0] == "c4-4",
               "a tiny canvas rect touches exactly one chunk")
        let wideChunks = TerrainField.chunksIntersecting(canvasRect: (x: 0, y: 0, width: 8192, height: 4096))
        expect(wideChunks.count == 64, "the whole world canvas touches all 64 chunks")
        expect(abs(TerrainField.variationHash(3, 5, 7) - TerrainField.variationHash(3, 5, 7)) < 0.000001
               && TerrainField.variationHash(3, 5, 7) >= 0 && TerrainField.variationHash(3, 5, 7) < 1,
               "the variation hash is deterministic and in [0, 1)")
        let smallFocus = WorldCamera.focusRegion(bounds: (x: 100, y: 100, width: 200, height: 100),
                                                 viewportWidth: 800, viewportHeight: 300)
        expect(abs(smallFocus.centerX - 200) < 0.001 && abs(smallFocus.centerY - 150) < 0.001,
               "small-bounds focus centres on the bounds")
        expect(abs(smallFocus.zoom - 2.2) < 0.001,
               "small-bounds fit zoom clamps to the 2.20 maximum")
        let emptyBounds = WorldCamera.bounds(of: [], padding: 0)
        expect(abs(emptyBounds.x - 4096) < 0.001 && abs(emptyBounds.y - 2048) < 0.001,
               "empty POI set falls back to the world centre")

        // District placement model (Claude A2.7): cell + footprint,
        // not the old 8x8 slot lattice.
        expect(DistrictGrid.plotCell(slot: 27) == (62, 62),
               "the old citadel slot 27 maps to the 3x3 plot origin (62,62)")
        expect(DistrictGrid.slotForCell((62, 62)) == 27,
               "slotForCell is the inverse of plotCell for the citadel")
        expect(DistrictGrid.slotForCell((56, 56)) == 0 && DistrictGrid.slotForCell((70, 70)) == 63,
               "slotForCell spans the 8x8 plots corner to corner")
        let farmGround = DistrictGrid.groundCell(cell: (58, 58), footprint: (2, 2))
        expect(abs(farmGround.x - 59.5) < 0.001 && abs(farmGround.y - 59.5) < 0.001,
               "a 2x2 plot grounds at its centre + half a cell")
        let citadelGround = DistrictGrid.groundCell(cell: (62, 62), footprint: (3, 3))
        expect(abs(citadelGround.x - 64) < 0.001 && abs(citadelGround.y - 64) < 0.001,
               "the Citadel's 3x3 footprint grounds at the district centre (64,64)")
        expect(DistrictGrid.footprintContains(cell: (63, 63), origin: (62, 62), footprint: (3, 3))
               && !DistrictGrid.footprintContains(cell: (65, 65), origin: (62, 62), footprint: (3, 3)),
               "footprint containment is a half-open rect")
        expect(DistrictGrid.footprintsOverlap(a: (62, 62, 3, 3), b: (64, 64, 2, 2))
               && !DistrictGrid.footprintsOverlap(a: (62, 62, 3, 3), b: (65, 62, 2, 2)),
               "footprint overlap catches a shared cell, not a shared edge")
        // The acceptance seed composition (round 4 ring): all 8
        // footprints inside the district, none overlapping.
        let seedRects: [(x: Double, y: Double, w: Double, h: Double)] = [
            (62, 62, 3, 3), (57, 61, 2, 2), (61, 57, 2, 2), (68, 56, 2, 2),
            (56, 68, 2, 2), (62, 68, 2, 2), (68, 68, 2, 2), (68, 62, 2, 2),
        ]
        var seedOK = true
        for i in seedRects.indices {
            let r = seedRects[i]
            if !DistrictGrid.canPlace(cell: (r.x, r.y), footprint: (r.w, r.h),
                                      existing: Array(seedRects[..<i])) { seedOK = false }
        }
        expect(seedOK, "the spread seed places all 8 footprints without overlap")
        expect(!DistrictGrid.canPlace(cell: (62, 62), footprint: (2, 2), existing: seedRects),
               "a second building on the Citadel footprint is refused")
        expect(DistrictGrid.canPlace(cell: (60, 62), footprint: (2, 2), existing: seedRects),
               "the empty cell (60,62) west of the Citadel accepts a building")
        expect(!DistrictGrid.canPlace(cell: (54, 54), footprint: (2, 2), existing: [])
               && !DistrictGrid.canPlace(cell: (71, 71), footprint: (2, 2), existing: []),
               "footprints outside the district are refused")
        // Old saves migrate: a slot decodes to its old plot origin.
        let oldSave = Data(#"{"id":"citadel-0","type":"citadel","level":3,"slot":27,"state":"active"}"#.utf8)
        let migrated = try JSONDecoder().decode(LocalSim.BuildingRec.self, from: oldSave)
        expect(migrated.cell == CGPoint(x: 62, y: 62), "an old slot-27 save migrates to cell (62,62)")
        let newSave = Data(#"{"id":"farm-1","type":"farm","level":1,"cell":[58,58],"slot":0,"state":"active"}"#.utf8)
        let decoded = try JSONDecoder().decode(LocalSim.BuildingRec.self, from: newSave)
        expect(decoded.cell == CGPoint(x: 58, y: 58), "a new cell save decodes its cell directly")

        // Projection picking (Claude #3): canvas point -> unproject
        // -> building / den / district / ground / none, pure in cell
        // space. The seed composition, as (id, cell, footprint).
        let seedBuildings: [(id: String, cell: (x: Double, y: Double), footprint: (w: Double, h: Double))] = [
            ("citadel-0", (62, 62), (3, 3)), ("acc-farm", (57, 61), (2, 2)),
            ("acc-lumber", (61, 57), (2, 2)), ("acc-quarry", (68, 56), (2, 2)),
            ("acc-goldmint", (56, 68), (2, 2)), ("acc-barracks", (62, 68), (2, 2)),
            ("acc-academy", (68, 68), (2, 2)), ("acc-walls", (68, 62), (2, 2)),
        ]
        let seedNodes: [(id: String, point: (x: Double, y: Double))] = [
            ("node-0", (96, 40)), ("node-1", (100, 44)),
        ]
        let unproj = DistrictGrid.unproject(canvasPoint: (4096, 2048))
        expect(abs(unproj.x - 64) < 0.001 && abs(unproj.y - 64) < 0.001,
               "unproject maps the canvas centre to the district centre cell (64,64)")
        // Farm ground (58.5,62.5) projects to (3968,1936).
        expect(DistrictGrid.pick(canvasPoint: (3968, 1936), buildings: seedBuildings, nodes: seedNodes) == .building("acc-farm"),
               "a tap on the farm's ground point picks the farm")
        // The Citadel sprite centre is ~65pt above its ground
        // (4096,2048) — it unprojects ~2 cells north of the 3x3
        // footprint, inside the 1-cell sprite margin.
        expect(DistrictGrid.pick(canvasPoint: (4096, 1983), buildings: seedBuildings, nodes: seedNodes) == .building("citadel-0"),
               "a tap on the Citadel sprite centre picks the Citadel via the margin")
        // A den node at cell (96,40) projects to (5888,2176).
        expect(DistrictGrid.pick(canvasPoint: (5888, 2176), buildings: seedBuildings, nodes: seedNodes) == .node("node-0"),
               "a tap on a den node picks the node")
        // Empty district cell (60,62) projects to (4032,1952).
        expect(DistrictGrid.pick(canvasPoint: (4032, 1952), buildings: seedBuildings, nodes: seedNodes) == .district(cell: (60, 62)),
               "a tap on an empty district cell picks the district")
        // Open wilds cell (40,40) projects to (4096,1280).
        expect(DistrictGrid.pick(canvasPoint: (4096, 1280), buildings: seedBuildings, nodes: seedNodes) == .ground(cell: (40, 40)),
               "a tap on open wilds picks the ground cell")
        expect(DistrictGrid.pick(canvasPoint: (-100, -100), buildings: seedBuildings, nodes: seedNodes) == .none,
               "a tap outside the world picks nothing")
        // Build-mode pick (CI 48673272866 testCityHUD): a tap on the
        // diamond of empty cell (60,62) unprojects to (59.8125,61.75)
        // — ~0.7 cells off-centre, inside the farm's 1-cell sprite
        // margin (farm 2x2 at (57,61) -> margin x [56,60), y [60,64)).
        // With the margin on it resolves to the farm (that is what
        // opened the farm's sheet instead of the Build sheet); with
        // the margin off (build mode) it resolves to the district
        // cell, so the Build sheet opens.
        expect(DistrictGrid.pick(canvasPoint: (4034, 1945), buildings: seedBuildings, nodes: seedNodes) == .building("acc-farm"),
               "the off-centre tap on cell (60,62) hits the farm's sprite margin with the margin on")
        expect(DistrictGrid.pick(canvasPoint: (4034, 1945), buildings: seedBuildings, nodes: seedNodes, spriteMargin: false) == .district(cell: (59.8125, 61.75)),
               "the same tap resolves to the district cell with the sprite margin off (build mode)")

        // Kingdom slice 1 (unblock + nag): tome drops, summon charge,
        // roster-pool math inputs, quest pill priority, slot counts,
        // completion events, and the four Codex flags.
        // Summon charges gold; pity intact; broke = no pull, no charge.
        let (summonCharge, _) = try fixture { $0.pity = 30 }
        let goldBeforeSummon = summonCharge.state.resources["gold"]!.amount
        expect(summonCharge.summonCostGold == 100, "a pull costs 100 gold")
        expect(summonCharge.summon(count: 1).count == 1, "paid summon pulls")
        expect(summonCharge.state.resources["gold"]!.amount == goldBeforeSummon - 100,
               "summon charges exactly the pull cost")
        expect(summonCharge.state.pity == 29 || summonCharge.state.pity == 30,
               "pity still counts paid pulls")
        let (broke, _) = try fixture {
            $0.resources["gold"]?.amount = 50
            $0.pity = 7
        }
        expect(broke.summon(count: 1).isEmpty, "summon without the gold pulls nothing")
        expect(broke.state.resources["gold"]!.amount == 50 && broke.state.pity == 7,
               "refused summon charges nothing and leaves pity untouched")
        expect(broke.summon(count: 10).isEmpty, "summon 10x without 1000 gold pulls nothing")

        // Den victory drops tomes for the wardens who led.
        let (tomeDrop, _) = try fixture {
            $0.troops["1"] = ["infantry": 100]
            $0.commanders = [Commander(id: "cmd-t1", key: "Mira", level: 1, xp: 0, stars: 1,
                                       rarity: CommanderRarity.common.rawValue),
                             Commander(id: "cmd-t2", key: "Odo", level: 1, xp: 0, stars: 1,
                                       rarity: CommanderRarity.common.rawValue)]
            $0.marchPrimaryId = "cmd-t1"
            $0.marchSecondaryId = "cmd-t2"
        }
        let tomeNode = tomeDrop.state.nodes.first { $0.level == 1 }!
        expect(tomeDrop.launchMarch(troops: [.infantry: 100], tier: 1, nodeId: tomeNode.id),
               "tome hunt march launches")
        now = tomeDrop.state.marches[0].arrivesAt.addingTimeInterval(10)
        tomeDrop.tick()
        expect(tomeDrop.state.reports[0].outcome == "victory", "tome hunt wins")
        expect(tomeDrop.state.inventory["tome_mira"] == 10, "primary warden earns 10 tomes from a den")
        expect(tomeDrop.state.inventory["tome_odo"] == 5, "secondary warden earns 5 tomes from a den")
        expect(tomeDrop.state.reports[0].loot?["tome_mira"] == 10, "tome drop shows in the battle loot")
        expect(tomeDrop.upgradeCommanderSkill(id: "cmd-t1", slot: 0),
               "one den victory makes a skill upgrade reachable")

        // Kingdom slice 4: frontier landmark + renewable encounters.
        expect(FrontierEncounters.holdings.count == 4, "four named frontier holdings seeded")
        expect(FrontierEncounters.holding(id: "holding-rimehold")?.kind == .landmark,
               "Rimehold is the frontier landmark")
        // Slice 7: holdings wear reviewed holding sprites, not the
        // campaign den sprite — theme keys must resolve.
        for key in ["holding-frost-outpost", "holding-glacier-watch", "holding-rime-camp"] {
            expect(ThemePack.active.worldProp(key) != nil,
                   "holding prop \(key) resolves in theme")
            expect(ThemePack.active.worldProp(key) != ThemePack.active.worldProp("den-outpost"),
                   "holding prop \(key) is distinct from the den sprite")
        }
        expect(FrontierEncounters.respawnSeconds(kind: .campaign, holdingId: "node-0") == nil,
               "campaign dens never respawn")
        expect(FrontierEncounters.tomeReward(kind: .landmark, role: "combat").primary == 6,
               "landmark pays 6 primary tomes (r6 retune)")
        expect(FrontierEncounters.tomeReward(kind: .renewable, role: "materials").primary == 5,
               "materials holding pays 5 primary tomes (r6 retune)")
        // Stated target: 295-tome tree over ~2 weeks, never a day.
        expect(FrontierEncounters.maxDailyPrimaryTomes <= 40
                && FrontierEncounters.maxDailyPrimaryTomes >= 30,
               "perfect-rotation holding tomes/day is 37 (295 tree in 8+ days at ceiling)")
        expect(FrontierEncounters.resourceLoot(kind: .renewable, role: "supply", amount: 300)["food"] == 150,
               "supply holding pays amount/2 food (r6: was 5x a den)")
        // Pre-slice-4 node JSON (no kind/respawn keys) still decodes.
        let legacyNode = try EmberJSON.decoder.decode(
            LocalSim.NodeRec.self,
            from: Data(#"{"id":"node-9","x":3,"y":4,"level":2,"name":"Rime Howlers","amount":120,"defeated":true,"weakened":false}"#.utf8))
        expect(legacyNode.kind == .campaign && legacyNode.campaignCleared,
               "legacy defeated den migrates as a permanent campaign clear")
        // Migration: a save without holdings gains them exactly once.
        let (frontierMigrated, migratedURL) = try fixture {
            $0.nodes.removeAll { $0.kind == .landmark || $0.kind == .renewable }
        }
        expect(frontierMigrated.state.nodes.filter { $0.holdingName != nil }.count == 4,
               "existing save gains the frontier holdings on load")
        let migratedAgain = LocalSim(saveURL: migratedURL, startTimer: false, clock: { now })
        expect(migratedAgain.state.nodes.filter { $0.id == "holding-rimehold" }.count == 1,
               "holdings are seeded once, never duplicated on relaunch")
        // Renewable cycle: win → renewing → back as generation 2 → win again.
        let (frontier, frontierURL) = try fixture {
            $0.troops["1"] = ["infantry": 2000]
            $0.commanders = [Commander(id: "cmd-f1", key: "Mira", level: 1, xp: 0, stars: 1,
                                       rarity: CommanderRarity.common.rawValue)]
            $0.marchPrimaryId = "cmd-f1"
        }
        expect(frontier.launchMarch(troops: [.infantry: 500], tier: 1,
                                    nodeId: "holding-tomekeeper"),
               "march on the materials holding launches")
        expect(!frontier.launchMarch(troops: [.infantry: 500], tier: 1,
                                     nodeId: "holding-tomekeeper"),
               "duplicate march on the same holding rejected")
        now = frontier.state.marches[0].arrivesAt.addingTimeInterval(10)
        frontier.tick()
        var hollow = frontier.state.nodes.first { $0.id == "holding-tomekeeper" }!
        expect(frontier.state.reports[0].outcome == "victory", "materials holding falls")
        expect(frontier.state.inventory["tome_mira"] == 5,
               "materials holding pays 5 tomes to the lead warden")
        expect(hollow.defeated && hollow.respawnAt != nil,
               "defeated holding schedules its renewal")
        expect(frontier.state.reports[0].nodeId == "holding-tomekeeper"
               && frontier.state.reports[0].generation == 1,
               "report links back to the holding and generation")
        expect(!frontier.launchMarch(troops: [.infantry: 500], tier: 1,
                                     nodeId: "holding-tomekeeper"),
               "renewing holding cannot be marched on")
        // Not yet due: still renewing an hour later.
        now = now.addingTimeInterval(3600)
        frontier.tick()
        hollow = frontier.state.nodes.first { $0.id == "holding-tomekeeper" }!
        expect(hollow.defeated && hollow.generation == 1,
               "holding stays renewing before its respawn time")
        // Due: returns as generation 2, deterministically on relaunch too.
        now = hollow.respawnAt!.addingTimeInterval(5)
        let frontierRelaunch = LocalSim(saveURL: frontierURL, startTimer: false, clock: { now })
        hollow = frontierRelaunch.state.nodes.first { $0.id == "holding-tomekeeper" }!
        expect(!hollow.defeated && hollow.generation == 2 && hollow.respawnAt == nil,
               "holding renews as generation 2 across relaunch")
        // Second cycle pays again — the tome source does not exhaust.
        expect(frontierRelaunch.launchMarch(troops: [.infantry: 500], tier: 1,
                                            nodeId: "holding-tomekeeper"),
               "renewed holding is marchable again")
        now = frontierRelaunch.state.marches[0].arrivesAt.addingTimeInterval(10)
        frontierRelaunch.tick()
        expect(frontierRelaunch.state.inventory["tome_mira"] == 10,
               "second cycle pays tomes again (sustainable source)")
        expect(frontierRelaunch.state.reports[0].generation == 2,
               "second report names generation 2")
        // Landmark: first clear permanent, then renewable contracts.
        expect(frontierRelaunch.launchMarch(troops: [.infantry: 800], tier: 1,
                                            nodeId: "holding-rimehold"),
               "march on the landmark launches")
        now = frontierRelaunch.state.marches.first { $0.nodeId == "holding-rimehold" }!
            .arrivesAt.addingTimeInterval(10)
        frontierRelaunch.tick()
        var rimehold = frontierRelaunch.state.nodes.first { $0.id == "holding-rimehold" }!
        expect(rimehold.campaignCleared && rimehold.defeated && rimehold.respawnAt != nil,
               "landmark first clear is permanent and schedules renewal")
        now = rimehold.respawnAt!.addingTimeInterval(5)
        frontierRelaunch.tick()
        rimehold = frontierRelaunch.state.nodes.first { $0.id == "holding-rimehold" }!
        expect(!rimehold.defeated && rimehold.campaignCleared && rimehold.generation == 2,
               "landmark renews without losing its permanent clear")
        // Frostfront gate reads campaign dens only.
        let (gate, _) = try fixture {
            for i in $0.nodes.indices where $0.nodes[i].kind == .campaign {
                $0.nodes[i].defeated = true
                $0.nodes[i].campaignCleared = true
            }
            // An undefeated relief pack stands in the fixture
            // (r6 D16: the exclusion claim needs one present).
            $0.nodes.append(LocalSim.NodeRec(
                id: "relief-fixture", x: 15, y: 9, level: 1,
                name: "Weakened pack", amount: 40,
                defeated: false, weakened: true, kind: .relief))
        }
        let counts = gate.campaignCounts()
        expect(ThemePack.active.cityName == "Emberfall", "realm name is Emberfall")
        // Slice 9: legacy-save migration fixture. A save persisted
        // with the old name loads as Emberfall; a player-chosen
        // name is never renamed.
        let (legacyName, legacyNameURL) = try fixture { $0.cityName = "Emberhold" }
        expect(legacyName.state.cityName == "Emberfall",
               "legacy Emberhold save migrates to Emberfall on load")
        expect(legacyName.persistenceError == nil,
               "legacy save decodes, not a fresh-realm fallback")
        expect(legacyName.state.resources["wood"]?.amount == 50_000,
               "migration preserves saved progress")
        let storedLegacy = try String(contentsOf: legacyNameURL, encoding: .utf8)
        expect(storedLegacy.contains("\"city_name\":\"Emberfall\"")
               && !storedLegacy.contains("Emberhold"),
               "migrated name is written back to the save file")
        let legacyNameReload = LocalSim(saveURL: legacyNameURL, startTimer: false, clock: { now })
        expect(legacyNameReload.state.cityName == "Emberfall",
               "migrated name survives relaunch")
        let (customName, _) = try fixture { $0.cityName = "My Realm" }
        expect(customName.state.cityName == "My Realm",
               "player-chosen city name is not renamed")
        // Slice 9: online server name mapping (exact legacy only).
        expect(CitySnapshot.displayCityName(serverName: "Emberhold", themeName: "Emberfall") == "Emberfall",
               "online legacy Emberhold displays as Emberfall")
        expect(CitySnapshot.displayCityName(serverName: "My Realm", themeName: "Emberfall") == "My Realm",
               "online player-chosen name passes through")
        expect(CitySnapshot.displayCityName(serverName: nil, themeName: "Emberfall") == "Emberfall",
               "online missing name falls back to theme")
        expect(counts.cleared == counts.total && counts.total > 0,
               "campaign counts exclude holdings and relief packs")
        let gateStages = WorldMapExpansion.stages(
            citadelLevel: 3, hasBarracks: true, allianceJoined: false,
            campaignClearedCount: counts.cleared, campaignTotalCount: counts.total,
            seasonSystemsReady: false)
        expect(gateStages[4].unlocked,
               "Frostfront opens on campaign clear even with holdings standing")

        // AP flag: a march rejected for missing troops costs no AP.
        let (apGuard, _) = try fixture { $0.troops["1"] = ["infantry": 2] }
        expect(!apGuard.launchMarch(troops: [.infantry: 5], tier: 1, nodeId: apGuard.state.nodes[0].id),
               "march beyond the garrison is rejected")
        expect(apGuard.currentAP() == 100, "rejected march charges no AP")
        expect(!apGuard.launchMarch(troops: [.infantry: -3], tier: 1, nodeId: apGuard.state.nodes[0].id),
               "negative troop march is rejected")
        expect(apGuard.state.troops["1"]?["infantry"] == 2, "negative march adds no troops")

        // Slot counts: one per kind, readout + idle detection.
        let idleSlots = QueueSlots.state(kind: .build, busyEndsAt: [])
        expect(idleSlots.readout == "0/1" && idleSlots.hasIdle && idleSlots.nextEndsAt == nil,
               "idle build slot reads 0/1 with a nag pip")
        let busySlots = QueueSlots.state(kind: .train, busyEndsAt: [now.addingTimeInterval(600)])
        expect(busySlots.readout == "1/1" && !busySlots.hasIdle
               && busySlots.nextEndsAt == now.addingTimeInterval(600),
               "busy train slot reads 1/1 with its countdown")
        // Countdown ring progress (slice 10): elapsed fraction,
        // clamped; missing/degenerate starts read empty.
        expect(CountdownRing.progress(startsAt: now, endsAt: now.addingTimeInterval(600),
                                      now: now.addingTimeInterval(150)) == 0.25,
               "countdown ring reads the elapsed fraction")
        expect(CountdownRing.progress(startsAt: now, endsAt: now.addingTimeInterval(600),
                                      now: now.addingTimeInterval(-60)) == 0
               && CountdownRing.progress(startsAt: now, endsAt: now.addingTimeInterval(600),
                                         now: now.addingTimeInterval(900)) == 1,
               "countdown ring clamps before start and after end")
        expect(CountdownRing.progress(startsAt: nil, endsAt: now.addingTimeInterval(600),
                                      now: now) == 0
               && CountdownRing.progress(startsAt: now, endsAt: now, now: now) == 0,
               "countdown ring with no start or no duration reads empty")
        let (slotSim, _) = try fixture()
        expect(slotSim.slotStates().count == 3 && slotSim.slotStates().allSatisfy { $0.hasIdle },
               "fresh realm: all three slots idle")
        expect(slotSim.idleQueueNudges().count == 3, "idle slots each produce one nudge")

        // Quest pill priority: claimable > in-progress > next > done.
        func pillQuest(_ id: String, _ progress: Int, _ target: Int = 1, claimed: Bool = false)
            -> QuestPill.QuestState {
            QuestPill.QuestState(id: id, title: id, progress: progress, target: target, claimed: claimed)
        }
        let pillEnd = now.addingTimeInterval(2580)
        expect(QuestPill.display(quests: [pillQuest("build", 0), pillQuest("train", 10, 10)],
                                 runningEndsAt: ["build": pillEnd])
               == .claim(pillQuest("train", 10, 10)),
               "claimable quest outranks a running build on the pill")
        expect(QuestPill.display(quests: [pillQuest("build", 0), pillQuest("train", 0, 10)],
                                 runningEndsAt: ["build": pillEnd])
               == .inProgress(pillQuest("build", 0), endsAt: pillEnd),
               "running build shows its countdown, not a frozen 0/1")
        expect(QuestPill.display(quests: [pillQuest("build", 0), pillQuest("train", 0, 10)],
                                 runningEndsAt: [:])
               == .next(pillQuest("build", 0)),
               "nothing running: pill shows the next quest")
        expect(QuestPill.display(quests: [pillQuest("build", 1, claimed: true)],
                                 runningEndsAt: [:]) == .allDone,
               "all claimed: pill reads done")
        expect(QuestPill.runningKind(forQuest: "battle") == "march"
               && QuestPill.runningKind(forQuest: "summon") == nil,
               "battle tracks marches; instant quests have no running state")

        // Completion events: live completions record, away catch-up
        // completions do not replay as FX.
        let (completion, _) = try fixture()
        expect(completion.build(type: .farm, cell: CGPoint(x: 56, y: 56)),
               "instant first build for the completion event")
        expect(completion.completions.count == 1 && completion.completions[0].kind == "build",
               "live build completion records an FX event")
        let (awayCompletion, _) = try fixture {
            $0.buildings.append(.init(id: "away-farm", type: "farm", level: 0,
                                      cell: CGPoint(x: 56, y: 56), state: "building"))
            $0.buildQueues = [.init(id: "away-build", kind: "build", refId: "away-farm",
                                    label: "Farm", extra: "farm:1",
                                    startsAt: now.addingTimeInterval(-7200),
                                    endsAt: now.addingTimeInterval(-3600))]
        }
        expect(awayCompletion.state.buildings.first { $0.id == "away-farm" }?.level == 1,
               "away build still completes during catch-up")
        expect(awayCompletion.completions.isEmpty,
               "away completion does not replay as live FX")

        // Local analytics counters (slice 1): pure value logic.
        var analytics = LocalAnalytics()
        analytics.recordSessionStart(now: now)
        analytics.recordSessionStart(now: now.addingTimeInterval(3600))
        expect(analytics.sessionCount == 2 && analytics.installAt == now,
               "analytics counts sessions, install stamped once")
        analytics.recordFirstAction(sessionStart: now, now: now.addingTimeInterval(42))
        analytics.accumulateIdle(kind: "build", seconds: 90)
        analytics.accumulateIdle(kind: "build", seconds: -5)
        expect(analytics.lastTimeToFirstActionSeconds == 42
               && analytics.queueIdleSeconds["build"] == 90,
               "analytics first-action + idle accumulation")
        expect(analytics.daysSinceInstall(now: now.addingTimeInterval(3 * 86_400)) == 3,
               "analytics days since install")

        // Day-string flag: pinned Gregorian/POSIX format.
        expect(LocalSim.dayString(ISO8601.parse("2026-12-11T12:00:00Z")!).count == 10,
               "day string is yyyy-MM-dd")

        // Kingdom slice 2: capped offline bank + welcome-back.
        expect(OfflineBank.bankedSeconds(awaySeconds: 14 * 3600) == OfflineBank.capSeconds
               && OfflineBank.isCapped(awaySeconds: 14 * 3600)
               && !OfflineBank.isCapped(awaySeconds: 3600),
               "bank caps at 8h")
        expect(OfflineBank.formatDuration(14 * 3600 + 120) == "14h 02m"
               && OfflineBank.formatDuration(8 * 3600) == "8h 00m",
               "duration format matches receipt example")
        let (banked, bankedURL) = try fixture {
            $0.lastSeenAt = now.addingTimeInterval(-(14 * 3600 + 120))
            $0.resources["wood"]?.amount = 100
            $0.resources["wood"]?.ratePerSec = 2
            $0.resources["wood"]?.updatedAt = $0.lastSeenAt
            $0.trainQueues = [.init(id: "away-train", kind: "train", refId: "",
                                    label: "Train 10 Infantry", extra: "1:infantry=10",
                                    startsAt: now.addingTimeInterval(-7200),
                                    endsAt: now.addingTimeInterval(-3600))]
        }
        expect(banked.startupReceipt?.summaryLine == "Away 14h 02m · Banked 8h 00m (capped)",
               "14h absence receipt reads capped 8h")
        expect(banked.state.bankedResources["wood"] == 2 * OfflineBank.capSeconds,
               "banked production equals cap times rate, never more")
        expect(banked.state.resources["wood"]?.amount == 100,
               "banked production is not credited before collect")
        expect(banked.startupReceipt?.completedLabels == ["Train 10 Infantry"],
               "away job resolves on real elapsed time and is receipted")
        let credited = banked.collectBank()
        expect(credited.first { $0.0 == .wood }?.1 == 2 * OfflineBank.capSeconds
               && banked.state.resources["wood"]?.amount == 100 + 2 * OfflineBank.capSeconds,
               "collect credits the bank once")
        expect(banked.collectBank().isEmpty && banked.state.bankReceipt == nil,
               "second collect is empty, receipt cleared")
        let bankRelaunch = LocalSim(saveURL: bankedURL, startTimer: false, clock: { now })
        expect(bankRelaunch.startupReceipt == nil
               && bankRelaunch.state.resources["wood"]?.amount == 100 + 2 * OfflineBank.capSeconds,
               "relaunch does not double-award the bank")
        // Overflow past storage cap stays banked, never destroyed.
        let (overflow, _) = try fixture {
            $0.lastSeenAt = now.addingTimeInterval(-7200)
            $0.resources["wood"]?.amount = 99_900
            $0.resources["wood"]?.cap = 100_000
            $0.resources["wood"]?.ratePerSec = 1
            $0.resources["wood"]?.updatedAt = $0.lastSeenAt
        }
        _ = overflow.collectBank()
        expect(overflow.state.resources["wood"]?.amount == 100_000
               && overflow.state.bankedResources["wood"] == 7100,
               "storage overflow stays banked")
        // Short absence accrues directly, no receipt.
        let (shortAway, _) = try fixture {
            $0.lastSeenAt = now.addingTimeInterval(-60)
            $0.resources["wood"]?.amount = 100
            $0.resources["wood"]?.ratePerSec = 2
            $0.resources["wood"]?.updatedAt = $0.lastSeenAt
        }
        expect(shortAway.startupReceipt == nil
               && shortAway.state.resources["wood"]?.amount == 220,
               "short absence accrues directly without a receipt")
        // Migration guard: a pre-bank save (no bank keys) decodes.
        var legacyState = LocalSim.freshState(now: now)
        legacyState.lastSeenAt = now.addingTimeInterval(-3600)
        for kind in ResourceKind.allCases {
            legacyState.resources[kind.rawValue]?.updatedAt = legacyState.lastSeenAt
        }
        var legacyJSON = try JSONSerialization.jsonObject(
            with: EmberJSON.encoder.encode(legacyState)) as! [String: Any]
        legacyJSON.removeValue(forKey: "bankedResources")
        legacyJSON.removeValue(forKey: "bankReceipt")
        let legacyURL = root.appendingPathComponent(UUID().uuidString + ".json")
        try JSONSerialization.data(withJSONObject: legacyJSON).write(to: legacyURL)
        let legacyBank = LocalSim(saveURL: legacyURL, startTimer: false, clock: { now })
        expect(legacyBank.persistenceError == nil && legacyBank.startupReceipt != nil,
               "pre-bank save migrates and banks its first absence")
        // Return analytics + old counters JSON still decodes.
        var returns = LocalAnalytics()
        returns.recordReturn(awaySeconds: 14 * 3600, capped: true)
        returns.recordReturn(awaySeconds: 60, capped: false)
        returns.recordBankCollect()
        expect(returns.returnCount == 1 && returns.cappedReturnCount == 1
               && returns.bankCollectCount == 1 && returns.lastAwaySeconds == 14 * 3600,
               "return counters count real absences only")
        let oldAnalytics = try JSONDecoder().decode(
            LocalAnalytics.self, from: Data("{\"sessionCount\":3}".utf8))
        expect(oldAnalytics.sessionCount == 3 && oldAnalytics.returnCount == 0,
               "old analytics JSON decodes with new counters defaulted")

        // r4 D1/D2: stock cap binds across absences; receipt/meter
        // report the pending stock truthfully, labels merge.
        let (stock, _) = try fixture {
            $0.lastSeenAt = now.addingTimeInterval(-(14 * 3600))
            $0.resources["wood"]?.amount = 100
            $0.resources["wood"]?.ratePerSec = 2
            $0.resources["wood"]?.updatedAt = $0.lastSeenAt
            $0.trainQueues = [.init(id: "stock-train", kind: "train", refId: "",
                                    label: "Train 10 Infantry", extra: "1:infantry=10",
                                    startsAt: now.addingTimeInterval(-7200),
                                    endsAt: now.addingTimeInterval(-3600))]
        }
        expect(stock.state.bankedResources["wood"] == 2 * OfflineBank.capSeconds,
               "first absence banks to the stock cap")
        stock.suspend()
        now = now.addingTimeInterval(14 * 3600)
        let secondReceipt = stock.resume()
        expect(stock.state.bankedResources["wood"] == 2 * OfflineBank.capSeconds,
               "second uncollected absence cannot grow the bank past the stock cap")
        expect(secondReceipt?.bankedSeconds == OfflineBank.capSeconds
               && secondReceipt?.fillFraction == 1
               && secondReceipt?.gains["wood"] == 2 * OfflineBank.capSeconds,
               "receipt/meter report pending stock, not one absence")
        expect(secondReceipt?.completedLabels.contains("Train 10 Infantry") == true,
               "uncollected receipt labels merge, never destroyed")
        expect(stock.pendingBankSeconds == OfflineBank.capSeconds,
               "pending bank seconds derive from stock and rate")

        // r4 D3: <5 min absence with finished work receipts it —
        // neither FX replay nor silent swallow.
        let (deadZone, _) = try fixture {
            $0.trainQueues = [.init(id: "dz-train", kind: "train", refId: "",
                                    label: "Train 10 Infantry", extra: "1:infantry=10",
                                    startsAt: now, endsAt: now.addingTimeInterval(120))]
        }
        deadZone.suspend()
        now = now.addingTimeInterval(180)
        let dzReceipt = deadZone.resume()
        expect(deadZone.completions.isEmpty
               && dzReceipt?.completedLabels == ["Train 10 Infantry"]
               && dzReceipt?.summaryLine == "Away 3m · Work finished",
               "short absence receipts finished work without FX replay")
        // Repeated suspend cannot shrink the away window.
        let (doubleSuspend, _) = try fixture {
            $0.resources["wood"]?.amount = 100
            $0.resources["wood"]?.ratePerSec = 1
            $0.resources["wood"]?.updatedAt = now
        }
        doubleSuspend.suspend()
        now = now.addingTimeInterval(3600)
        doubleSuspend.suspend()
        let dsReceipt = doubleSuspend.resume()
        expect(dsReceipt?.awaySeconds == 3600
               && doubleSuspend.state.bankedResources["wood"] == 3600,
               "repeated suspend does not bypass the bank")

        // r4 D6: analytics never double-count sessions or collects.
        var sessions = LocalAnalytics()
        sessions.recordSessionStart(now: now)
        sessions.recordReturn(awaySeconds: 14 * 3600, capped: true)
        expect(sessions.sessionCount == 1 && sessions.returnCount == 1,
               "cold-launch return does not double-count the session")
        sessions.recordReturn(awaySeconds: 3600, capped: false, countsAsSession: true)
        expect(sessions.sessionCount == 2,
               "foreground return counts one new session")
        sessions.recordBankCollect()
        expect(sessions.bankCollectCount == 1
               && sessions.eventCounts["bank_collect"] == nil,
               "bank collect event has a single owner")

        // r4 D10: a march resolving while away is receipted with
        // its outcome, not silently looted into storage.
        let (awayMarch, _) = try fixture {
            $0.marches = [.init(id: "away-march", troops: ["infantry": 200], tier: 1,
                                nodeId: $0.nodes[0].id,
                                departsAt: now, arrivesAt: now.addingTimeInterval(120),
                                returning: false, returnsAt: nil)]
        }
        awayMarch.suspend()
        now = now.addingTimeInterval(3600)
        let marchReceipt = awayMarch.resume()
        expect(marchReceipt?.completedLabels.contains {
                   $0.hasPrefix("March won") || $0.hasPrefix("March lost")
               } == true,
               "away march resolution appears on the receipt")

        // Acceptance seed + collect: chip must drain and clear.
        // Non-degenerate (r5 N3): live rates and near-full
        // storage, settle-on-collect runs for real.
        let (seeded, _) = try fixture {
            for kind in ResourceKind.allCases {
                $0.resources[kind.rawValue]?.amount = 49_000
                $0.resources[kind.rawValue]?.cap = 50_000
                $0.resources[kind.rawValue]?.ratePerSec = 0.2
                $0.resources[kind.rawValue]?.updatedAt = now
            }
        }
        seeded.seedBankReceipt()
        expect(!seeded.pendingBank.isEmpty && seeded.state.bankReceipt != nil,
               "bank seed presents a pending bank")
        now = now.addingTimeInterval(60)
        _ = seeded.collectBank()
        expect(seeded.pendingBank.isEmpty && seeded.state.bankReceipt == nil,
               "collect drains seeded bank and clears receipt")

        // Partial collect truthfulness (r5 N5): storage nearly
        // full, collect takes only the room, receipt/meter are
        // rebuilt from what remains — never the frozen snapshot.
        let (partial, _) = try fixture {
            $0.resources["wood"]?.amount = 49_000
            $0.resources["wood"]?.cap = 50_000
            $0.resources["wood"]?.ratePerSec = 0.2
            $0.resources["wood"]?.updatedAt = now
            $0.bankedResources = ["wood": 5760]
            $0.bankReceipt = OfflineBank.Receipt(
                awaySeconds: 14 * 3600, bankedSeconds: OfflineBank.capSeconds,
                gains: ["wood": 5760], completedLabels: ["Train 10 Infantry"])
        }
        let creditedPartial = partial.collectBank()
        expect(creditedPartial.first { $0.0 == .wood }?.1 == 1000,
               "partial collect credits only the storage room")
        expect(partial.state.bankedResources["wood"] == 4760,
               "overflow stays banked after partial collect")
        expect(partial.state.bankReceipt?.gains["wood"] == 4760,
               "receipt gains rebuilt from remaining bank")
        expect((partial.state.bankReceipt?.bankedSeconds ?? 0) < OfflineBank.capSeconds
               && partial.pendingBankSeconds < OfflineBank.capSeconds,
               "meter drops below full after partial collect")

        // Cold start ≤60s with finished work receipts (r5).
        let (cold, coldURL) = try fixture {
            $0.trainQueues = [.init(id: "cold-train", kind: "train", refId: "",
                                    label: "Train 10 Infantry", extra: "1:infantry=10",
                                    startsAt: now, endsAt: now.addingTimeInterval(30))]
            $0.lastSeenAt = now
        }
        _ = cold
        now = now.addingTimeInterval(45)
        let coldRelaunch = LocalSim(saveURL: coldURL, startTimer: false, clock: { now })
        expect(coldRelaunch.startupReceipt?.completedLabels == ["Train 10 Infantry"],
               "cold start within 60s receipts finished work")

        // r3 blocker: background→foreground resume must not replay
        // away completions as live FX, and catch-up is idempotent.
        let (resumeSim, _) = try fixture {
            $0.trainQueues = [.init(id: "resume-train", kind: "train", refId: "",
                                    label: "Train 10 Infantry", extra: "1:infantry=10",
                                    startsAt: now, endsAt: now.addingTimeInterval(3600))]
        }
        let troopsAtSuspend = resumeSim.state.troops["1"]!["infantry"]!
        resumeSim.suspend()
        now = now.addingTimeInterval(7200)
        let resumeReceipt = resumeSim.resume()
        expect(resumeSim.completions.isEmpty,
               "resume catch-up does not replay away completion as live FX")
        expect(resumeReceipt?.completedLabels == ["Train 10 Infantry"],
               "resume receipt names the away completion")
        expect(resumeSim.state.troops["1"]!["infantry"] == troopsAtSuspend + 10,
               "away training credited exactly once on resume")
        _ = resumeSim.resume()
        expect(resumeSim.state.troops["1"]!["infantry"] == troopsAtSuspend + 10
               && resumeSim.completions.isEmpty,
               "second resume is idempotent")
        // Live completion after resume still fires FX.
        expect(resumeSim.train(troops: [.infantry: 10], tier: 1), "train after resume accepted")
        now = resumeSim.state.trainQueues[0].endsAt.addingTimeInterval(1)
        resumeSim.tick()
        expect(resumeSim.completions.count == 1,
               "live completion after resume records FX once")
        resumeSim.tick()
        expect(resumeSim.completions.count == 1,
               "repeat tick does not duplicate completion event")

        // Daily clock-roll: forward then back cannot re-farm dailies.
        let futureDay = LocalSim.dayString(now.addingTimeInterval(2 * 86_400))
        let (daily, _) = try fixture {
            $0.questDay = futureDay
            $0.quests[0].progress = 1
        }
        expect(daily.state.questDay == futureDay && daily.state.quests[0].progress == 1,
               "clock behind questDay does not reset dailies")
        now = now.addingTimeInterval(3 * 86_400)
        daily.tick()
        expect(daily.state.questDay > futureDay && daily.state.quests[0].progress == 0,
               "strictly later day resets dailies once")
        let resetDay = daily.state.questDay
        now = now.addingTimeInterval(-86_400)
        daily.tick()
        now = now.addingTimeInterval(86_400)
        daily.tick()
        expect(daily.state.questDay == resetDay,
               "forward-back-forward does not re-roll the same day")

        let corruptURL = root.appendingPathComponent(UUID().uuidString + ".json")
        let corrupt = Data("original damaged save".utf8)
        try corrupt.write(to: corruptURL)
        let recovery = LocalSim(saveURL: corruptURL, startTimer: false, clock: { now })
        recovery.tick()
        expect(try Data(contentsOf: corruptURL) == corrupt, "unreadable original save is never overwritten")
        expect(recovery.persistenceError != nil, "save recovery warning is visible to game state")
        // Kingdom slice 3: fog edges. Layout is deterministic,
        // banks straddle the frontier and veil the interior without
        // parking on the label centre, drift is bounded/periodic,
        // and both feather profiles are smooth and edge-correct.
        for rect in [TerrainField.alliance, TerrainField.frostfront, TerrainField.thawWar] {
            let banks = FogField.banks(for: rect)
            expect(banks == FogField.banks(for: rect),
                   "fog layout is deterministic for region at \(rect.x),\(rect.y)")
            expect(banks.count >= 12,
                   "fog covers region at \(rect.x),\(rect.y) (\(banks.count) banks)")
            expect(banks.allSatisfy { $0.opacity > 0.4 && $0.opacity < 0.8
                        && (0...2).contains($0.cloud)
                        && $0.widthCells >= 8 && $0.widthCells <= 21 },
                   "fog bank opacity/cloud/size in range")
            expect(banks.allSatisfy { $0.u >= rect.x - 3 && $0.u <= rect.x + rect.w + 3
                        && $0.v >= rect.y - 3 && $0.v <= rect.y + rect.h + 3 },
                   "fog banks stay on their region (jitter margin only)")
            // Perimeter population: some banks sit ON the boundary
            // line (within jitter), dissolving the diamond edge.
            let onEdge = banks.filter {
                min(abs($0.u - rect.x), abs($0.u - (rect.x + rect.w)),
                    abs($0.v - rect.y), abs($0.v - (rect.y + rect.h))) <= 2.01
            }
            expect(onEdge.count >= 8,
                   "fog ring straddles the frontier (\(onEdge.count) on edge)")
            // Interior banks keep the label centre clear of their
            // whole footprint + drift (r5 N11), not just anchors.
            let cx = rect.x + rect.w / 2, cy = rect.y + rect.h / 2
            let interior = banks.filter { bank in
                bank.u > rect.x + 2 && bank.u < rect.x + rect.w - 2
                    && bank.v > rect.y + 2 && bank.v < rect.y + rect.h - 2
                    && !onEdge.contains(bank)
            }
            expect(interior.allSatisfy {
                       hypot($0.u - cx, $0.v - cy) >= $0.widthCells / 2 + $0.driftCells + 2
                   },
                   "interior fog footprint clears the label centre")
            // Drift bounded by amplitude and periodic (48s cycle).
            for bank in banks {
                for t in [0.0, 7.3, 23.9, 100.0] {
                    let d = FogField.driftOffset(for: bank, at: t)
                    expect(abs(d.du) <= bank.driftCells + 1e-9
                            && abs(d.dv) <= bank.driftCells * 0.6 + 1e-9,
                           "fog drift bounded by amplitude")
                }
                let a = FogField.driftOffset(for: bank, at: 5)
                let b = FogField.driftOffset(for: bank, at: 5 + 48)
                expect(abs(a.du - b.du) < 1e-9 && abs(a.dv - b.dv) < 1e-9,
                       "fog drift is 48s-periodic on both axes")
            }
        }
        // Feather profiles: wash clear at the line, fullest inside,
        // monotonic; vignette clear through the middle, deepest at
        // the boundary, monotonic. No hard edge in either.
        expect(FogField.washOpacity(depth: 0) == 0
                && FogField.washOpacity(depth: 1) > 0.25
                && FogField.washOpacity(depth: 0.5) > FogField.washOpacity(depth: 0.25)
                && FogField.washOpacity(depth: 0.25) > 0,
               "fog wash feathers from clear at the frontier inward")
        expect(FogField.vignetteOpacity(radius: 0) == 0
                && FogField.vignetteOpacity(radius: 0.55) == 0
                && FogField.vignetteOpacity(radius: 1) > 0.5
                && FogField.vignetteOpacity(radius: 0.9) > FogField.vignetteOpacity(radius: 0.75),
               "world-edge vignette clear in the middle, deep at the edge")

        // Legacy relief migration (r6 D3): a pre-slice-4 node
        // with weakened=true and no kind key decodes as relief
        // and stays out of the Frostfront denominator.
        var legacyNodeJSON = try JSONSerialization.jsonObject(
            with: EmberJSON.encoder.encode(LocalSim.freshState(now: now))) as! [String: Any]
        var legacyNodes = legacyNodeJSON["nodes"] as! [[String: Any]]
        for i in legacyNodes.indices {
            legacyNodes[i].removeValue(forKey: "kind")
            legacyNodes[i].removeValue(forKey: "holdingName")
            legacyNodes[i].removeValue(forKey: "role")
            legacyNodes[i].removeValue(forKey: "respawnAt")
            legacyNodes[i].removeValue(forKey: "generation")
            legacyNodes[i].removeValue(forKey: "campaignCleared")
        }
        legacyNodes.append(["id": "legacy-relief", "x": 15, "y": 9, "level": 1,
                            "name": "Weakened pack", "amount": 40,
                            "defeated": false, "weakened": true])
        legacyNodeJSON["nodes"] = legacyNodes
        let legacyNodeURL = root.appendingPathComponent(UUID().uuidString + ".json")
        try JSONSerialization.data(withJSONObject: legacyNodeJSON).write(to: legacyNodeURL)
        let legacySim = LocalSim(saveURL: legacyNodeURL, startTimer: false, clock: { now })
        expect(legacySim.state.nodes.first { $0.id == "legacy-relief" }?.kind == .relief,
               "legacy weakened pack migrates as relief, not campaign")
        let legacyCounts = legacySim.campaignCounts()
        expect(legacyCounts.total == legacySim.state.nodes.filter { $0.kind == .campaign }.count,
               "legacy relief excluded from Frostfront denominator")
        // Fog boundary true zero (r7): actual non-square thawWar
        // quad (24x32 cells), projected + squashed as rendered.
        let tw = TerrainField.thawWar
        let twCorners = [(tw.x, tw.y), (tw.x + tw.w, tw.y),
                         (tw.x + tw.w, tw.y + tw.h), (tw.x, tw.y + tw.h)]
            .map { WorldCamera.project(x: $0.0, y: $0.1) }
            .map { (x: $0.x, y: $0.y * 2) }
        let twEnd = FogField.washEndRadius(corners: twCorners)
        let twCx = twCorners.map(\.x).reduce(0, +) / 4
        let twCy = twCorners.map(\.y).reduce(0, +) / 4
        var twNearestMid = Double.greatestFiniteMagnitude
        for i in twCorners.indices {
            let a = twCorners[i], b = twCorners[(i + 1) % 4]
            let mx = (a.x + b.x) / 2 - twCx, my = (a.y + b.y) / 2 - twCy
            twNearestMid = min(twNearestMid, (mx * mx + my * my).squareRoot())
        }
        expect(twEnd > 0 && twEnd <= twNearestMid,
               "fog gradient ends at/inside nearest thawWar edge midpoint")
        expect(FogField.washOpacity(depth: 1 - twNearestMid / twEnd) == 0,
               "fog wash opacity is exactly zero at thawWar boundary midpoints")

        // Kingdom slice 5: earned banner loop. Daily milestone
        // grants, equip only when unlocked, persists relaunch,
        // pre-slice-5 save migrates with plain walls.
        expect(EarnedCosmetics.earnedByDailyClaims(2).isEmpty,
               "two daily claims earn no banner yet")
        expect(EarnedCosmetics.earnedByDailyClaims(3) == ["banner-emberfall"],
               "third daily claim earns the Emberfall banner")
        expect(EarnedCosmetics.earnedByDailyClaims(6).count == 2,
               "sixth daily claim earns both daily banners")
        expect(EarnedCosmetics.earnedByStreak(7) == ["banner-dawnkeeper"],
               "7-day streak earns the Dawnkeeper banner")
        let (cosmetic, cosmeticURL) = try fixture { st in
            for i in st.quests.indices { st.quests[i].progress = 99 }
        }
        expect(!cosmetic.equipBanner("banner-emberfall"),
               "locked banner cannot equip (no purchase path)")
        for q in cosmetic.state.quests.prefix(3) {
            expect(cosmetic.claimQuest(q.id), "daily quest claim lands")
        }
        expect(cosmetic.state.unlockedBanners == ["banner-emberfall"],
               "claiming 3 daily quests unlocks the banner exactly once")
        expect(cosmetic.equipBanner("banner-emberfall"),
               "earned banner equips")
        let relaunched = LocalSim(saveURL: cosmeticURL, startTimer: false, clock: { now })
        expect(relaunched.state.equippedBanner == "banner-emberfall"
                && relaunched.state.unlockedBanners.contains("banner-emberfall"),
               "equipped banner persists across relaunch")
        expect(relaunched.equipBanner(nil)
                && relaunched.state.equippedBanner == nil,
               "plain walls equip back")
        // Migration: strip slice-5 keys from an encoded save.
        var legacyCosmeticJSON = try JSONSerialization.jsonObject(
            with: EmberJSON.encoder.encode(LocalSim.freshState(now: now))) as! [String: Any]
        legacyCosmeticJSON.removeValue(forKey: "unlockedBanners")
        legacyCosmeticJSON.removeValue(forKey: "equippedBanner")
        legacyCosmeticJSON.removeValue(forKey: "bankedResources")
        let legacyCosmeticURL = root.appendingPathComponent(UUID().uuidString + ".json")
        try JSONSerialization.data(withJSONObject: legacyCosmeticJSON).write(to: legacyCosmeticURL)
        let cosmeticMigrated = LocalSim(saveURL: legacyCosmeticURL, startTimer: false, clock: { now })
        expect(cosmeticMigrated.persistenceError == nil
                && cosmeticMigrated.state.unlockedBanners.isEmpty
                && cosmeticMigrated.state.equippedBanner == nil,
               "pre-slice-5 save migrates with plain walls, no load error")

        print("\(checks) behavioral assertions passed against production Swift sources.")
    }
}

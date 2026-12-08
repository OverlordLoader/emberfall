import Foundation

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
        expect(building.build(type: .farm, slot: 0), "first new building is instant")
        expect(building.state.buildings.first { $0.type == "farm" }?.level == 1, "first farm completes")
        expect(!building.build(type: .farm, slot: 1), "duplicate producer rejected")
        expect(!building.build(type: .quarry, slot: 0), "occupied slot cannot change building type")
        expect(!building.build(type: .lumber, slot: 64), "out-of-grid slot rejected")
        expect(building.build(type: .farm, slot: 0), "existing farm can upgrade")
        expect(!building.build(type: .farm, slot: 0), "duplicate concurrent upgrade rejected")
        let reloadBuilding = LocalSim(saveURL: buildingURL, startTimer: false, clock: { now })
        expect(reloadBuilding.state.buildQueues.count == 1, "active queue survives relaunch")
        let (discount, _) = try fixture { $0.research = ["masonry"] }
        let wood = discount.state.resources["wood"]!.amount
        expect(discount.build(type: .citadel, slot: 27), "citadel upgrade uses a queue")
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
        for level in 1...5 {
            for (slot, type) in order.enumerated() {
                if type == .citadel && level == 1 { continue }
                now = now.addingTimeInterval(14 * 86400)
                progression.tick()
                expect(progression.build(type: type, slot: type == .citadel ? 27 : slot), "shipped economy reaches \(type.rawValue) level \(level)")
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
            $0.buildings.append(.init(id: "timed-farm", type: "farm", level: 0, slot: 0, state: "building"))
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
        expect(abs((resumed.first { $0.0 == .food }?.1 ?? 0) - 60 * boostedRate) < 0.001, "background resume reports actual earned resources")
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

        let corruptURL = root.appendingPathComponent(UUID().uuidString + ".json")
        let corrupt = Data("original damaged save".utf8)
        try corrupt.write(to: corruptURL)
        let recovery = LocalSim(saveURL: corruptURL, startTimer: false, clock: { now })
        recovery.tick()
        expect(try Data(contentsOf: corruptURL) == corrupt, "unreadable original save is never overwritten")
        expect(recovery.persistenceError != nil, "save recovery warning is visible to game state")
        print("\(checks) behavioral assertions passed against production Swift sources.")
    }
}

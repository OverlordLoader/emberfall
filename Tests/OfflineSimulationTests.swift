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

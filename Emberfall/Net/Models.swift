import Foundation

// MARK: - Shared JSON codecs
//
// The frozen API contract speaks snake_case JSON with ISO-8601 timestamps.
// These codecs are the single choke point for both directions.

enum EmberJSON {
    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        d.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let s = try container.decode(String.self)
            if let date = ISO8601.parse(s) { return date }
            throw DecodingError.dataCorruptedError(
                in: container, debugDescription: "Invalid ISO-8601 date: \(s)")
        }
        return d
    }()

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.keyEncodingStrategy = .convertToSnakeCase
        e.dateEncodingStrategy = .iso8601
        return e
    }()
}

enum ISO8601 {
    /// Parses ISO-8601 with or without fractional seconds.
    static let loose: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    static let plain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    /// NOTE: intentionally not an extension on ISO8601DateFormatter —
    /// redeclaring `date(from:)` there would collide with Foundation.
    static func parse(_ string: String) -> Date? {
        loose.date(from: string) ?? plain.date(from: string)
    }
}

// MARK: - Auth

struct Player: Codable {
    let id: String
    let displayName: String
}

struct AuthResponse: Codable {
    let access: String
    let refresh: String
    let player: Player
}

// MARK: - Worlds

struct World: Codable, Identifiable {
    let id: Int
    let name: String
    let status: String
    let players: Int
}

struct JoinWorldResponse: Codable {
    let cityId: String
}

// MARK: - Game config (mirrors bundled offline_config.json shape)
//
// GET /v1/worlds/{id}/config returns theme-tunable tuning. The client
// decodes it into the same shape as the offline config so online and
// offline share one cost/stats code path. Unknown extra keys are ignored.

struct LevelCost: Codable {
    let wood: Int
    let stone: Int
    let food: Int
    let gold: Int
    let seconds: Int
}

struct BuildingConfig: Codable {
    let levels: [LevelCost]
}

struct TroopStats: Codable {
    let basePower: Int
    let carry: Int
    let cost: [String: Int]      // resource -> amount
    let secondsPerUnit: Int
    let speedTilesPerMin: Double
}

struct SummonConfig: Codable {
    let pityEpic: Int
    let rates: [String: Double]
    /// Gold per pull (kingdom slice 1: summon actually charges).
    /// Optional so older configs decode; nil means the default.
    let costGold: Int?
    var pullCostGold: Int { costGold ?? 100 }
}

struct ProductionConfig: Codable {
    let baseRatePerSec: [String: Double]
    let baseCap: Int
    let ratePerLevel: Double
    let capPerLevel: Int
}

struct StarterConfig: Codable {
    let wood: Int
    let stone: Int
    let food: Int
    let gold: Int
    let troops: [String: Int]
}

struct GameConfig: Codable {
    let buildings: [String: BuildingConfig]
    let troops: [String: TroopStats]
    let production: ProductionConfig
    let researchCosts: [String: LevelCost]
    let summon: SummonConfig
    let starter: StarterConfig?

    static func bundled() -> GameConfig {
        // NOTE: the Copy Bundle Resources phase copies files flat into the
        // bundle root, so no subdirectory lookup here.
        guard let url = Bundle.main.url(forResource: "offline_config", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let cfg = try? EmberJSON.decoder.decode(GameConfig.self, from: data) else {
            fatalError("Missing or invalid Config/offline_config.json")
        }
        return cfg
    }

    func cost(building key: BuildingKey, level: Int) -> LevelCost? {
        buildings[key.rawValue]?.levels[safe: level - 1]
    }

    func researchCost(key: String) -> LevelCost? { researchCosts[key] }
    func troopStats(_ type: TroopType) -> TroopStats? { troops[type.rawValue] }
}

// MARK: - City

struct CityResource: Codable {
    var amount: Double
    var ratePerSec: Double
    var cap: Double
    var updatedAt: Date

    /// Display-only interpolation. The server recomputes authoritatively on
    /// every read; the client never uses this for spends.
    func interpolated(now: Date = Date()) -> Double {
        min(cap, amount + ratePerSec * max(0, now.timeIntervalSince(updatedAt)))
    }
}

struct BuildingState: Codable, Identifiable {
    let id: String
    let type: String
    var level: Int
    let slot: Int
    var state: String          // 'active' | 'building' | 'ruin'
}

/// Troop counts. The contract documents troops{infantry,cavalry,archers,siege};
/// tier is a separate train parameter, so the server may return either flat
/// counts or per-tier nesting. This decodes both. (See README Protocol notes.)
struct TroopCounts: Codable {
    /// tier -> type -> count. Flat responses land in tier 1.
    var byTier: [Int: [String: Int]]

    init(byTier: [Int: [String: Int]] = [:]) { self.byTier = byTier }

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let flat = try? c.decode([String: Int].self) {
            byTier = [1: flat]
            return
        }
        if let nested = try? c.decode([String: [String: Int]].self) {
            var out: [Int: [String: Int]] = [:]
            for (k, v) in nested {
                let tier = Int(k.replacingOccurrences(of: "tier", with: "")
                    .replacingOccurrences(of: "t", with: "")) ?? (Int(k) ?? 1)
                out[tier] = v
            }
            byTier = out
            return
        }
        byTier = [:]
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(byTier)
    }

    func count(tier: Int, type: TroopType) -> Int {
        byTier[tier]?[type.rawValue] ?? 0
    }
}

struct CityDetail: Codable {
    /// The contract doesn't explicitly promise `id`; the client passes the
    /// requested id in when the server omits it.
    var id: String?
    let name: String?
    var resources: [String: CityResource]
    var buildings: [BuildingState]
    var troops: TroopCounts
    var power: Int
    var buildQueue: [OnlineBuildQueue] = []
    var trainQueue: [OnlineTrainQueue] = []
    var x: Int = 0
    var y: Int = 0
}

struct QueueResponse: Codable {
    let queueId: String
    let endsAt: Date
}

struct QueueView: Codable, Identifiable {
    let id: String
    let kind: String            // "build" | "train" | "research"
    let label: String
    let endsAt: Date
    let startsAt: Date?
    /// Building this queue works on (build only), so in-world
    /// countdown rings pair start/end of the same job (r11 M1).
    var refId: String? = nil
}

// MARK: - Marches

struct March: Codable, Identifiable {
    let id: String
    let originCityId: String?
    let targetX: Int
    let targetY: Int
    let targetCityId: String?
    let purpose: String         // attack | gather | reinforce | scout
    let status: String
    let departsAt: Date
    let arrivesAt: Date
    let returnsAt: Date?
    let troops: TroopCounts?
    let tier: Int?

    /// Display-only interpolation between departure and arrival.
    func progress(now: Date = Date()) -> Double {
        let total = arrivesAt.timeIntervalSince(departsAt)
        guard total > 0 else { return 1 }
        return min(1, max(0, now.timeIntervalSince(departsAt) / total))
    }
}

struct LaunchMarchResponse: Codable {
    let marchId: String
    let departsAt: Date
    let arrivesAt: Date
}

// MARK: - Map

struct MapTile: Codable {
    let x: Int
    let y: Int
    let terrain: String
    let ownerCityId: String?
    let nodeAmount: Int?
    let nodeLevel: Int?
    let nodeKind: String?
}

struct MapCity: Codable, Identifiable {
    let id: String
    let name: String
    let x: Int
    let y: Int
    let playerName: String?
}

struct MapResponse: Codable {
    let tiles: [MapTile]
    let cities: [MapCity]
    let marches: [March]
}

// MARK: - Reports

struct BattleReport: Codable, Identifiable {
    let id: String
    let createdAt: Date
    let outcome: String        // "victory" | "defeat"
    let title: String
    let summary: String
    let attackerLosses: [String: Int]?
    let defenderLosses: [String: Int]?
    let loot: [String: Int]?
    // Kingdom slice 4: where this battle happened, so the report
    // can lead back to its location on the map. Optional so
    // reports written before slice 4 (and server reports) decode.
    var nodeId: String? = nil
    var nodeName: String? = nil
    /// Encounter generation at resolution (renewable holdings
    /// respawn as generation+1; the report names which one fell).
    var generation: Int? = nil
}

// MARK: - Commanders

struct Commander: Codable, Identifiable {
    let id: String
    let key: String           // display name key from theme pool
    var level: Int
    var xp: Int
    let stars: Int
    let rarity: String        // common | rare | epic
    // Retention Package A (MATCH 2): depth underneath the portrait.
    // All defaulted so saves from before Package A still decode.
    var skills: [Int] = [1, 0, 0, 0]   // 4 skill slots, max Lv 5 each
    var talentPoints: Int = 0          // unspent points, 1 per level gained
    var talents: [String: Int] = [:]   // branch key -> points spent (max 10)
    var role: String = "field"         // field | wilds | gathering
}

struct SummonResult: Codable {
    let commanders: [Commander]
    let pity: Int?             // absent when the server does not report it
}

// MARK: - Quests / welcome / inventory

struct Quest: Codable, Identifiable {
    let id: String
    let title: String
    let description: String
    let progress: Int
    let target: Int
    let reward: [String: Int]
    let claimed: Bool
}

struct WelcomeDay: Codable, Identifiable {
    let id: Int               // day number 1...7
    let reward: [String: Int]
    let claimed: Bool
    let available: Bool
}

struct InventoryItem: Codable, Identifiable {
    let id: String
    let itemKey: String
    let name: String
    let description: String
    let qty: Int
}

// MARK: - Sync

struct SyncDelta: Codable {
    let city: CityDetail?
    let marches: [March]?
    let reports: [BattleReport]?
    let notifications: [ServerNotification]?
    let serverTime: Date?
}

struct ServerNotification: Codable, Identifiable {
    let id: String
    let kind: String
    let text: String
    let createdAt: Date?
}

// MARK: - UI-facing snapshot (mode-agnostic: online + offline both produce this)

struct ResourceView {
    let kind: ResourceKind
    var amount: Double
    var cap: Double
    var ratePerSec: Double
    var updatedAt: Date
    var interpolated: Double { min(cap, amount + ratePerSec * max(0, Date().timeIntervalSince(updatedAt))) }
}

import Foundation
import CoreGraphics

struct BuildingView: Identifiable {
    let id: String
    let type: BuildingKey
    var level: Int
    /// Top-left cell of the building's footprint (world cells).
    /// Replaces the old 8x8 slot lattice (Claude A2.7).
    let cell: CGPoint
    /// Footprint in cells (ThemePack.footprint) — Citadel 3x3, else 2x2.
    let footprint: CGSize
    var state: String
    var endsAt: Date?

    /// The old slot, for the one place that still needs it: the
    /// online build API takes a slot (GameState converts).
    var slot: Int { DistrictGrid.slotForCell((Double(cell.x), Double(cell.y))) }
}

struct CitySnapshot {
    /// Slice 9: online legacy name. The server may still hold the
    /// pre-rename city name; display maps only that exact legacy
    /// value, any player-chosen name passes through untouched.
    static func displayCityName(serverName: String?, themeName: String) -> String {
        guard let serverName,
              !serverName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return themeName }
        return serverName == "Emberhold" ? themeName : serverName
    }

    var resources: [ResourceKind: ResourceView]
    var buildings: [BuildingView]
    var troops: [Int: [TroopType: Int]]
    var power: Int
    var buildQueues: [QueueView]
    var trainQueues: [QueueView]
    var research: Set<String>
    var cityId: String
    var cityName: String
}

struct NodeView: Identifiable {
    let id: String
    let x: Int
    let y: Int
    let level: Int
    let name: String
    let amount: Int?
    var defeated: Bool
    // Kingdom slice 4: encounter lifecycle. Defaults keep online
    // (server) nodes campaign-shaped until the server models it.
    var kind: FrontierEncounters.Kind = .campaign
    var holdingName: String? = nil
    var role: String? = nil
    /// When a defeated renewable/landmark encounter returns.
    var respawnAt: Date? = nil
    var generation: Int = 1
    /// Permanent first clear (campaign den or landmark). A
    /// respawn never clears this.
    var campaignCleared: Bool = false

    var isHolding: Bool { kind == .landmark || kind == .renewable }
    /// Marchable right now: standing, or respawn already due
    /// (the sim flips it on tick; the view never offers a
    /// defeated-but-due node as cleared forever).
    func isAvailable(now: Date = Date()) -> Bool {
        !defeated || (respawnAt.map { $0 <= now } ?? false)
    }
}

struct MarchView: Identifiable {
    let id: String
    var troops: [TroopType: Int]
    var tier: Int
    let tx: Int
    let ty: Int
    let purpose: String
    let departsAt: Date
    let arrivesAt: Date
    var status: String
    /// Kingdom slice 4: return leg, so the map dot walks home
    /// instead of sitting on the target until it vanishes.
    var returnsAt: Date? = nil
    var nodeId: String? = nil
    var nodeName: String? = nil
}

// MARK: - Small helpers

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

extension Encodable {
    func jsonData() -> Data? { try? EmberJSON.encoder.encode(self) }
}

// MARK: - Existing Go server adapters (emberfall-server 9489125)
// Keep wire models separate from local save models. These translate fields;
// they never invent balances, battle outcomes, research or receipt fulfillment.

struct ServerList<Element: Decodable>: Decodable {
    let values: [Element]
    private enum Keys: String, CodingKey, CaseIterable {
        case worlds, marches, reports, commanders, quests, track, items
    }
    init(from decoder: Decoder) throws {
        if let array = try? decoder.singleValueContainer().decode([Element].self) {
            values = array; return
        }
        let c = try decoder.container(keyedBy: Keys.self)
        for key in Keys.allCases where c.contains(key) {
            values = try c.decodeIfPresent([Element].self, forKey: key) ?? []
            return
        }
        throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                                                debugDescription: "Missing server list envelope"))
    }
}

struct OnlineBuildQueue: Codable {
    let id: String
    let buildingId: String?
    let buildingType: String
    let targetLevel: Int
    let startsAt: Date
    let endsAt: Date
}

struct OnlineTrainQueue: Codable {
    let id: String
    let tier: Int
    let troops: [String: Int]
    let startsAt: Date
    let endsAt: Date
}

struct ServerCity: Decodable {
    struct Identity: Decodable {
        let id, name: String
        let power, x, y: Int
    }
    struct Resources: Decodable {
        let amounts, rates, caps: [String: Double]
    }
    let city: Identity
    let resources: Resources
    let buildings: [BuildingState]?
    let troops: TroopCounts
    let buildQueue: [OnlineBuildQueue]?
    let trainQueue: [OnlineTrainQueue]?

    func detail(receivedAt: Date = Date()) -> CityDetail {
        let values = resources.amounts.mapValues { $0 }
        var mapped: [String: CityResource] = [:]
        for (key, amount) in values {
            mapped[key] = CityResource(amount: amount, ratePerSec: resources.rates[key] ?? 0,
                                      cap: resources.caps[key] ?? amount, updatedAt: receivedAt)
        }
        return CityDetail(id: city.id, name: city.name, resources: mapped,
                          buildings: buildings ?? [], troops: troops, power: city.power,
                          buildQueue: buildQueue ?? [], trainQueue: trainQueue ?? [], x: city.x, y: city.y)
    }
}

struct ServerQuest: Decodable {
    let key, description: String
    let progress, target: Int
    let reward: [String: Int]
    let rewardItems: [String: Int]?
    let claimed: Bool
    var view: Quest {
        Quest(id: key, title: description, description: description, progress: progress,
              target: target, reward: reward.merging(rewardItems ?? [:], uniquingKeysWith: +), claimed: claimed)
    }
}

struct ServerWelcomeDay: Decodable {
    let day: Int
    let reward: [String: Int]
    let rewardItems: [String: Int]?
    let claimed: Bool
    func view(nextDay: Int?) -> WelcomeDay {
        WelcomeDay(id: day, reward: reward.merging(rewardItems ?? [:], uniquingKeysWith: +),
                   claimed: claimed, available: !claimed && day == nextDay)
    }
}

struct ServerInventoryItem: Decodable {
    let key: String
    let qty: Int
    var view: InventoryItem {
        let name: String
        switch key {
        case "speedup_small": name = "5-min Speedup"
        case "speedup_15m": name = "15-min Speedup"
        case "speedup_large": name = "1-hour Speedup"
        case "summon_ticket": name = "Summon Ticket"
        default: name = key.replacingOccurrences(of: "_", with: " ").capitalized
        }
        return InventoryItem(id: key, itemKey: key, name: name, description: name, qty: qty)
    }
}

struct ServerBattleReport: Decodable {
    struct Summary: Decodable {
        struct Node: Decodable { let x, y: Int; let kind: String? }
        let type: String
        let won: Bool?
        let node: Node?
        let plunder: [String: Int]?
        let gathered: [String: Int]?
    }
    let id: String
    let createdAt: Date
    let summary: Summary
    var view: BattleReport {
        let outcome = summary.won.map { $0 ? "victory" : "defeat" } ?? summary.type
        let location = summary.node.map { "(\($0.x), \($0.y))" } ?? ""
        return BattleReport(id: id, createdAt: createdAt, outcome: outcome,
                            title: "\(summary.type.replacingOccurrences(of: "_", with: " ").capitalized) \(location)",
                            summary: outcome.capitalized, attackerLosses: nil, defenderLosses: nil,
                            loot: summary.gathered ?? summary.plunder)
    }
}

struct ServerMap: Decodable {
    struct City: Decodable { let cityId, name: String; let x, y: Int; let playerName: String? }
    let tiles: [MapTile]?
    let cities: [City]?
    // Map marches are public positions, not the player's full March records.
    // The player's march records come only from GET /marches.
    var view: MapResponse {
        MapResponse(tiles: tiles ?? [], cities: (cities ?? []).map {
            MapCity(id: $0.cityId, name: $0.name, x: $0.x, y: $0.y, playerName: $0.playerName)
        }, marches: [])
    }
}

struct ServerSummon: Decodable {
    struct Pull: Decodable { let key, name, rarity: String }
    let results: [Pull]
    var view: SummonResult {
        // Temporary reveal IDs only. The subsequent commanders fetch supplies
        // persisted server IDs. No local grant or invented online pity counter.
        SummonResult(commanders: results.enumerated().map { index, pull in
            Commander(id: "reveal-\(index)", key: pull.name, level: 1, xp: 0,
                      stars: 0, rarity: pull.rarity)
        }, pity: nil)
    }
}

struct ServerGameConfig: Decodable {
    struct Building: Decodable {
        let maxLevel: Int
        let baseWood, baseStone, baseFood, baseGold, baseSeconds: Double
        let costGrowth, timeGrowth: Double
        func displayedCost(level: Int) -> LevelCost? {
            guard (1...maxLevel).contains(level) else { return nil }
            let factor = pow(costGrowth, Double(level - 1))
            return LevelCost(wood: Int((baseWood * factor).rounded()), stone: Int((baseStone * factor).rounded()),
                             food: Int((baseFood * factor).rounded()), gold: Int((baseGold * factor).rounded()),
                             seconds: Int((baseSeconds * pow(timeGrowth, Double(level - 1))).rounded()))
        }
    }
    let buildings: [String: Building]
}

enum KingdomServerURL {
    static func base(_ input: String) -> URL? {
        let raw = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        var c = URLComponents(string: raw.contains("://") ? raw : "https://\(raw)")
        guard c?.scheme?.lowercased() == "https", let host = c?.host, !host.isEmpty,
              c?.user == nil, c?.password == nil, c?.query == nil, c?.fragment == nil else { return nil }
        let path = c!.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        c?.path = path.isEmpty ? "/v1" : (path.hasSuffix("/v1") || path == "v1" ? "/\(path)" : "/\(path)/v1")
        return c?.url
    }
    static func websocket(_ input: String, token: String) -> URL? {
        guard let base = base(input), var c = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        c.scheme = "wss"
        c.path += "/ws"
        c.queryItems = [URLQueryItem(name: "token", value: token)]
        return c.url
    }
}

struct ServerEvent {
    let type: String
    let payload: Data
    static func parse(_ data: Data) -> ServerEvent? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = object["type"] as? String,
              let payload = try? JSONSerialization.data(withJSONObject: object["data"] as? [String: Any] ?? object) else { return nil }
        return ServerEvent(type: type, payload: payload)
    }
    func decode<T: Decodable>(_ type: T.Type = T.self) -> T? {
        try? EmberJSON.decoder.decode(T.self, from: payload)
    }
}

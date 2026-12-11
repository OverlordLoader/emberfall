import SwiftUI

/// Commander gacha: summon 1× or 10×, visible pity counter.
/// Offline the pulls resolve locally with the same pity rules; online the
/// server rolls (never trust the client).
struct SummonView: View {
    @EnvironmentObject var game: GameState
    @State private var results: [Commander] = []
    @State private var showResults = false
    @State private var isSummoning = false
    @State private var selectedCommander: Commander?
    /// The acceptance auto-open runs once, on the next runloop, so the
    /// sheet is never dropped during the first layout commit.
    @State private var autoOpened = false

    var body: some View {
        let theme = ThemePack.active
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    Image(systemName: "flame.circle.fill")
                        .font(.system(size: 56)).foregroundColor(theme.primary)
                    Text(theme.commanders.title).font(.title2).bold().foregroundColor(theme.text)
                    Text(theme.commanders.subtitle).foregroundColor(theme.textDim)
                        .multilineTextAlignment(.center)
                    pityCard(theme)
                    if game.mode == .offline {
                        Text("Offline recruiting — progress is saved in your own offline realm.")
                            .font(.caption).foregroundColor(theme.textDim)
                    } else {
                        HStack { ServerBadge(); Spacer() }
                    }
                    summonButtons(theme)
                    commandersList(theme)
                }
                .padding()
            }
            .background(theme.background)
            .navigationTitle("Wardens")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showResults) {
                SummonResultsView(results: results)
            }
            .sheet(item: $selectedCommander) { c in
                CommanderDetailView(commander: c)
            }
            .task {
                // Retention acceptance opens the first warden's detail sheet.
                // Yield first: a sheet set synchronously in onAppear can
                // be dropped while the first layout is still committing.
                await Task.yield()
                if !autoOpened {
                    autoOpened = true
                    if ProcessInfo.processInfo.arguments.contains("--show-commanders"),
                       selectedCommander == nil, let first = game.commanders.first {
                        selectedCommander = first
                    }
                }
            }
            .onChange(of: game.pendingSummonResults?.count ?? 0) { _, _ in
                if let got = game.pendingSummonResults, !got.isEmpty {
                    results = got
                    game.pendingSummonResults = nil
                    showResults = true
                    SoundManager.shared.play(.summon)
                }
            }
        }
    }

    private func pityCard(_ theme: ThemePack) -> some View {
        HStack {
            Image(systemName: "sparkles").foregroundColor(theme.gold)
            Text(game.mode == .offline ? "Epic guaranteed within \(game.pity) summons" : "Online recruiting uses server tickets. Your server manages epic guarantees.")
                .font(.subheadline).foregroundColor(theme.text)
            Spacer()
        }
        .padding()
        .background(theme.surface)
        .cornerRadius(12)
    }

    private func summonButtons(_ theme: ThemePack) -> some View {
        // Kingdom slice 1: pulls charge gold (earned in play;
        // purchases disabled). The cost is on the button, and a
        // pull the player can't afford says so instead of failing
        // silently.
        let cost = game.mode == .offline ? game.local.summonCostGold : 0
        let gold = Int(game.snapshot?.resources[.gold]?.amount ?? 0)
        return VStack(spacing: 6) {
            HStack(spacing: 12) {
                ThemedButton(title: cost > 0 ? "Summon 1× — \(cost) gold" : "Summon 1×") {
                    Task { await doSummon(count: 1) }
                }
                .disabled(isSummoning || (cost > 0 && gold < cost))
                ThemedButton(title: cost > 0 ? "Summon 10× — \(cost * 10) gold" : "Summon 10×") {
                    Task { await doSummon(count: 10) }
                }
                .disabled(isSummoning || (cost > 0 && gold < cost * 10))
            }
            if cost > 0 {
                Text("You have \(gold) gold. Earn more from the mint, daily quests and frost dens.")
                    .font(.caption).foregroundColor(theme.textDim)
                    .accessibilityIdentifier("summon-cost-note")
            }
        }
    }

    @MainActor
    private func doSummon(count: Int) async {
        isSummoning = true
        defer { isSummoning = false }
        let got = await game.summon(count: count)
        if !got.isEmpty {
            results = got
            showResults = true
            SoundManager.shared.play(.summon)
            Haptics.success()
        }
    }

    /// The full roster (kingdom slice 1): every warden in the pool,
    /// owned in colour, unowned greyed at 0/1 — visible holes, the
    /// Tiles Survive collection gap. Owned duplicates collapse to
    /// the strongest instance per warden.
    private func commandersList(_ theme: ThemePack) -> some View {
        let rarities: [CommanderRarity] = [.epic, .rare, .common]
        let pool: [(name: String, rarity: CommanderRarity)] = rarities.flatMap { rarity in
            theme.commanderPool(rarity: rarity).map { (name: $0, rarity: rarity) }
        }
        // Strongest = level, then stars, then total skill levels (r3).
        func strength(_ c: Commander) -> (Int, Int, Int) {
            (c.level, c.stars, c.skills.reduce(0, +))
        }
        let ownedByKey: [String: Commander] = Dictionary(
            game.commanders.map { ($0.key, $0) },
            uniquingKeysWith: { a, b in strength(a) >= strength(b) ? a : b })
        let poolNames = Set(pool.map(\.name))
        let poolOwned = ownedByKey.keys.filter { poolNames.contains($0) }.count
        // Every owned instance stays reachable (r3): duplicates and
        // off-pool wardens list below the pool grid, never vanish.
        let extras = game.commanders.filter { c in
            !poolNames.contains(c.key) || ownedByKey[c.key]?.id != c.id
        }
        return VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: "Your wardens (\(poolOwned)/\(pool.count))")
            if game.commanders.isEmpty {
                Text("No wardens yet. Light the pyre above.").font(.caption).foregroundColor(theme.textDim)
            }
            // LANDSCAPE: wardens in two columns across the wide screen.
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                ForEach(pool, id: \.name) { entry in
                    if let c = ownedByKey[entry.name] {
                        Button(action: { selectedCommander = c }) {
                            HStack {
                                // Portrait hook: v2 character art drops in via theme art
                                // names; today this renders the rarity glyph fallback.
                                themedImage(theme.commanderPortrait(name: c.key),
                                            systemFallback: c.rarity == "epic" ? "crown.fill" : c.rarity == "rare" ? "medal.fill" : "shield.fill",
                                            size: 28)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                VStack(alignment: .leading) {
                                    Text(c.key).foregroundColor(theme.text)
                                    Text((theme.commanders.rarityFlavor[c.rarity] ?? "").capitalized + " • Lv \(c.level)")
                                        .font(.caption).foregroundColor(theme.textDim)
                                }
                                Spacer()
                                Text(String(repeating: "★", count: min(c.stars, 5)))
                                    .font(.caption).foregroundColor(theme.gold)
                            }
                            .padding(8)
                            .background(theme.surface)
                            .cornerRadius(10)
                        }
                        .accessibilityIdentifier("commander-row")
                    } else {
                        // The hole: greyed silhouette, rarity, 0/1.
                        HStack {
                            Image(systemName: entry.rarity == .epic ? "crown.fill"
                                  : entry.rarity == .rare ? "medal.fill" : "shield.fill")
                                .font(.system(size: 20)).foregroundColor(theme.textDim.opacity(0.45))
                                .frame(width: 28, height: 28)
                            VStack(alignment: .leading) {
                                Text(entry.name).foregroundColor(theme.textDim)
                                Text((theme.commanders.rarityFlavor[entry.rarity.rawValue] ?? "").capitalized
                                     + " • Not yet recruited")
                                    .font(.caption).foregroundColor(theme.textDim.opacity(0.8))
                                Text("Recruit at the pyre · tomes from frost dens")
                                    .font(.caption2).foregroundColor(theme.textDim.opacity(0.7))
                            }
                            Spacer()
                            Text("0/1").font(.caption).bold().foregroundColor(theme.textDim)
                                .monospacedDigit()
                        }
                        .padding(8)
                        .background(theme.surface.opacity(0.55))
                        .overlay(RoundedRectangle(cornerRadius: 10)
                            .stroke(theme.textDim.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                        .cornerRadius(10)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("commander-hole")
                        .accessibilityLabel("\(entry.name), not yet recruited, 0 of 1")
                    }
                }
            }
            if !extras.isEmpty {
                SectionTitle(text: "Also in your service")
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(extras) { c in
                        Button(action: { selectedCommander = c }) {
                            HStack {
                                themedImage(theme.commanderPortrait(name: c.key),
                                            systemFallback: "shield.fill", size: 28)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                VStack(alignment: .leading) {
                                    Text(c.key).foregroundColor(theme.text)
                                    Text("Lv \(c.level) • \(c.stars)★")
                                        .font(.caption).foregroundColor(theme.textDim)
                                }
                                Spacer()
                            }
                            .padding(8)
                            .background(theme.surface)
                            .cornerRadius(10)
                        }
                        .accessibilityIdentifier("commander-extra-row")
                    }
                }
            }
        }
    }
}

struct SummonResultsView: View {
    let results: [Commander]
    @Environment(\.dismiss) var dismiss
    var body: some View {
        let theme = ThemePack.active
        NavigationStack {
            List {
                ForEach(results) { c in
                    HStack {
                        themedImage(theme.commanderPortrait(name: c.key),
                                    systemFallback: c.rarity == "epic" ? "crown.fill" : "sparkles",
                                    size: 28)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        Text(c.key).font(.headline).foregroundColor(theme.text)
                        Spacer()
                        Text(c.rarity.capitalized).font(.caption)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(rarityColor(c.rarity, theme).opacity(0.2))
                            .foregroundColor(rarityColor(c.rarity, theme))
                            .cornerRadius(8)
                    }
                    .listRowBackground(theme.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .background(theme.background)
            .navigationTitle("New wardens!")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Welcome them") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func rarityColor(_ r: String, _ theme: ThemePack) -> Color {
        switch r {
        case "epic": return theme.gold
        case "rare": return theme.accent
        default: return theme.textDim
        }
    }
}

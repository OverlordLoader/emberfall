import SwiftUI

// MARK: - Shared UI helpers (all theme-driven)

/// Image from the theme's asset catalog, falling back to an SF Symbol when
/// the theme has no art for it (never blank, never a crash).
func themedImage(_ assetName: String?, systemFallback: String, size: CGFloat = 14) -> some View {
    Group {
        if let name = assetName, UIImage(named: name) != nil {
            Image(name).resizable().scaledToFit()
        } else {
            Image(systemName: systemFallback)
        }
    }
    .frame(width: size, height: size)
}

struct ResourceBar: View {
    @ObservedObject var game: GameState
    var body: some View {
        let theme = ThemePack.active
        HStack(spacing: 10) {
            ForEach(ResourceKind.allCases, id: \.self) { kind in
                if let r = game.snapshot?.resources[kind] {
                    VStack(spacing: 1) {
                        HStack(spacing: 3) {
                            themedImage(theme.resourceIcon(kind), systemFallback: kind.icon)
                            Text(short(r.interpolated))
                                .font(.caption2).bold()
                                .foregroundColor(theme.text)
                                // Never wrap a number mid-value ("580 /
                                // 0"): shrink it to fit instead (CI run
                                // 48302943892 city-hud).
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                        Text("/ \(short(r.cap))")
                            .font(.caption2)
                            .foregroundColor(theme.textDim)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            HStack(spacing: 3) {
                themedImage(theme.powerIcon(), systemFallback: "bolt.fill")
                Text("\(game.snapshot?.power ?? 0)")
                    .font(.caption2).bold().foregroundColor(theme.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 8)
        .background(theme.surface)
        .cornerRadius(10)
    }

    private func short(_ v: Double) -> String {
        if v >= 1_000_000 { return String(format: "%.1fM", v / 1_000_000) }
        if v >= 10_000 { return String(format: "%.1fK", v / 1_000) }
        return "\(Int(v))"
    }
}

/// Badge marking features that need the kingdom server.
struct ServerBadge: View {
    var body: some View {
        let theme = ThemePack.active
        Text("SERVER")
            .font(.caption2).bold()
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(theme.accentDeep)
            .foregroundColor(theme.accent)
            .cornerRadius(6)
    }
}

struct SectionTitle: View {
    let text: String
    var body: some View {
        let theme = ThemePack.active
        Text(text)
            .font(.headline)
            .foregroundColor(theme.text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
    }
}

struct CostLine: View {
    let cost: LevelCost
    var body: some View {
        let theme = ThemePack.active
        HStack(spacing: 8) {
            ForEach([("wood", cost.wood), ("stone", cost.stone), ("food", cost.food), ("gold", cost.gold)], id: \.0) { k, v in
                if v > 0, let kind = ResourceKind(rawValue: k) {
                    HStack(spacing: 2) {
                        themedImage(theme.resourceIcon(kind), systemFallback: kind.icon, size: 12)
                        Text(short(v)).font(.caption2)
                            .lineLimit(1)
                    }.foregroundColor(theme.textDim)
                }
            }
            Spacer()
            HStack(spacing: 2) {
                Image(systemName: "clock").font(.caption2)
                Text(fmtTime(cost.seconds)).font(.caption2)
            }.foregroundColor(theme.textDim)
        }
    }

    /// Compact costs so four-figure amounts never wrap mid-number in a row.
    private func short(_ v: Int) -> String {
        if v >= 1000 { return String(format: "%.1fK", Double(v) / 1000) }
        return "\(v)"
    }
}

func fmtTime(_ seconds: Int) -> String {    if seconds < 60 { return "\(seconds)s" }
    if seconds < 3600 { return "\(seconds / 60)m" }
    let h = seconds / 3600, m = (seconds % 3600) / 60
    return m == 0 ? "\(h)h" : "\(h)h \(m)m"
}

func fmtCountdown(to date: Date) -> String {
    let s = max(0, Int(date.timeIntervalSince(Date())))
    if s < 60 { return "\(s)s" }
    if s < 3600 { return "\(s / 60)m \(s % 60)s" }
    return "\(s / 3600)h \((s % 3600) / 60)m"
}

struct QueueRow: View {
    let queue: QueueView
    var onSpeedup: (() -> Void)?
    var onCancel: (() -> Void)?

    var body: some View {
        let theme = ThemePack.active
        HStack {
            Image(systemName: queue.kind == "build" ? "hammer.fill" : queue.kind == "train" ? "shield.fill" : "book.fill")
                .foregroundColor(theme.primary)
            VStack(alignment: .leading) {
                Text(queue.label).font(.subheadline).foregroundColor(theme.text)
                Text(fmtCountdown(to: queue.endsAt)).font(.caption).foregroundColor(theme.textDim)
                    .monospacedDigit()
            }
            Spacer()
            if let onSpeedup {
                Button("Speed up", action: onSpeedup)
                    .font(.caption).bold()
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(theme.primary)
                    .foregroundColor(.white)
                    .cornerRadius(8)
            }
            if let onCancel {
                Button(action: onCancel) {
                    Image(systemName: "xmark.circle").foregroundColor(theme.textDim)
                }
            }
        }
        .padding(8)
        .background(theme.surface)
        .cornerRadius(10)
    }
}

struct ThemedButton: View {
    let title: String
    var enabled: Bool = true
    var action: () -> Void
    var body: some View {
        let theme = ThemePack.active
        Button(action: action) {
            Text(title)
                .bold()
                .frame(maxWidth: .infinity)
                .padding()
                .background(enabled ? theme.primary : theme.surface2)
                .foregroundColor(enabled ? .white : theme.textDim)
                .cornerRadius(12)
        }
        .disabled(!enabled)
    }
}

/// Troop count wording (review addendum fix 6): the exact wording is
/// "1 troop" (lowercase) in sentences, "0 troops", "2 troops" — never
/// "1 troops". One central helper so no call site can get it wrong.
/// The parent brief's "1 Troop" (title case) is used only for
/// standalone title labels (capitalized: true); every sentence call
/// site uses the addendum's lowercase. There is no .xcstrings plural
/// catalog in this project yet; this helper is the single place to
/// swap in platform plural-aware localization when one is added.
func troopCountLabel(_ count: Int, capitalized: Bool = false) -> String {
    if count == 1 { return capitalized ? "1 Troop" : "1 troop" }
    return capitalized ? "\(count) Troops" : "\(count) troops"
}

/// Compact active-march strip (review §5.4): the army's route and
/// destination, visible on the map — one row per active march, with
/// the destination name and ETA. Shown only when a march exists, so
/// the map is full-width when nothing is marching.
struct MarchStripView: View {
    @EnvironmentObject var game: GameState

    var body: some View {
        let theme = ThemePack.active
        VStack(spacing: 4) {
            ForEach(game.marches) { march in
                HStack(spacing: 6) {
                    Image(systemName: "figure.march").foregroundColor(theme.gold)
                    Text("\(troopCountLabel(march.troops.values.reduce(0, +))) → \(destinationName(for: march))")
                        .font(.caption).bold().foregroundColor(theme.text)
                        .lineLimit(1)
                    Spacer()
                    Text(fmtCountdown(to: march.arrivesAt)).font(.caption).foregroundColor(theme.textDim).monospacedDigit()
                    if march.status == "marching" {
                        Button("Recall") {
                            Task { await game.recallMarch(id: march.id) }
                        }
                        .font(.caption).bold()
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(theme.surface2).foregroundColor(theme.text)
                        .cornerRadius(8)
                        .accessibilityIdentifier("march-recall-\(march.id)")
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(theme.surface).cornerRadius(8)
                .accessibilityIdentifier("active-march-strip")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(theme.panelColor.opacity(0.92))
    }

    private func destinationName(for march: MarchView) -> String {
        game.nodes.first { $0.x == march.tx && $0.y == march.ty }?.name
            ?? "(\(march.tx), \(march.ty))"
    }
}

// MARK: - Shared §5.4 top band (review addendum fix 2)
//
// The SAME 48pt band on the City and World Map tabs — city badge with
// AP, resource bar, streak chip, hero chip, Offline pill — so AP,
// streak and hero state are never hidden behind a side rail. The AP
// value is a button that opens the AP detail sheet (APBarView: cap +
// regen). The optional reports action adds the Reports button (World
// Map tab only). This is the band CityView used to build inline; it
// is shared so the two tabs can never drift apart again.

struct TopBandView: View {
    @EnvironmentObject var game: GameState
    let theme: ThemePack
    var onOpenWardens: () -> Void = {}
    var onOpenReports: (() -> Void)? = nil
    @State private var showAP = false

    var body: some View {
        HStack(spacing: 8) {
            cityBadge
            ResourceBar(game: game)
            streakChip
            heroChip
            if game.mode == .offline {
                Text("Offline").font(.caption2).bold()
                    .padding(.horizontal, 8).padding(.vertical, 6)
                    .background(theme.surface).foregroundColor(theme.textDim)
                    .cornerRadius(8)
                    .accessibilityIdentifier("city-offline-pill")
            }
            if let onOpenReports {
                Button(action: onOpenReports) {
                    Label("Reports", systemImage: "list.bullet")
                        .font(.caption).bold()
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(theme.surface).foregroundColor(theme.text)
                        .cornerRadius(10)
                }
                .accessibilityIdentifier("worldmap-reports")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 48)
        .background(theme.panelColor.opacity(0.92))
        .sheet(isPresented: $showAP) {
            VStack(spacing: 12) {
                APBarView()
                Button("Done") { showAP = false }
                    .font(.caption).bold()
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .background(theme.primary).foregroundColor(.white)
                    .cornerRadius(8)
            }
            .padding()
            .presentationDetents([.fraction(0.3)])
        }
    }

    /// The compact player/city badge: city name + Citadel level, with
    /// AP as a compact secondary value (review §5.4: "AP 90/100, Cap
    /// 100" — the cap lives in the AP detail sheet). The AP value is
    /// tappable; the Citadel level text is unchanged so existing
    /// assertions on it keep working.
    private var cityBadge: some View {
        let citadel = game.snapshot?.buildings.first { $0.type == .citadel }?.level ?? 1
        return HStack(spacing: 6) {
            Image(systemName: "crown.fill").foregroundColor(theme.gold)
            VStack(alignment: .leading, spacing: 0) {
                Text(game.snapshot?.cityName ?? theme.cityName)
                    .font(.caption).bold().foregroundColor(theme.text)
                HStack(spacing: 6) {
                    Text("Citadel Lv \(citadel)").font(.caption2).foregroundColor(theme.textDim)
                    Button(action: { showAP = true }) {
                        Text("AP \(game.actionPoints)/\(ActionPoints.cap)")
                            .font(.caption2).bold().foregroundColor(theme.gold)
                    }
                    .accessibilityIdentifier("city-ap")
                }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(theme.surface)
        .cornerRadius(10)
        .accessibilityIdentifier("city-badge")
    }

    private var streakChip: some View {
        let days = game.local.state.streakDays
        return HStack(spacing: 4) {
            Image(systemName: "flame.fill").foregroundColor(theme.primary)
            Text("\(days)").font(.caption).bold().foregroundColor(theme.text)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(theme.surface)
        .cornerRadius(10)
        .accessibilityIdentifier("city-streak")
    }

    /// The hero entry point, visible on the map (MAP-SPEC §5): the
    /// primary warden, or a recruit prompt when there is none.
    private var heroChip: some View {
        let primary = game.commanders.first { $0.id == game.marchPrimaryId }
            ?? game.commanders.first
        return Button(action: onOpenWardens) {
            HStack(spacing: 4) {
                Image(systemName: "sparkles").foregroundColor(theme.gold)
                if let c = primary {
                    Text("\(c.key) • Lv \(c.level)").font(.caption).bold().foregroundColor(theme.text)
                        // Truncate, never wrap or push the resource bar
                        // off the top band (CI run 48302943892 city-hud).
                        .lineLimit(1)
                } else {
                    Text("Recruit a Warden").font(.caption).bold().foregroundColor(theme.text)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(theme.surface)
            .cornerRadius(10)
        }
        .accessibilityIdentifier("city-hero-chip")
    }
}

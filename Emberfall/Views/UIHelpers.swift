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
    /// The resource whose detail sheet is open (full amount / cap /
    /// rate) — the band itself shows only the amount (review §6:
    /// the "/ cap" line is what truncated and widened the columns).
    @State private var detailKind: ResourceKind? = nil
    @State private var showDetail = false
    @State private var showPowerDetail = false

    var body: some View {
        let theme = ThemePack.active
        HStack(spacing: 4) {
            ForEach(ResourceKind.allCases, id: \.self) { kind in
                if let r = game.snapshot?.resources[kind] {
                    Button(action: { detailKind = kind; showDetail = true }) {
                        HStack(spacing: 2) {
                            themedImage(theme.resourceIcon(kind), systemFallback: kind.icon)
                            Text(short(r.interpolated))
                                .font(.caption).bold()
                                .foregroundColor(theme.text)
                                .lineLimit(1)
                                // The amount must never truncate to
                                // "58…": it is the value the player
                                // reads (CI 48514743370).
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                    .accessibilityIdentifier("resource-\(kind.rawValue)")
                    .accessibilityLabel("\(kind.rawValue.capitalized) \(short(r.interpolated))")
                }
            }
            Button(action: { showPowerDetail = true }) {
                HStack(spacing: 2) {
                    themedImage(theme.powerIcon(), systemFallback: "bolt.fill")
                    Text("\(game.snapshot?.power ?? 0)")
                        .font(.caption).bold().foregroundColor(theme.text)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .accessibilityIdentifier("resource-power")
            .accessibilityLabel("Power \(game.snapshot?.power ?? 0)")
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 6)
        .background(theme.surface)
        .cornerRadius(10)
        .sheet(isPresented: $showDetail) {
            if let kind = detailKind {
                ResourceDetailSheet(kind: kind)
            }
        }
        .sheet(isPresented: $showPowerDetail) {
            PowerDetailSheet()
        }
    }

    private func short(_ v: Double) -> String {
        if v >= 1_000_000 { return String(format: "%.1fM", v / 1_000_000) }
        if v >= 10_000 { return String(format: "%.1fK", v / 1_000) }
        return "\(Int(v))"
    }
}

/// A resource's full detail (v2 Priority 1): amount, capacity and
/// production rate — the band shows only the amount, the sheet shows
/// the rest. Presented from the resource's band slot.
struct ResourceDetailSheet: View {
    @EnvironmentObject var game: GameState
    @Environment(\.dismiss) var dismiss
    let kind: ResourceKind

    var body: some View {
        let theme = ThemePack.active
        let r = game.snapshot?.resources[kind]
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                themedImage(theme.resourceIcon(kind), systemFallback: kind.icon, size: 20)
                Text(kind.rawValue.capitalized).font(.title3).bold().foregroundColor(theme.text)
            }
            if let r {
                detailRow(label: "Amount", value: "\(Int(r.interpolated))", theme: theme)
                detailRow(label: "Capacity", value: "\(Int(r.cap))", theme: theme)
                detailRow(label: "Production", value: "+\(Int(r.ratePerSec * 3600))/hr", theme: theme)
            } else {
                Text("No stockpile yet.").foregroundColor(theme.textDim)
            }
            Button("Done") { dismiss() }
                .font(.caption).bold()
                .padding(.horizontal, 16).padding(.vertical, 8)
                .background(theme.primary).foregroundColor(.white)
                .cornerRadius(8)
        }
        .padding()
        .presentationDetents([.fraction(0.35)])
        .accessibilityIdentifier("resource-detail-\(kind.rawValue)")
    }

    private func detailRow(label: String, value: String, theme: ThemePack) -> some View {
        HStack {
            Text(label).foregroundColor(theme.textDim)
            Spacer()
            Text(value).bold().foregroundColor(theme.text).monospacedDigit()
        }
    }
}

/// Power's detail: a strength score, not a stockpile — no cap or rate.
struct PowerDetailSheet: View {
    @EnvironmentObject var game: GameState
    @Environment(\.dismiss) var dismiss

    var body: some View {
        let theme = ThemePack.active
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                themedImage(theme.powerIcon(), systemFallback: "bolt.fill", size: 20)
                Text("Power").font(.title3).bold().foregroundColor(theme.text)
            }
            HStack {
                Text("Power").foregroundColor(theme.textDim)
                Spacer()
                Text("\(game.snapshot?.power ?? 0)").bold().foregroundColor(theme.text).monospacedDigit()
            }
            Text("Power measures your kingdom's strength — buildings, troops and Wardens all raise it.")
                .font(.caption).foregroundColor(theme.textDim)
            Button("Done") { dismiss() }
                .font(.caption).bold()
                .padding(.horizontal, 16).padding(.vertical, 8)
                .background(theme.primary).foregroundColor(.white)
                .cornerRadius(8)
        }
        .padding()
        .presentationDetents([.fraction(0.35)])
        .accessibilityIdentifier("resource-detail-power")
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

/// Troop count wording (addendum §6(f)): the exact wording is
/// lowercase "1 troop" in sentences, "0 troops", "2 troops" — never
/// "1 troops", never title-cased sentence text. Plural-aware via the
/// app's Localizable.xcstrings (key "%lld troop", one/other
/// variations): the interpolation becomes the format key and the
/// variation follows the count. The fallback covers a missing
/// catalog: String(localized:) then returns the singular default for
/// any count, so pluralize by rule.
func troopCountLabel(_ count: Int) -> String {
    let localized = String(localized: "\(count) troop")
    if count != 1 && localized == "\(count) troop" { return "\(count) troops" }
    return localized
}

/// Compact active-march strip (review §5.4, v2 Priority 1): ONE row
/// for the most urgent march (earliest arrival) with its destination
/// name and ETA, plus "+N more" when more are out — never an
/// expanding extra band that eats the 294pt map viewport. Shown only
/// when a march exists. The identifier sits on the outer row with
/// children .contain, so the row is one element while Recall stays a
/// button.
struct MarchStripView: View {
    @EnvironmentObject var game: GameState

    var body: some View {
        let theme = ThemePack.active
        if let first = game.marches.sorted(by: { $0.arrivesAt < $1.arrivesAt }).first {
            HStack(spacing: 6) {
                Image(systemName: "figure.march").foregroundColor(theme.gold)
                Text("\(troopCountLabel(first.troops.values.reduce(0, +))) → \(destinationName(for: first))")
                    .font(.caption).bold().foregroundColor(theme.text)
                    .lineLimit(1)
                Text(fmtCountdown(to: first.arrivesAt)).font(.caption).foregroundColor(theme.textDim).monospacedDigit()
                if game.marches.count > 1 {
                    Text("+\(game.marches.count - 1) more").font(.caption2).foregroundColor(theme.textDim)
                }
                Spacer()
                if first.status == "marching" {
                    Button("Recall") {
                        Task { await game.recallMarch(id: first.id) }
                    }
                    .font(.caption).bold()
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(theme.surface2).foregroundColor(theme.text)
                    .cornerRadius(8)
                    .accessibilityIdentifier("march-recall-\(first.id)")
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(theme.surface.opacity(0.92))
            .cornerRadius(8)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("active-march-strip")
        }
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
    /// Opens the Settings tab (RootView owns the tab). The native tab
    /// bar is hidden on the City/World tabs, so this gear is the only
    /// remaining Settings access there (v2 Priority 1).
    var onOpenSettings: (() -> Void)? = nil
    @State private var showAP = false

    var body: some View {
        HStack(spacing: 4) {
            cityBadge
                // The badge must never be the item that compresses:
                // its level + AP texts truncated to "Citadel L…" /
                // "AP 90/1…" at World zoom (CI 48505294011). The
                // badge and the resource bar keep their full text;
                // the chips give way first.
                .layoutPriority(1)
            ResourceBar(game: game)
                // Same rule as the badge: the resource amounts must
                // read in full ("58.4K", not "58…", CI 48514743370),
                // so the bar sizes to its content and compresses
                // last — the chips give way before the numbers do.
                .layoutPriority(1)
            streakChip
            heroChip
            if game.mode == .offline {
                Text("Offline").font(.caption2).bold()
                    // Never wrap: it wrapped to "Offl / ine" when the
                    // band ran out of width (CI 48527379314).
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 6).padding(.vertical, 6)
                    .background(theme.surface).foregroundColor(theme.textDim)
                    .cornerRadius(8)
                    .accessibilityIdentifier("city-offline-pill")
            }
            if let onOpenReports {
                Button(action: onOpenReports) {
                    // Icon-only: the "Reports" label cost ~60pt and
                    // pushed the city badge into truncation.
                    Image(systemName: "list.bullet")
                        .font(.caption).bold()
                        .padding(.horizontal, 8).padding(.vertical, 6)
                        .background(theme.surface).foregroundColor(theme.text)
                        .cornerRadius(10)
                }
                .accessibilityIdentifier("worldmap-reports")
                .accessibilityLabel("Reports")
            }
            if let onOpenSettings {
                Button(action: onOpenSettings) {
                    Image(systemName: "gearshape.fill")
                        .font(.caption).bold()
                        .frame(width: 40, height: 40)
                        .background(theme.surface).foregroundColor(theme.text)
                        .cornerRadius(10)
                }
                .accessibilityIdentifier("city-settings")
                .accessibilityLabel("Settings")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 48)
        .background(theme.surface.opacity(0.92))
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
                    .fixedSize(horizontal: true, vertical: false)
                HStack(spacing: 6) {
                    // "Lv 3", not "Citadel Lv 3": the band is 750pt
                    // wide (landscape safe area) and the full label
                    // cost ~40pt the band does not have — with it,
                    // the streak number vanished and the Offline pill
                    // wrapped (CI 48527379314). The crown + city name
                    // above make "Lv 3" unambiguous: it is the
                    // Citadel level. The number still reads in full.
                    Text("Lv \(citadel)").font(.caption2).foregroundColor(theme.textDim)
                        .fixedSize(horizontal: true, vertical: false)
                    Button(action: { showAP = true }) {
                        Text("AP \(game.actionPoints)/\(ActionPoints.cap)")
                            .font(.caption2).bold().foregroundColor(theme.gold)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .accessibilityIdentifier("city-ap")
                }
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(theme.surface)
        .cornerRadius(10)
        .accessibilityIdentifier("city-badge")
    }

    private var streakChip: some View {
        let days = game.local.state.streakDays
        return HStack(spacing: 4) {
            Image(systemName: "flame.fill").foregroundColor(theme.primary)
            Text("\(days)").font(.caption).bold().foregroundColor(theme.text)
                // Never compress away: the streak number vanished
                // (flame only) when the band ran out of width
                // (CI 48527379314). The band now fits, and this
                // keeps the number visible if it ever gets tight.
                .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(theme.surface)
        .cornerRadius(10)
        .accessibilityIdentifier("city-streak")
    }

    /// The hero entry point, visible on the map (MAP-SPEC §5): the
    /// primary warden, or a recruit prompt when there is none. First
    /// name only ("Pyra • Lv 12") — the full "Pyra the Dawnkeeper"
    /// truncated the band (CI run 48420922600).
    private var heroChip: some View {
        let primary = game.commanders.first { $0.id == game.marchPrimaryId }
            ?? game.commanders.first
        return Button(action: onOpenWardens) {
            HStack(spacing: 4) {
                Image(systemName: "sparkles").foregroundColor(theme.gold)
                if let c = primary {
                    Text("\(firstName(c.key)) • Lv \(c.level)").font(.caption).bold().foregroundColor(theme.text)
                        // Never truncate: the hero level is a top-band
                        // value and must read in full ("Pyra • Lv 12",
                        // not "Pyra • …", CI 48521455055). The old
                        // lineLimit(1) truncation was to protect the
                        // resource bar, but the bar now has
                        // layoutPriority(1) and compresses last, so
                        // the chip can size to its content.
                        .fixedSize(horizontal: true, vertical: false)
                } else {
                    Text("Recruit a Warden").font(.caption).bold().foregroundColor(theme.text)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(theme.surface)
            .cornerRadius(10)
        }
        .accessibilityIdentifier("city-hero-chip")
    }

    private func firstName(_ key: String) -> String {
        String(key.split(separator: " ").first ?? Substring(key))
    }
}

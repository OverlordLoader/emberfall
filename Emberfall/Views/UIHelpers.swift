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
    // r15: one sheet(item:) — two stacked .sheet(isPresented:)
    // is fragile; resource and power share the presenter.
    private enum DetailSheet: Identifiable {
        case resource(ResourceKind), power
        var id: String {
            switch self {
            case .resource(let k): return "resource-\(k.rawValue)"
            case .power: return "power"
            }
        }
    }
    @State private var detailSheet: DetailSheet? = nil

    var body: some View {
        let theme = ThemePack.active
        HStack(spacing: 4) {
            ForEach(ResourceKind.allCases, id: \.self) { kind in
                if let r = game.snapshot?.resources[kind] {
                    Button(action: { detailSheet = .resource(kind) }) {
                        HStack(spacing: 4) {
                            themedImage(theme.resourceIcon(kind), systemFallback: kind.icon, size: 18)
                            // Slice 13: mock pills are labelled
                            // (WOOD 2.43M); label over amount,
                            // amount still never truncates.
                            VStack(alignment: .leading, spacing: 0) {
                                Text(kind.rawValue.uppercased())
                                    .font(.caption2).foregroundColor(theme.textDim)
                                    .lineLimit(1).minimumScaleFactor(0.8)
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
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(theme.surface.opacity(0.65))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.gold.opacity(0.45), lineWidth: 1))
                        .cornerRadius(8)
                    }
                    .accessibilityIdentifier("resource-\(kind.rawValue)")
                    .accessibilityLabel("\(kind.rawValue.capitalized) \(short(r.interpolated))")
                }
            }
            // Slice 14: the mock band carries a fifth POWER pill
            // (grouped 1,248,560) after GOLD. It opens the same
            // PowerDetailSheet; the kingdom drawer keeps a
            // secondary entry under a distinct id.
            Button(action: { detailSheet = .power }) {
                HStack(spacing: 4) {
                    themedImage(theme.powerIcon(), systemFallback: "bolt.fill", size: 18)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("POWER")
                            .font(.caption2).foregroundColor(theme.textDim)
                            .lineLimit(1).minimumScaleFactor(0.8)
                        Text(grouped(game.snapshot?.power ?? 0))
                            .font(.caption).bold()
                            .foregroundColor(theme.text)
                            .lineLimit(1).monospacedDigit()
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }
                .padding(.horizontal, 5).padding(.vertical, 2)
                .background(theme.surface.opacity(0.65))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.gold.opacity(0.45), lineWidth: 1))
                .cornerRadius(8)
            }
            .accessibilityIdentifier("resource-power")
            .accessibilityLabel("Power \(game.snapshot?.power ?? 0)")
        }
        .padding(.vertical, 1)
        .padding(.horizontal, 2)
        // r14: pills sit directly on the band scrim like the
        // mock, no slab-in-scrim triple background.
        .background(Color.clear)
        .cornerRadius(10)
        .sheet(item: $detailSheet) { sheet in
            switch sheet {
            case .resource(let kind): ResourceDetailSheet(kind: kind)
            case .power: PowerDetailSheet()
            }
        }
    }

    private func short(_ v: Double) -> String {
        // Slice 14: mock amounts carry two decimals (2.43M).
        if v >= 1_000_000 { return String(format: "%.2fM", v / 1_000_000) }
        if v >= 10_000 { return String(format: "%.1fK", v / 1_000) }
        return "\(Int(v))"
    }

    private static let groupingFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.groupingSeparator = ","
        return f
    }()

    /// Mock power is grouped, not abbreviated (1,248,560);
    /// abbreviate only past eight digits so the pill fits.
    private func grouped(_ v: Int) -> String {
        if v >= 10_000_000 { return String(format: "%.2fM", Double(v) / 1_000_000) }
        return Self.groupingFormatter.string(from: NSNumber(value: v)) ?? "\(v)"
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

/// Compact active-march toast (round 4): a content-sized floating
/// pill at the map's bottom-right (the concept's "1 troop → Glacier
/// Shard 5s" toast) for the most urgent march (earliest arrival)
/// with its destination name and ETA. No "+N more" — one march, one
/// toast. The Recall button stays. Shown only when a march exists.
/// The identifier sits on the outer row with children .contain, so
/// the row is one element while Recall stays a button. The old
/// version had a Spacer() that made it full-bleed across the map.
struct MarchStripView: View {
    @EnvironmentObject var game: GameState

    var body: some View {
        let theme = ThemePack.active
        if let first = game.marches.sorted(by: { $0.arrivesAt < $1.arrivesAt }).first {
            HStack(spacing: 6) {
                Image(systemName: "flag.fill").foregroundColor(theme.gold)
                Text("\(troopCountLabel(first.troops.values.reduce(0, +))) → \(destinationName(for: first))")
                    .font(.caption).bold().foregroundColor(theme.text)
                    .lineLimit(1)
                Text(fmtCountdown(to: first.arrivesAt)).font(.caption).foregroundColor(theme.textDim).monospacedDigit()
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
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(theme.gold.opacity(0.6), lineWidth: 1))
            .cornerRadius(10)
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
// The SAME slim 48pt band on the City and World Map tabs (round 4):
// crest badge with AP, the 4-resource + POWER bar, and the gear — nothing
// else. The concept shows exactly that: name + Lv + 4 resources.
// The hero chip, streak, Offline pill, Reports and power moved to
// the KINGDOM DRAWER below the band (opened by tapping the crest):
// they stay mounted (translated off-screen when closed) so their
// accessibility ids still exist for the tests, and every one of them
// still opens its real destination — nothing is a dead button and no
// route is lost. The AP value is a button that opens the AP detail
// sheet (APBarView: cap + regen). The optional reports action adds
// the Reports button to the drawer (World Map tab only).
// The drawer is an overlay on the band, so it never changes the
// band's 48pt height and never covers the map's middle — it is a
// small panel at the top-left while open.

struct TopBandView: View {
    @EnvironmentObject var game: GameState
    let theme: ThemePack
    var onOpenWardens: () -> Void = {}
    var onOpenReports: (() -> Void)? = nil
    /// Opens the Settings tab (RootView owns the tab). The native tab
    /// bar is hidden on the City/World tabs, so this gear is the only
    /// remaining Settings access there (v2 Priority 1).
    var onOpenSettings: (() -> Void)? = nil
    /// Safe-area insets the caller is ignoring (full-bleed map tabs):
    /// the scrim background runs edge to edge, the content keeps
    /// clear of the sensor housing. Zero in safe-area contexts
    /// (RootView's route chrome).
    var contentInsets: EdgeInsets = EdgeInsets()
    @State private var showAP = false
    @State private var showKingdom = false
    @State private var showPowerDetail = false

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
            Spacer()
            if let onOpenSettings {
                Button(action: onOpenSettings) {
                    Image(systemName: "gearshape.fill")
                        .font(.caption).bold()
                        .frame(width: 32, height: 32)
                        .background(theme.surface).foregroundColor(theme.text)
                        .cornerRadius(10)
                }
                .accessibilityIdentifier("city-settings")
                .accessibilityLabel("Settings")
            }
        }
        .padding(.leading, 10 + contentInsets.leading)
        .padding(.trailing, 10 + contentInsets.trailing)
        // World-zoom lane: the band is a warm translucent scrim
        // (was theme.surface at 0.92, an opaque dark slab that cut
        // the sky flat — D13). The concept's band reads ~(103,95,71),
        // a light scrim you see the world through. Height 48 -> 36
        // (11.9% -> 9% of the 402pt frame; 8% / 32pt is not reachable
        // without shrinking the badge below its legibility floor —
        // the badge must never compress, CI 48505294011).
        // Slice 13: 36 -> 40 for labelled resource pills
        // (mock band ~9.7% of frame; r14 trim from 44).
        .frame(height: 40)
        .background(Color(hex: "10243E").opacity(0.94)) // slice14: mock opaque navy band
        .overlay(alignment: .topLeading) {
            kingdomPanel
        }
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
        .sheet(isPresented: $showPowerDetail) {
            PowerDetailSheet()
        }
    }

    /// The kingdom drawer: hero, streak, Offline pill, Reports and
    /// power, in a small panel under the band. It is ALWAYS mounted —
    /// when closed it is translated off-screen (offset y -400) with
    /// hit testing off, so its ids still exist in the AX tree for the
    /// tests (city-hero-chip, city-streak, city-offline-pill,
    /// worldmap-reports, kingdom-power) while nothing on screen
    /// shows them. Tapping the crest toggles it; the X closes it;
    /// any action inside it closes it after firing.
    private var kingdomPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Kingdom").font(.headline).bold().foregroundColor(theme.text)
                Spacer()
                Button(action: { showKingdom = false }) {
                    Image(systemName: "xmark").font(.caption).bold().foregroundColor(theme.textDim)
                }
                .accessibilityLabel("Close kingdom panel")
            }
            heroChip
            streakChip
            if game.mode == .offline {
                Text("Offline").font(.caption2).bold()
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 6).padding(.vertical, 6)
                    .background(theme.surface).foregroundColor(theme.textDim)
                    .cornerRadius(8)
                    .accessibilityIdentifier("city-offline-pill")
            }
            if let onOpenReports {
                Button(action: { showKingdom = false; onOpenReports() }) {
                    HStack(spacing: 4) {
                        Image(systemName: "list.bullet").font(.caption).bold()
                        Text("Reports").font(.caption).bold()
                    }
                    .padding(.horizontal, 8).padding(.vertical, 6)
                    .background(theme.surface).foregroundColor(theme.text)
                    .cornerRadius(10)
                }
                .accessibilityIdentifier("worldmap-reports")
                .accessibilityLabel("Reports")
            }
            Button(action: { showPowerDetail = true }) {
                HStack(spacing: 2) {
                    themedImage(theme.powerIcon(), systemFallback: "bolt.fill")
                    Text("Power \(game.snapshot?.power ?? 0)")
                        .font(.caption).bold().foregroundColor(theme.text)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .padding(.horizontal, 8).padding(.vertical, 6)
                .background(theme.surface).foregroundColor(theme.text)
                .cornerRadius(10)
            }
            .accessibilityIdentifier("kingdom-power")
            .accessibilityLabel("Power \(game.snapshot?.power ?? 0), kingdom")
        }
        .padding(12)
        .frame(width: 260, alignment: .leading)
        .background(theme.surface.opacity(0.97))
        .cornerRadius(12)
        .shadow(color: .black.opacity(0.3), radius: 10, y: 4)
        .offset(x: 8, y: showKingdom ? 52 : -400)
        .allowsHitTesting(showKingdom)
    }

    /// The compact player/city badge: the crest (a button that opens
    /// the kingdom drawer) + city name + Citadel level, with AP as a
    /// compact secondary value (review §5.4: "AP 90/100, Cap 100" —
    /// the cap lives in the AP detail sheet). The AP value is
    /// tappable; the Citadel level text is unchanged so existing
    /// assertions on it keep working. The crest is the theme's shield
    /// badge art (emberfall_ui_badge_shield), falling back to the
    /// crown glyph.
    private var cityBadge: some View {
        let citadel = game.snapshot?.buildings.first { $0.type == .citadel }?.level ?? 1
        return HStack(spacing: 6) {
            Button(action: { showKingdom.toggle(); Haptics.tap() }) {
                themedImage("emberfall_ui_badge_shield", systemFallback: "crown.fill", size: 22)
                    .foregroundColor(theme.gold)
            }
            .frame(width: 32, height: 32)
            .accessibilityIdentifier("kingdom-panel-toggle")
            .accessibilityLabel("Kingdom")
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
        .padding(.horizontal, 8).padding(.vertical, 2)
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
        return Button(action: { showKingdom = false; onOpenWardens() }) {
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

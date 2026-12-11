import SwiftUI

/// Daily hearth-quests, the 7-day welcome track, and the inventory
/// (speedups). Generous by design: no streaks to break, missed days never
/// expire.
struct QuestsView: View {
    @EnvironmentObject var game: GameState

    var body: some View {
        let theme = ThemePack.active
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    SectionTitle(text: theme.quests.title)
                    Text(theme.quests.subtitle).font(.caption).foregroundColor(theme.textDim)
                    // LANDSCAPE: daily quests in two columns across the wide screen.
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())],
                              alignment: .leading, spacing: 8) {
                        ForEach(game.quests) { q in
                            questRow(q, theme)
                        }
                    }
                    SectionTitle(text: "Wall banners")
                    Text("Earned from daily milestones — never sold. Preview flies on your own walls.")
                        .font(.caption).foregroundColor(theme.textDim)
                    bannerList(theme)
                    SectionTitle(text: theme.welcome.title)
                    Text(theme.welcome.subtitle).font(.caption).foregroundColor(theme.textDim)
                    welcomeTrack(theme)
                    SectionTitle(text: "Inventory")
                    inventoryList(theme)
                }
                .padding()
            }
            .background(theme.background)
            .navigationTitle("Quests")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func questRow(_ q: Quest, _ theme: ThemePack) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(q.title).foregroundColor(theme.text)
                ProgressView(value: Double(q.progress), total: Double(max(1, q.target)))
                    .tint(theme.primary)
                    .frame(width: 140)
            }
            Spacer()
            if q.claimed {
                Image(systemName: "checkmark.circle.fill").foregroundColor(theme.success)
            } else if q.progress >= q.target {
                Button(theme.quests.claim) {
                    Task { await game.claimQuest(id: q.id) }
                    SoundManager.shared.play(.coin)
                }
                .font(.caption).bold()
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(theme.gold).foregroundColor(.black)
                .cornerRadius(8)
                .accessibilityIdentifier("claim-quest-\(q.id)")
            } else {
                Text("\(q.progress)/\(q.target)").font(.caption).foregroundColor(theme.textDim)
            }
        }
        .padding(10)
        .background(theme.surface)
        .cornerRadius(10)
    }

    private func welcomeTrack(_ theme: ThemePack) -> some View {
        VStack(spacing: 8) {
            ForEach(game.welcomeDays) { day in
                HStack {
                    Text("Day \(day.id)").bold().foregroundColor(theme.text).frame(width: 60, alignment: .leading)
                    Text(day.reward.map { "\($0.key) ×\($0.value)" }.joined(separator: ", "))
                        .font(.caption).foregroundColor(theme.textDim)
                    Spacer()
                    if day.claimed {
                        Image(systemName: "checkmark.circle.fill").foregroundColor(theme.success)
                    } else if day.available {
                        Button(theme.quests.claim) {
                            Task { await game.claimWelcome(day: day.id) }
                            SoundManager.shared.play(.coin)
                        }
                        .font(.caption).bold()
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(theme.primary).foregroundColor(.white)
                        .cornerRadius(8)
                        .accessibilityIdentifier("claim-welcome-\(day.id)")
                    } else {
                        Image(systemName: "lock.fill").foregroundColor(theme.textDim)
                    }
                }
                .padding(10)
                .background(theme.surface)
                .cornerRadius(10)
            }
        }
    }

/// Kingdom slice 5: earned banner loop — milestone stated,
    /// preview on a wall segment, equip persists on the real
    /// walls (WorldMapView pennants). Locked banners show the
    /// requirement, never a price.
    private func bannerList(_ theme: ThemePack) -> some View {
        VStack(spacing: 8) {
            ForEach(EarnedCosmetics.catalog) { banner in
                let unlocked = game.unlockedBanners.contains(banner.id)
                let equipped = game.equippedBanner == banner.id
                HStack(spacing: 12) {
                    BannerWallPreview(banner: banner, dimmed: !unlocked)
                        .frame(width: 120, height: 44)
                        .accessibilityIdentifier("banner-preview-\(banner.id)")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(banner.name).bold().foregroundColor(theme.text)
                        Text(unlocked ? (equipped ? "Flying on your walls" : "Earned")
                                      : banner.requirement)
                            .font(.caption).foregroundColor(theme.textDim)
                            .accessibilityIdentifier("banner-state-\(banner.id)")
                    }
                    Spacer()
                    if equipped {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundColor(theme.success)
                    } else if unlocked {
                        Button("Equip") { game.equipBanner(banner.id) }
                            .font(.caption).bold()
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(theme.primary).foregroundColor(.white)
                            .cornerRadius(8)
                            .accessibilityIdentifier("equip-\(banner.id)")
                    } else {
                        Image(systemName: "lock.fill").foregroundColor(theme.textDim)
                    }
                }
                .padding(10)
                .background(theme.surface)
                .cornerRadius(10)
            }
            if game.equippedBanner != nil {
                Button("Plain walls") { game.equipBanner(nil) }
                    .font(.caption).foregroundColor(theme.textDim)
                    .accessibilityIdentifier("equip-none")
            }
        }
    }

    private func inventoryList(_ theme: ThemePack) -> some View {
        VStack(spacing: 8) {
            if game.inventory.isEmpty {
                Text("Empty. Speedups come from daily quests, the welcome track, and the shop.")
                    .font(.caption).foregroundColor(theme.textDim)
            }
            ForEach(game.inventory) { item in
                HStack {
                    Image(systemName: "timer.fill").foregroundColor(theme.gold)
                    VStack(alignment: .leading) {
                        Text(item.name).foregroundColor(theme.text)
                        Text(item.description).font(.caption).foregroundColor(theme.textDim)
                    }
                    Spacer()
                    Text("×\(item.qty)").bold().foregroundColor(theme.text)
                }
                .padding(10)
                .background(theme.surface)
                .cornerRadius(10)
            }
        }
    }
}

/// A wall segment with the banner's pennants — the same cloth/
/// trim the real walls fly, so the preview is the product.
struct BannerWallPreview: View {
    let banner: EarnedCosmetics.Banner
    var dimmed: Bool = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            // Stone wall segment with crenellations.
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    ForEach(0..<6, id: \.self) { _ in
                        Rectangle().fill(Color(hex: "8A8378"))
                            .frame(width: 12, height: 8)
                    }
                }
                Rectangle().fill(Color(hex: "6E675C")).frame(height: 26)
            }
            .offset(y: 14)
            // Pennants on poles above the wall.
            HStack(spacing: 22) {
                ForEach(0..<3, id: \.self) { _ in
                    ZStack(alignment: .topLeading) {
                        Rectangle().fill(Color(hex: "4A3A28"))
                            .frame(width: 2, height: 30)
                        PennantShape()
                            .fill(Color(hex: banner.clothHex))
                            .overlay(PennantShape().stroke(
                                Color(hex: banner.trimHex), lineWidth: 1))
                            .frame(width: 20, height: 11)
                            .offset(x: 2, y: 1)
                    }
                }
            }
            .padding(.leading, 10)
        }
        .opacity(dimmed ? 0.45 : 1)
        .accessibilityHidden(true)
    }
}

/// Triangular pennant, hoist at the left.
struct PennantShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

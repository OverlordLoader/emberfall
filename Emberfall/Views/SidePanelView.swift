import SwiftUI

// MARK: - Landscape foundation (JOB ZERO)
//
// The city side panel: quest/progress, next unlock, streak, and economy
// visible DURING play — not buried in a sheet. This is the hook the feel
// test requires: a quest telling you what to do next must be on screen
// while you play. Every row is real state, never a placeholder.

struct SidePanelView: View {
    @EnvironmentObject var game: GameState
    /// Opens the Quests tab when the quest card is tapped.
    var onOpenQuests: () -> Void = {}

    var body: some View {
        let theme = ThemePack.active
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                questCard(theme)
                unlockCard(theme)
                streakCard(theme)
                economyCard(theme)
            }
            .padding(8)
        }
        .background(theme.surface)
        .cornerRadius(14)
        .accessibilityIdentifier("side-panel")
    }

    /// The current daily quest: what to do next, with progress.
    private func questCard(_ theme: ThemePack) -> some View {
        let next = game.quests.first { !$0.claimed && $0.progress < $0.target }
        let done = game.quests.filter { $0.claimed }.count
        return Button(action: onOpenQuests) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "scroll.fill").foregroundColor(theme.primary)
                    Text("What to do next").font(.caption).bold().foregroundColor(theme.text)
                    Spacer()
                    Text("\(done)/\(game.quests.count) done").font(.caption2).foregroundColor(theme.textDim)
                }
                if let q = next {
                    Text(q.title).font(.subheadline).bold().foregroundColor(theme.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    ProgressView(value: Double(q.progress), total: Double(max(1, q.target)))
                        .tint(theme.primary)
                    Text("\(q.progress)/\(q.target) • Reward: 150 gold, 100 wood, 1 speedup")
                        .font(.caption2).foregroundColor(theme.textDim)
                } else {
                    Text("All daily quests done — nice.")
                        .font(.subheadline).foregroundColor(theme.success)
                }
            }
            .padding(10)
            .background(theme.background)
            .cornerRadius(10)
        }
        .accessibilityIdentifier("side-panel-quest")
    }

    /// The nearest unlock: troop tier gate, next research, or Citadel level.
    private func unlockCard(_ theme: ThemePack) -> some View {
        let unlock = game.local.nextUnlock()
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "lock.open.fill").foregroundColor(theme.gold)
                Text("Next unlock").font(.caption).bold().foregroundColor(theme.text)
            }
            Text(unlock.title).font(.subheadline).bold().foregroundColor(theme.text)
            Text(unlock.detail).font(.caption2).foregroundColor(theme.textDim)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(theme.background)
        .cornerRadius(10)
        .accessibilityIdentifier("side-panel-unlock")
    }

    /// Daily login streak. Warm, never punishing: a missed day just
    /// restarts the count — nothing is lost, nothing expires.
    private func streakCard(_ theme: ThemePack) -> some View {
        let days = game.local.state.streakDays
        return HStack(spacing: 8) {
            Image(systemName: "flame.fill").foregroundColor(theme.primary)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(days)-day streak").font(.subheadline).bold().foregroundColor(theme.text)
                Text("Come back tomorrow to keep it warm.")
                    .font(.caption2).foregroundColor(theme.textDim)
            }
            Spacer()
        }
        .padding(10)
        .background(theme.background)
        .cornerRadius(10)
        .accessibilityIdentifier("side-panel-streak")
    }

    /// What the kingdom earns per hour, from real production rates.
    /// A 2x2 strip of icon + rate so the card stays short enough to peek
    /// into view without scrolling the panel.
    private func economyCard(_ theme: ThemePack) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "chart.line.uptrend.xyaxis").foregroundColor(theme.primary)
                Text("Economy").font(.caption).bold().foregroundColor(theme.text)
            }
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                ForEach(ResourceKind.allCases, id: \.self) { kind in
                    if let r = game.local.state.resources[kind.rawValue], r.ratePerSec > 0 {
                        HStack(spacing: 4) {
                            themedImage(theme.resourceIcon(kind), systemFallback: kind.icon, size: 14)
                            Text("+\(compact(r.ratePerSec * 3600))/hr")
                                .font(.caption).bold().foregroundColor(theme.success)
                                .monospacedDigit()
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(theme.background)
        .cornerRadius(10)
        .accessibilityIdentifier("side-panel-economy")
    }

    private func compact(_ v: Double) -> String {
        if v >= 1_000_000 { return String(format: "%.1fM", v / 1_000_000) }
        if v >= 10_000 { return String(format: "%.1fK", v / 1_000) }
        return "\(Int(v))"
    }
}

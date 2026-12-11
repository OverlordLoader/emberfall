import SwiftUI

// MARK: - Retention Package A views (MATCH 1-4)
//
// QueuesView: every queue on one screen with timers + the warm
// "keep every queue busy" nudge. APBarView: the Action Points bar.
// CounterLegendView: the troop counter triangle, shown wherever troops
// are picked. CommanderDetailView: levels, stars, skills, talents, roles.

struct QueuesView: View {
    @EnvironmentObject var game: GameState
    @Environment(\.dismiss) private var dismiss
    @State private var showTrain = false
    @State private var showResearch = false

    var body: some View {
        let theme = ThemePack.active
        NavigationStack {
            ScrollView {
                // LANDSCAPE: build + research on the left, training +
                // quick actions on the right.
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 12) {
                        nudgeCard(theme)
                        SectionTitle(text: "Build queue (\(slotReadout(.build)))")
                        queueList(game.snapshot?.buildQueues ?? [], theme, empty: "Build queue is free — raise a building and it will appear here.")
                        SectionTitle(text: "Research queue (\(slotReadout(.research)))")
                        if game.mode == .offline, let q = game.local.state.researchQueue {
                            QueueRow(queue: QueueView(id: q.id, kind: "research", label: q.label,
                                                      endsAt: q.endsAt, startsAt: q.startsAt),
                                     onSpeedup: { Task { await game.speedup(queueId: q.id) } })
                        } else {
                            emptyRow("Academy bench is free — start a discovery and it will appear here.", theme)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    VStack(alignment: .leading, spacing: 12) {
                        SectionTitle(text: "Training queue (\(slotReadout(.train)))")
                        queueList(game.snapshot?.trainQueues ?? [], theme, empty: "Barracks is idle — train some troops and they will appear here.")
                        SectionTitle(text: "Start something")
                        HStack(spacing: 12) {
                            Button(action: { showTrain = true }) {
                                Label("Train", systemImage: "shield.fill")
                                    .frame(maxWidth: .infinity).padding()
                                    .background(theme.surface).foregroundColor(theme.text)
                                    .cornerRadius(12)
                            }
                            .accessibilityIdentifier("queues-train")
                            Button(action: { showResearch = true }) {
                                Label("Research", systemImage: "book.fill")
                                    .frame(maxWidth: .infinity).padding()
                                    .background(theme.surface).foregroundColor(theme.text)
                                    .cornerRadius(12)
                            }
                            .accessibilityIdentifier("queues-research")
                        }
                        if game.mode == .online {
                            Text("Queues shown here are from your offline realm. This server does not report them yet.")
                                .font(.caption).foregroundColor(theme.textDim)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .padding()
            }
            .background(theme.background)
            .navigationTitle("Queues")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                        .accessibilityIdentifier("queues-done")
                }
            }
            .sheet(isPresented: $showTrain) { TrainSheet() }
            .sheet(isPresented: $showResearch) { ResearchSheet() }
        }
    }

    /// Busy/total slot readout per queue kind (slice 1: counts
    /// live here in the sheet, not in new permanent chrome).
    private func slotReadout(_ kind: QueueSlots.Kind) -> String {
        game.queueSlotStates.first { $0.kind == kind }?.readout ?? "0/1"
    }

    /// Warm nudge, never a punishment: idle queues are an invitation.
    private func nudgeCard(_ theme: ThemePack) -> some View {
        let idle = game.mode == .offline ? game.local.idleQueueNudges() : []
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "flame.fill").foregroundColor(theme.primary)
                Text("Keep every queue busy").font(.headline).foregroundColor(theme.text)
            }
            if idle.isEmpty {
                Text("Every queue is working — your city never sleeps. Nice.")
                    .font(.caption).foregroundColor(theme.success)
            } else {
                Text("Your city grows while every queue works. Right now:")
                    .font(.caption).foregroundColor(theme.textDim)
                ForEach(idle, id: \.self) { line in
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles").font(.caption2).foregroundColor(theme.gold)
                        Text(line).font(.caption).foregroundColor(theme.text)
                    }
                }
            }
        }
        .padding()
        .background(theme.surface)
        .cornerRadius(12)
        .accessibilityIdentifier("queues-nudge")
    }

    private func queueList(_ queues: [QueueView], _ theme: ThemePack, empty: String) -> some View {
        VStack(spacing: 8) {
            if queues.isEmpty {
                emptyRow(empty, theme)
            }
            ForEach(queues) { q in
                QueueRow(queue: q, onSpeedup: game.mode == .offline || q.kind == "build" ? {
                    Task { await game.speedup(queueId: q.id) }
                } : nil, onCancel: q.kind == "build" ? {
                    Task { await game.cancelBuild(queueId: q.id) }
                } : nil)
            }
        }
    }

    private func emptyRow(_ text: String, _ theme: ThemePack) -> some View {
        Text(text).font(.caption).foregroundColor(theme.textDim)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10).background(theme.surface).cornerRadius(10)
    }
}

// MARK: - Action Points bar (MATCH 4)

struct APBarView: View {
    @EnvironmentObject var game: GameState

    var body: some View {
        let theme = ThemePack.active
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "bolt.fill").foregroundColor(theme.gold)
                Text("Action Points").font(.caption).bold().foregroundColor(theme.text)
                Spacer()
                Text("\(game.actionPoints) / \(ActionPoints.cap) AP")
                    .font(.caption).bold().foregroundColor(theme.text)
                    .monospacedDigit()
                    .accessibilityIdentifier("ap-bar")
                Text(game.apFullInSeconds <= 0 ? "Full" : "Full in \(fmtCountdown(to: Date().addingTimeInterval(game.apFullInSeconds)))")
                    .font(.caption2).foregroundColor(theme.textDim)
                    .monospacedDigit()
            }
            ProgressView(value: Double(game.actionPoints), total: Double(ActionPoints.cap))
                .tint(theme.gold)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 8)
        .background(theme.surface)
        .cornerRadius(10)
    }
}

// MARK: - Troop counter triangle (MATCH 3)

struct CounterLegendView: View {
    var body: some View {
        let theme = ThemePack.active
        VStack(alignment: .leading, spacing: 6) {
            Text("Who beats who").font(.headline).foregroundColor(theme.text)
            ForEach(TroopType.allCases, id: \.self) { type in
                let def = theme.troop(type)
                let strong = TroopCounters.strongAgainst(type)
                let weak = TroopCounters.weakAgainst(type)
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: def.icon).foregroundColor(theme.primary).frame(width: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(def.name).font(.caption).bold().foregroundColor(theme.text)
                        Text("beats \(theme.troop(strong).name) • loses to \(theme.troop(weak).name)")
                            .font(.caption).foregroundColor(theme.textDim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Text("Siege engines smash fortified dens but cavalry runs them down.")
                .font(.caption2).foregroundColor(theme.textDim)
        }
        .padding(10)
        .background(theme.surface)
        .cornerRadius(10)
        .accessibilityIdentifier("counter-legend")
    }
}

// MARK: - Commander detail (MATCH 2)

struct CommanderDetailView: View {
    @EnvironmentObject var game: GameState
    let commander: Commander
    @Environment(\.dismiss) var dismiss

    private var live: Commander {
        game.commanders.first { $0.id == commander.id } ?? commander
    }

    var body: some View {
        let theme = ThemePack.active
        let cap = CommanderProgression.levelCap(stars: live.stars)
        let xpNeed = CommanderProgression.xpForLevel(live.level)
        NavigationStack {
            ScrollView {
                // LANDSCAPE: identity + XP + role + march slot on the
                // left, skills + talents on the right.
                HStack(alignment: .top, spacing: 14) {
                    VStack(alignment: .leading, spacing: 14) {
                        header(theme, cap: cap)
                        xpSection(theme, xpNeed: xpNeed, cap: cap)
                        roleSection(theme)
                        marchSection(theme)
                    }
                    .frame(maxWidth: .infinity)
                    VStack(alignment: .leading, spacing: 14) {
                        skillsSection(theme)
                        talentsSection(theme)
                    }
                    .frame(maxWidth: .infinity)
                }
                .padding()
            }
            .background(theme.background)
            .navigationTitle(live.key)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
    }

    private func header(_ theme: ThemePack, cap: Int) -> some View {
        HStack(spacing: 12) {
            themedImage(theme.commanderPortrait(name: live.key),
                        systemFallback: live.rarity == "epic" ? "crown.fill" : live.rarity == "rare" ? "medal.fill" : "shield.fill",
                        size: 56)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 2) {
                Text(live.key).font(.title3).bold().foregroundColor(theme.text)
                Text("\(live.rarity.capitalized) • \(String(repeating: "★", count: min(live.stars, 5)))")
                    .font(.caption).foregroundColor(theme.gold)
                Text("Level cap Lv \(cap) at \(live.stars)★")
                    .font(.caption).foregroundColor(theme.textDim)
                    .accessibilityIdentifier("commander-level-cap")
            }
            Spacer()
        }
        .padding(10).background(theme.surface).cornerRadius(12)
    }

    private func xpSection(_ theme: ThemePack, xpNeed: Int, cap: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Level \(live.level)").font(.headline).foregroundColor(theme.text)
                Spacer()
                Text(live.level >= cap ? "Max level for \(live.stars)★" : "\(live.xp) / \(xpNeed) XP")
                    .font(.caption).foregroundColor(theme.textDim)
            }
            ProgressView(value: Double(min(live.xp, xpNeed)), total: Double(max(1, xpNeed)))
                .tint(theme.primary)
            ThemedButton(title: "Drill (+50 XP, 100 food)", enabled: live.level < cap) {
                Task { await game.drillCommander(id: live.id) }
            }
            .accessibilityIdentifier("commander-drill")
            Text("Wardens also earn XP by winning wilds battles they lead.")
                .font(.caption2).foregroundColor(theme.textDim)
        }
        .padding(10).background(theme.surface).cornerRadius(12)
    }

    private func roleSection(_ theme: ThemePack) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Role").font(.headline).foregroundColor(theme.text)
            ForEach(CommanderProgression.CommanderRole.allCases, id: \.self) { role in
                Button(action: { Task { await game.setCommanderRole(id: live.id, role: role.rawValue) } }) {
                    HStack {
                        Image(systemName: live.role == role.rawValue ? "checkmark.circle.fill" : "circle")
                            .foregroundColor(live.role == role.rawValue ? theme.success : theme.textDim)
                        VStack(alignment: .leading) {
                            Text(role.displayName).font(.subheadline).foregroundColor(theme.text)
                            Text(role.description).font(.caption).foregroundColor(theme.textDim)
                        }
                        Spacer()
                    }
                }
                .accessibilityIdentifier("role-\(role.rawValue)")
            }
        }
        .padding(10).background(theme.surface).cornerRadius(12)
    }

    private func skillsSection(_ theme: ThemePack) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Skills").font(.headline).foregroundColor(theme.text)
            Text("Upgraded with \(live.key) tomes + gold. Each skill level adds march power.")
                .font(.caption).foregroundColor(theme.textDim)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(Array(CommanderProgression.skillNames.enumerated()), id: \.offset) { slot, name in
                let level = live.skills.count > slot ? live.skills[slot] : 0
                let cost = CommanderProgression.skillUpgradeCost(currentLevel: level)
                let have = game.local.state.inventory[CommanderProgression.materialKey(for: live.key)] ?? 0
                HStack {
                    VStack(alignment: .leading) {
                        Text(name).font(.subheadline).foregroundColor(theme.text)
                        Text("Lv \(level)/\(CommanderProgression.maxSkillLevel) • Tomes \(have)/\(cost.materials) • \(cost.gold) gold")
                            .font(.caption).foregroundColor(theme.textDim)
                    }
                    Spacer()
                    Button(level >= CommanderProgression.maxSkillLevel ? "Max" : "Upgrade") {
                        Task { await game.upgradeCommanderSkill(id: live.id, slot: slot) }
                    }
                    .font(.caption).bold()
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(level >= CommanderProgression.maxSkillLevel ? theme.surface2 : theme.primary)
                    .foregroundColor(level >= CommanderProgression.maxSkillLevel ? theme.textDim : .white)
                    .cornerRadius(8)
                    .disabled(level >= CommanderProgression.maxSkillLevel)
                    .accessibilityIdentifier("skill-upgrade-\(slot)")
                }
            }
        }
        .padding(10).background(theme.surface).cornerRadius(12)
    }

    private func talentsSection(_ theme: ThemePack) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Talents").font(.headline).foregroundColor(theme.text)
                Spacer()
                Text("\(live.talentPoints) points to spend")
                    .font(.caption).bold().foregroundColor(theme.gold)
                    .accessibilityIdentifier("talent-points")
            }
            Text("1 point per level. Talents apply only when this warden marches as primary.")
                .font(.caption).foregroundColor(theme.textDim)
            ForEach(CommanderProgression.TalentBranch.allCases, id: \.self) { branch in
                let spent = live.talents[branch.rawValue] ?? 0
                HStack {
                    VStack(alignment: .leading) {
                        Text(branch.displayName).font(.subheadline).foregroundColor(theme.text)
                        Text(branch.description).font(.caption).foregroundColor(theme.textDim)
                    }
                    Spacer()
                    Text("\(spent)/\(branch.maxPoints)").font(.caption).foregroundColor(theme.textDim)
                    Button(action: { Task { await game.spendTalentPoint(id: live.id, branch: branch.rawValue) } }) {
                        Image(systemName: "plus.circle.fill").foregroundColor(theme.primary)
                    }
                    .disabled(live.talentPoints == 0 || spent >= branch.maxPoints)
                    .accessibilityIdentifier("talent-\(branch.rawValue)-add")
                }
            }
        }
        .padding(10).background(theme.surface).cornerRadius(12)
    }

    private func marchSection(_ theme: ThemePack) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("March slot").font(.headline).foregroundColor(theme.text)
            HStack(spacing: 12) {
                Button(action: { Task { await game.setMarchCommanders(primaryId: live.id, secondaryId: game.marchSecondaryId) } }) {
                    Text(game.marchPrimaryId == live.id ? "★ Primary" : "Set as Primary")
                        .font(.caption).bold().padding(.horizontal, 12).padding(.vertical, 8)
                        .background(game.marchPrimaryId == live.id ? theme.gold : theme.surface2)
                        .foregroundColor(game.marchPrimaryId == live.id ? .black : theme.text)
                        .cornerRadius(8)
                }
                .accessibilityIdentifier("set-primary")
                Button(action: { Task { await game.setMarchCommanders(primaryId: game.marchPrimaryId, secondaryId: live.id) } }) {
                    Text(game.marchSecondaryId == live.id ? "★ Secondary" : "Set as Secondary")
                        .font(.caption).bold().padding(.horizontal, 12).padding(.vertical, 8)
                        .background(game.marchSecondaryId == live.id ? theme.gold : theme.surface2)
                        .foregroundColor(game.marchSecondaryId == live.id ? .black : theme.text)
                        .cornerRadius(8)
                }
                .accessibilityIdentifier("set-secondary")
            }
            Text("Primary talents and role apply in battle; the secondary lends half their power.")
                .font(.caption2).foregroundColor(theme.textDim)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10).background(theme.surface).cornerRadius(12)
    }
}

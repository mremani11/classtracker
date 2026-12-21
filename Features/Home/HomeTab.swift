import SwiftUI
import ClassDomain
import ClassSync

/// Home: health banner, my own stats first, then a very visible comparison with my circle this
/// week, this month, the season, and my recent sessions.
struct HomeTab: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var problems: [HealthCheck.Problem] = []
    @State private var editingSeason = false

    private var model: AppDataModel { AppDataModel.shared }

    var body: some View {
        NavigationStack {
            List {
                if !problems.isEmpty {
                    Section { HealthBanner(problems: problems) }
                        .listRowBackground(Color.red)
                }
                if let stats = model.stats {
                    MyStatsSection(stats: stats)
                    CircleSection(stats: stats, groupName: model.group?.name)
                    AgreementSection()
                    MonthSection(stats: stats)
                    SeasonSection(stats: stats, isGroupSetting: model.seasonIsGroupSetting) { editingSeason = true }
                    RecentSection(stats: stats)
                } else {
                    Section { ProgressView("Loading…") }
                }
            }
            .navigationTitle("Home")
            .toolbar {
                if model.isFake {
                    ToolbarItem(placement: .topBarTrailing) { FakeDataTag() }
                }
            }
            .refreshable { refresh() }
            .sheet(isPresented: $editingSeason) {
                NavigationStack {
                    SeasonEditorView()
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Cancel") { editingSeason = false }
                            }
                        }
                }
            }
        }
        .onAppear { refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: TrackingEngine.authorizationChanged)) { _ in
            problems = HealthCheck.current
        }
    }

    private func refresh() {
        TrackingEngine.shared.runHealthCheck()
        problems = HealthCheck.current
        model.reload()
    }
}

struct FakeDataTag: View {
    var body: some View {
        Text("FAKE DATA")
            .font(.caption2.weight(.heavy))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.purple.opacity(0.2), in: Capsule())
            .foregroundStyle(.purple)
            .accessibilityLabel("Showing fake data")
    }
}

// MARK: - My stats

private struct MyStatsSection: View {
    var stats: HomeStats

    var body: some View {
        Section {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading) {
                    Text(percentText(stats.week.attendancePercent))
                        .font(.system(size: 52, weight: .bold, design: .rounded))
                    Text("attendance this week").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    Text(String(format: "%.1f h", stats.week.hours)).font(.title2.bold())
                    Text("\(stats.week.attendedCount) of \(stats.week.countedCount) classes")
                        .font(.footnote).foregroundStyle(.secondary)
                    if stats.week.pendingCount > 0 {
                        Text("\(stats.week.pendingCount) pending").font(.footnote).foregroundStyle(.orange)
                    }
                }
            }
            .padding(.vertical, 4)

            HStack {
                StatTile(value: "\(stats.bestCurrentStreak?.streak.current ?? 0)",
                         label: stats.bestCurrentStreak.map { "streak · \($0.label)" } ?? "class streak",
                         symbol: "flame.fill", tint: .orange)
                StatTile(value: "\(stats.bestEverStreak)", label: "best streak", symbol: "trophy.fill", tint: .yellow)
                StatTile(value: "\(stats.dayStreak.current)", label: "day streak", symbol: "calendar", tint: .blue)
                StatTile(value: "—", label: "gym visits", symbol: "dumbbell.fill", tint: .gray)
            }

            if stats.classStreaks.count > 1 {
                DisclosureGroup("Streaks by class") {
                    ForEach(stats.classStreaks) { row in
                        LabeledContent(row.label, value: "\(row.streak.current) now · best \(row.streak.best)")
                    }
                }
            }

            BadgesRow(badges: stats.badges)
        } header: {
            Text("You · \(weekRange(stats.weekInterval))")
        }
    }
}

private struct StatTile: View {
    var value: String
    var label: String
    var symbol: String
    var tint: Color

    var body: some View {
        VStack(spacing: 2) {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(value).font(.title3.bold()).monospacedDigit()
            Text(label).font(.caption2).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct BadgesRow: View {
    var badges: [ClassDomain.Badge]

    var body: some View {
        if badges.isEmpty {
            Label("No badges yet: 10 classes in a row, a perfect week or a full term earns one.",
                  systemImage: "rosette")
                .font(.footnote).foregroundStyle(.secondary)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(badges) { badge in
                        VStack(spacing: 2) {
                            Image(systemName: symbol(badge.kind)).font(.title2).foregroundStyle(.yellow)
                            Text(title(badge.kind)).font(.caption.bold())
                            Text(badge.classLabel).font(.caption2).foregroundStyle(.secondary)
                            Text(badge.earnedAt.formatted(date: .abbreviated, time: .omitted))
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        .padding(8)
                        .background(Color.yellow.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                    }
                }
            }
        }
    }

    private func title(_ kind: BadgeKind) -> String {
        switch kind {
        case .tenStreak: return "10 in a row"
        case .perfectWeek: return "Perfect week"
        case .fullTerm: return "Full term"
        }
    }

    private func symbol(_ kind: BadgeKind) -> String {
        switch kind {
        case .tenStreak: return "flame.circle.fill"
        case .perfectWeek: return "star.circle.fill"
        case .fullTerm: return "graduationcap.circle.fill"
        }
    }
}

// MARK: - Circle

private struct CircleSection: View {
    var stats: HomeStats
    var groupName: String?

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                if let rank = stats.myWeeklyRank {
                    Text("#\(rank) of \(stats.memberCount)")
                        .font(.system(size: 40, weight: .heavy, design: .rounded))
                        .foregroundStyle(rank == 1 ? Color.green : (rank == stats.memberCount ? Color.red : Color.primary))
                }
                Text(gapText).font(.headline)
            }
            .padding(.vertical, 4)

            ForEach(stats.weekly) { row in
                if SocialModel.shared.member(row.memberID) != nil {
                    NavigationLink { ProfileView(memberID: row.memberID) } label: { LeaderboardRow(row: row) }
                } else {
                    LeaderboardRow(row: row)
                }
            }
        } header: {
            Text("Your circle this week" + (groupName.map { " · \($0)" } ?? ""))
        } footer: {
            if stats.weekly.contains(where: \.optedOutOfMissedPosts) {
                Text("\(Image(systemName: "eye.slash.fill")) = opted out of missed-class posts: the feed doesn't show when they skip.")
            }
        }
    }

    private var gapText: String {
        guard let rank = stats.myWeeklyRank else { return "Not in the circle yet." }
        if rank == 1 { return stats.week.countedCount == 0 ? "Nobody has a class counted yet." : "You're on top. Stay there." }
        let who = stats.aboveName ?? "the person above"
        guard let gap = stats.gapToAbove else { return "Behind \(who)." }
        if let minutes = gap.minutes {
            return "Tied on % with \(who). \(minutes) min of class behind."
        }
        return "\(Int(gap.percentPoints.rounded())) points behind \(who)."
    }
}

private struct LeaderboardRow: View {
    var row: HomeStats.Row

    var body: some View {
        HStack {
            Text("\(row.rank)").font(.headline.monospacedDigit()).frame(width: 28, alignment: .leading)
            Text(row.isMe ? "\(row.name) (you)" : row.name).fontWeight(row.isMe ? .bold : .regular)
            if row.optedOutOfMissedPosts {
                Image(systemName: "eye.slash.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .accessibilityLabel("Opted out of missed-class posts")
            }
            Spacer()
            if row.pending > 0 {
                Image(systemName: "hourglass").font(.caption).foregroundStyle(.orange)
            }
            Text(String(format: "%.1f h", row.hours)).font(.footnote).foregroundStyle(.secondary).monospacedDigit()
            Text(percentText(row.percent)).font(.headline.monospacedDigit()).frame(width: 60, alignment: .trailing)
        }
        .listRowBackground(row.isMe ? Color.accentColor.opacity(0.12) : nil)
    }
}

// MARK: - Agreement

/// The circle's stakes, linked prominently from Home.
private struct AgreementSection: View {
    var body: some View {
        let social = SocialModel.shared
        if social.inGroup, let settings = social.settings(at: .now) {
            let waiting = settings.open.filter { p in social.me.map { !p.acceptedBy.contains($0.id) } ?? false }
            Section {
                NavigationLink {
                    AgreementView()
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(settings.agreement.text).font(.callout.weight(.medium)).lineLimit(3)
                        if !waiting.isEmpty {
                            Label(waiting.count == 1 ? "A proposal is waiting for you" : "\(waiting.count) proposals are waiting for you",
                                  systemImage: "exclamationmark.bubble.fill")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.orange)
                        } else if !settings.open.isEmpty {
                            Label("A change is pending", systemImage: "hourglass")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
            } header: {
                Label("The Agreement", systemImage: "signature")
            }
        }
    }
}

// MARK: - Month

private struct MonthSection: View {
    var stats: HomeStats

    var body: some View {
        Section {
            if let rank = stats.myMonthlyRank {
                LabeledContent("Your rank this month", value: "#\(rank) of \(stats.memberCount)")
            }
            LabeledContent("Leading", value: holders(stats.monthTitleHolders))
            ForEach(stats.monthly) { row in
                LeaderboardRow(row: row)
            }
        } header: {
            Text("This month · \(stats.monthInterval.start.formatted(.dateTime.month(.wide).year()))")
        }
    }
}

// MARK: - Season

private struct SeasonSection: View {
    var stats: HomeStats
    /// The season is the circle's (changes are proposals), not this phone's.
    var isGroupSetting: Bool
    var edit: () -> Void

    private var setTitle: String { isGroupSetting ? "Propose a season" : "Set a season" }

    var body: some View {
        if let season = stats.season {
            Section {
                if stats.seasonIsSample {
                    HStack(spacing: 6) {
                        FakeDataTag()
                        Text(isGroupSetting
                             ? "Sample season from the fake data. The circle hasn't agreed one yet."
                             : "Sample season from the fake data. Set your own to replace it.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text(seasonRange(season)).font(.subheadline).foregroundStyle(.secondary)
                if let rank = stats.mySeasonRank {
                    LabeledContent("Your season rank", value: "#\(rank) of \(stats.memberCount)")
                }
                LabeledContent("Title holder so far", value: holders(stats.seasonTitleHolders))
                ForEach(stats.seasonal) { row in
                    LeaderboardRow(row: row)
                }
                Button(stats.seasonIsSample ? setTitle : (isGroupSetting ? "Propose a change" : "Edit season"), action: edit)
            } header: {
                Text("Season · \(season.name)")
            }
        } else {
            Section {
                Text(isGroupSetting
                     ? "A season is a date range (say a semester) with its own leaderboard and title. It's a circle setting: everyone accepts it, like the Agreement."
                     : "A season is your own date range (say a semester) with its own leaderboard and title, next to the weekly and monthly winners.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button(setTitle, action: edit)
            } header: {
                Text("Season")
            }
        }
    }

    private func seasonRange(_ season: Season) -> String {
        let last = season.end.addingTimeInterval(-1)
        let style: Date.FormatStyle = .dateTime.day().month(.abbreviated).year()
        return "\(season.start.formatted(style)) – \(last.formatted(style))"
    }
}

private func holders(_ names: [String]) -> String {
    names.isEmpty ? "Nobody yet" : names.joined(separator: ", ")
}

// MARK: - Recent sessions

private struct RecentSection: View {
    var stats: HomeStats

    var body: some View {
        Section("Recent sessions") {
            if stats.recent.isEmpty {
                Text("No finished classes yet. They show up here after each class ends.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(stats.recent) { s in
                NavigationLink {
                    SessionDetailView(sessionID: s.id)
                } label: {
                    SessionRow(session: s)
                }
            }
        }
    }
}

struct SessionRow: View {
    var session: SessionSummary

    var body: some View {
        let now = Date()
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(session.classLabel).font(.headline)
                if session.isTest { Text("test").font(.caption2).foregroundStyle(.secondary) }
                if session.isCancelled { Text("cancelled").font(.caption2).foregroundStyle(.secondary) }
                Spacer()
                StatusChip(status: session.effectiveStatus(at: now), pending: session.isPending(at: now))
            }
            Text("\(session.scheduledStart.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())) · \(session.minutesPresent)/\(session.scheduledMinutes) min")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Formatting

private func percentText(_ value: Double?) -> String {
    guard let value else { return "–" }
    return "\(Int(value.rounded()))%"
}

private func weekRange(_ interval: DateInterval) -> String {
    let last = interval.end.addingTimeInterval(-1)
    return "\(interval.start.formatted(.dateTime.day().month(.abbreviated))) – \(last.formatted(.dateTime.day().month(.abbreviated)))"
}

import SwiftUI
import ClassDomain
import ClassSync

/// Home: health banner (location problems only with the Location setting on), "Were you there?"
/// for Unsure classes, my own stats first, then a very visible comparison with my circle this week,
/// this month, the season, and my recent sessions. Hours are only shown with location on (they
/// only come from location; without it they're kept for tiebreaks only).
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
                        .listRowBackground(Theme.accent)
                }
                if let stats = model.stats {
                    WereYouThereSection(sessions: model.unsureSessions(at: .now))
                    MyStatsSection(stats: stats)
                    CircleSection(stats: stats, groupName: model.group?.name)
                    RecapSection()
                    AgreementSection()
                    MonthSection(stats: stats)
                    SeasonSection(stats: stats, isGroupSetting: model.seasonIsGroupSetting) { editingSeason = true }
                    RecentSection(stats: stats)
                } else {
                    Section { ProgressView("Loading…") }
                        .cardRows()
                }
            }
            .themedList()
            .navigationTitle("Home")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { CrewSwitcher() }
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
            .font(.figtree(.caption2, .bold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Theme.raised, in: Capsule())
            .foregroundStyle(Theme.inkSoft)
            .accessibilityLabel("Showing fake data")
    }
}

// MARK: - My stats

private struct MyStatsSection: View {
    var stats: HomeStats
    @AppStorage(LocationSetting.key, store: AppGroup.defaults) private var locationOn = false

    var body: some View {
        Section {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading) {
                    Text(percentText(stats.week.attendancePercent))
                        .titleFont(size: 52, relativeTo: .largeTitle)
                    Text("attendance this week").font(.figtree(.subheadline)).foregroundStyle(Theme.inkMute)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    if locationOn {
                        Text(String(format: "%.1f h", stats.week.hours)).font(.bricolage(.title2)).tracking(AppFont.titleTracking(.title2))
                    }
                    Text("\(stats.week.attendedCount) of \(stats.week.countedCount) classes")
                        .font(.figtree(.footnote)).foregroundStyle(Theme.inkMute)
                    if stats.week.pendingCount > 0 {
                        Text("\(stats.week.pendingCount) pending").font(.figtree(.footnote)).foregroundStyle(Theme.accentLine)
                    }
                }
            }
            .padding(.vertical, 4)

            HStack {
                StatTile(value: "\(stats.bestCurrentStreak?.streak.current ?? 0)",
                         label: stats.bestCurrentStreak.map { "streak · \($0.label)" } ?? "class streak",
                         symbol: "flame.fill", tint: Theme.accentLine)
                StatTile(value: "\(stats.bestEverStreak)", label: "best streak", symbol: "trophy.fill", tint: Theme.inkMute)
                StatTile(value: "\(stats.dayStreak.current)", label: "day streak", symbol: "calendar", tint: Theme.inkMute)
                StatTile(value: "—", label: "gym visits", symbol: "dumbbell.fill", tint: Theme.inkMute)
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
        .cardRows()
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
            Text(value).font(.bricolage(.title3)).tracking(AppFont.titleTracking(.title3)).monospacedDigit()
            Text(label).font(.figtree(.caption2)).foregroundStyle(Theme.inkMute).lineLimit(2).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct BadgesRow: View {
    var badges: [ClassDomain.Badge]

    var body: some View {
        if badges.isEmpty {
            Label("No badges yet: 10 classes in a row, a perfect week or a comeback earns one.",
                  systemImage: "rosette")
                .font(.figtree(.footnote)).foregroundStyle(Theme.inkMute)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(badges) { badge in
                        BadgeSticker(badge: badge)
                    }
                }
            }
        }
    }
}

/// A badge as a small sticker. Teasing ones (Sleep-in Specialist) are grey and tilted the other way.
struct BadgeSticker: View {
    var badge: ClassDomain.Badge
    var owner: String?

    var body: some View {
        let tone = BadgeTone.of(badge.kind)
        VStack(spacing: 4) {
            Image(systemName: BadgeCopy.symbol(badge.kind))
                .font(.figtree(.title3, .semibold))
                .foregroundStyle(tone?.icon ?? Theme.onMissed)
                .frame(width: 44, height: 44)
                .background(tone?.fill ?? Theme.missed, in: Circle())
            Text(BadgeCopy.title(badge.kind)).font(.figtree(.caption, .bold)).foregroundStyle(Theme.ink)
            if let owner { Text(owner).font(.figtree(.caption2, .semibold)).foregroundStyle(Theme.ink) }
            Text(BadgeCopy.subtitle(badge)).font(.figtree(.caption2)).foregroundStyle(Theme.inkMute)
        }
        .padding(8)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .rotationEffect(.degrees(badge.kind.isTeasing ? 2 : -2))
        .accessibilityElement(children: .combine)
        .accessibilityHint(BadgeCopy.blurb(badge.kind))
    }
}

extension BadgeTone {
    /// The design's badge colours. Teasing badges (Sleep-in Specialist) get none: they're grey.
    static func of(_ kind: BadgeKind) -> BadgeTone? {
        switch kind {
        case .perfectWeek, .tenStreak, .fullTerm: return .perfectWeek
        case .eightAMWarrior: return .earlyBird
        case .comeback: return .comeback
        case .gettingBetter: return .gettingBetter
        case .sleepInSpecialist: return nil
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
                        .titleFont(size: 40, relativeTo: .largeTitle)
                        .foregroundStyle(Theme.ink)
                }
                Text(stats.gapLine).font(.figtree(.headline))
                CrewAvatars(rows: stats.weekly)
            }
            .padding(.vertical, 4)

            ForEach(stats.weekly) { row in
                if SocialModel.shared.member(row.memberID) != nil {
                    NavigationLink { ProfileView(memberID: row.memberID) } label: {
                        LeaderboardRow(row: row, gapLine: row.isMe ? stats.gapLine : nil)
                    }
                } else {
                    LeaderboardRow(row: row, gapLine: row.isMe ? stats.gapLine : nil)
                }
            }
        } header: {
            Text("Your Crew this week" + (groupName.map { " · \($0)" } ?? ""))
        } footer: {
            if stats.weekly.contains(where: \.inTheBet) {
                Text("\(Image(systemName: "signature")) = in the bet (signed it).")
            }
        }
        .cardRows()
    }
}

/// The Crew's faces in rank order, small and overlapping.
private struct CrewAvatars: View {
    var rows: [HomeStats.Row]

    var body: some View {
        HStack(spacing: -8) {
            ForEach(rows) { row in
                MemberAvatar(memberID: row.memberID, name: row.name, size: 28)
                    .overlay(Circle().strokeBorder(row.isMe ? Theme.accentLine : Theme.card, lineWidth: 2))
            }
        }
        .accessibilityHidden(true)
    }
}

private struct LeaderboardRow: View {
    var row: HomeStats.Row
    /// Under my own row on the weekly board: "1 class behind Jo · 3 left this week · ends Sun 11:59 pm".
    var gapLine: String? = nil
    @AppStorage(LocationSetting.key, store: AppGroup.defaults) private var locationOn = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            rowLine
            if let gapLine {
                Text(gapLine)
                    .font(.figtree(.caption))
                    .foregroundStyle(Theme.inkMute)
                    .padding(.leading, 28)
            }
        }
        .listRowBackground(row.isMe ? Theme.raised : Theme.card)
    }

    private var rowLine: some View {
        HStack {
            Text("\(row.rank)").font(.figtree(.headline).monospacedDigit()).frame(width: 28, alignment: .leading)
            Text(row.isMe ? "\(row.name) (you)" : row.name).font(.figtree(.body, row.isMe ? FigtreeWeight.bold : .regular))
            if row.inTheBet {
                Image(systemName: "signature")
                    .font(.figtree(.caption))
                    .foregroundStyle(Theme.inkMute)
                    .accessibilityLabel("In the bet")
            }
            Spacer()
            if row.pending > 0 {
                Image(systemName: "hourglass").font(.figtree(.caption)).foregroundStyle(Theme.accentLine)
            }
            if locationOn {
                Text(String(format: "%.1f h", row.hours)).font(.figtree(.footnote)).foregroundStyle(Theme.inkMute).monospacedDigit()
            }
            Text(percentText(row.percent)).font(.figtree(.headline).monospacedDigit()).frame(width: 60, alignment: .trailing)
        }
    }
}

// MARK: - Agreement

/// The Crew's stakes (optional), linked prominently from Home.
private struct AgreementSection: View {
    var body: some View {
        let social = SocialModel.shared
        if social.inGroup, let settings = social.settings(at: .now) {
            let me = social.me?.id
            let waiting = settings.open.filter { p in
                guard let me else { return false }
                return social.voters(for: p).contains(me) && !p.acceptedBy.contains(me)
            }
            let signers = social.signers
            Section {
                NavigationLink {
                    AgreementView()
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        if settings.agreement.text.isEmpty {
                            Text(social.hasAgreement(at: .now) ? "A bet starts next Monday." : "No bet: this Crew plays for fun.")
                                .font(.figtree(.callout, .medium))
                        } else {
                            Text(settings.agreement.text).font(.figtree(.callout, .medium)).lineLimit(3)
                        }
                        if !signers.isEmpty {
                            Label("\(signers.count) in the bet" + (me.map { signers.contains($0) } == true ? ", you included" : ""),
                                  systemImage: "signature")
                                .font(.figtree(.footnote)).foregroundStyle(Theme.inkSoft)
                        }
                        if !waiting.isEmpty {
                            Label(waiting.count == 1 ? "A proposal is waiting for you" : "\(waiting.count) proposals are waiting for you",
                                  systemImage: "exclamationmark.bubble.fill")
                                .font(.figtree(.footnote, .semibold))
                                .foregroundStyle(Theme.accentLine)
                        } else if !settings.open.isEmpty {
                            Label("A change is pending", systemImage: "hourglass")
                                .font(.figtree(.footnote)).foregroundStyle(Theme.inkMute)
                        }
                    }
                    .padding(.vertical, 4)
                }
            } header: {
                Label("The bet", systemImage: "signature")
            }
            .cardRows()
        }
    }
}

// MARK: - Recaps

/// Last week's recap (it also takes over the screen once, on the first open after Sunday night),
/// last month's, and the season's.
private struct RecapSection: View {
    @State private var showing: ShownRecap?

    var body: some View {
        let social = SocialModel.shared
        if social.inGroup {
            let now = Date()
            let lastWeek = Recaps.lastFinishedWeek(before: now, calendar: social.calendar)
            let lastMonth = Recaps.lastFinishedMonth(before: now, calendar: social.calendar)
            let week = social.recap(.week, containing: lastWeek.start, at: now)
            Section {
                if let week, week.hasActivity {
                    Button { showing = ShownRecap(recap: week) } label: {
                        RecapRowLabel(title: "Last week's recap", detail: RecapCopy.crownLine(week, names: social.names),
                                      symbol: "crown.fill", tint: Theme.gold)
                    }
                }
                Button {
                    showing = social.recap(.month, containing: lastMonth.start, at: now).map(ShownRecap.init)
                } label: {
                    RecapRowLabel(title: "Last month's recap", detail: lastMonth.start.formatted(.dateTime.month(.wide)),
                                  symbol: "calendar", tint: Theme.inkMute)
                }
                if AppDataModel.shared.stats?.season != nil {
                    Button {
                        showing = social.recap(.season, containing: now, at: now).map(ShownRecap.init)
                    } label: {
                        RecapRowLabel(title: "Season recap", detail: "So far, card by card",
                                      symbol: "trophy.fill", tint: Theme.inkMute)
                    }
                }
            } header: {
                Label("Recaps", systemImage: "sparkles")
            }
            .cardRows()
            .fullScreenCover(item: $showing) { shown in
                RecapScreen(recap: shown.recap, onClose: { showing = nil }, onSeeBoard: { showing = nil })
            }
        }
    }
}

struct ShownRecap: Identifiable {
    var recap: Recap
    var id: String { "\(recap.period.rawValue)|\(recap.interval.start.timeIntervalSince1970)" }
}

private struct RecapRowLabel: View {
    var title: String
    var detail: String
    var symbol: String
    var tint: Color

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.figtree(.title3))
                .foregroundStyle(tint)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.figtree(.headline)).foregroundStyle(Theme.ink)
                Text(detail).font(.figtree(.footnote)).foregroundStyle(Theme.inkMute)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.figtree(.footnote, .semibold)).foregroundStyle(Theme.inkFaint)
        }
        .contentShape(Rectangle())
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
        .cardRows()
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
                             ? "Sample season from the fake data. The Crew hasn't agreed one yet."
                             : "Sample season from the fake data. Set your own to replace it.")
                            .font(.figtree(.caption)).foregroundStyle(Theme.inkMute)
                    }
                }
                Text(seasonRange(season)).font(.figtree(.subheadline)).foregroundStyle(Theme.inkMute)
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
            .cardRows()
        } else {
            Section {
                Text(isGroupSetting
                     ? "A season is a date range (say a semester) with its own leaderboard and title. It's a Crew setting: everyone accepts it, like the bet."
                     : "A season is your own date range (say a semester) with its own leaderboard and title, next to the weekly and monthly winners.")
                    .font(.figtree(.footnote)).foregroundStyle(Theme.inkMute)
                Button(setTitle, action: edit)
            } header: {
                Text("Season")
            }
            .cardRows()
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
                    .font(.figtree(.footnote)).foregroundStyle(Theme.inkMute)
            }
            ForEach(stats.recent) { s in
                NavigationLink {
                    SessionDetailView(sessionID: s.id)
                } label: {
                    SessionRow(session: s)
                }
            }
        }
        .cardRows()
    }
}

struct SessionRow: View {
    var session: SessionSummary
    /// Observed, so turning Settings → Location on or off redraws the row.
    @AppStorage(LocationSetting.key, store: AppGroup.defaults) private var locationOn = false

    /// Date and time, plus minutes present only with location on (they only come from location).
    private var detail: String {
        let when = session.scheduledStart.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())
        guard locationOn else { return when }
        return "\(when) · \(session.minutesPresent)/\(session.scheduledMinutes) min"
    }

    var body: some View {
        let now = Date()
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(session.classLabel).font(.figtree(.headline))
                    .accessibilityIdentifier("session.class")
                if session.isTest { Text("test").font(.figtree(.caption2)).foregroundStyle(Theme.inkMute) }
                if session.isCancelled { Text("cancelled").font(.figtree(.caption2)).foregroundStyle(Theme.inkMute) }
                Spacer()
                StatusChip(session: session, at: now)
                    .accessibilityIdentifier("session.status")
            }
            Text(detail)
                .font(.figtree(.footnote)).foregroundStyle(Theme.inkMute)
        }
    }
}

// MARK: - Were you there?

/// My Unsure classes (no photo, no answer, under 24 h old), each asking "Were you there?". Tapping
/// one opens the session, where a note settles it. Nothing here once they're answered or Missed.
private struct WereYouThereSection: View {
    var sessions: [SessionSummary]

    var body: some View {
        if !sessions.isEmpty {
            Section {
                ForEach(sessions) { s in
                    NavigationLink {
                        SessionDetailView(sessionID: s.id)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Were you there?").font(.figtree(.headline))
                            Text("\(s.classLabel) · \(s.scheduledStart.formatted(.dateTime.weekday(.abbreviated).hour().minute()))")
                                .font(.figtree(.footnote)).foregroundStyle(Theme.inkMute)
                            Text("Answer before \(s.unverifiedDeadline.formatted(.dateTime.weekday(.abbreviated).hour().minute())), or it counts as missed.")
                                .font(.figtree(.footnote)).foregroundStyle(Theme.inkMute)
                        }
                        .padding(.vertical, 2)
                    }
                }
            } header: {
                Label("Unsure", systemImage: "questionmark.circle")
            }
            .cardRows()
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

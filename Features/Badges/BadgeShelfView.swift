import SwiftUI
import ClassDomain
import ClassSync

/// Your badges (`docs/design/calm/term-dark.jpg`): my picture with the badges I wear, the ones I have with how often
/// (tap to wear, up to 3), and the one I'm closest to. Works pushed in a navigation stack or presented; it brings its
/// own back arrow.
struct BadgeShelfView: View {
    /// Made-up badges, to look at the shelf in a state the fake data doesn't have.
    struct Sample {
        var badges: [ClassDomain.Badge] = []
        var worn: [BadgeKind] = []
        var sessions: [SessionSummary] = []
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var error: String?

    private let sample: Sample?

    private var social: SocialModel { SocialModel.shared }
    private var model: AppDataModel { AppDataModel.shared }

    init(sample: Sample? = nil) { self.sample = sample }

    var body: some View {
        let now = Date()
        let calendar = Calendar.current
        let memberID = social.me?.id ?? model.stats?.me.id ?? ""
        let badges = sample?.badges ?? model.stats?.badges ?? []
        let worn = sample?.worn ?? social.wornBadges(memberID)
        let shelf = BadgeShelf.build(badges: badges, worn: worn, memberID: memberID,
                                     sessions: sample?.sessions ?? Array(model.mySessions.values),
                                     lost: sample == nil ? model.lostClasses : [],
                                     comingThisMonth: comingThisMonth(now: now, calendar: calendar),
                                     calendar: calendar, at: now)
        ScrollView {
            VStack(spacing: 0) {
                WornBadgesAvatar(memberID: memberID, name: social.name(memberID), size: 130, badges: worn)
                    .animation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.35, dampingFraction: 0.65),
                               value: worn)
                    .padding(.top, 18)
                Text("Your badges")
                    .titleFont(size: 30, relativeTo: .title)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, 26)
                Text(hint(shelf: shelf, worn: worn))
                    .font(.figtree(.subheadline))
                    .foregroundStyle(Theme.inkMute)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 20)
                    .padding(.top, 5)
                if let error {
                    InlineError(message: error).padding(.top, 8)
                }
                if !shelf.earned.isEmpty {
                    mine(shelf.earned, worn: worn, badges: badges, now: now, calendar: calendar)
                        .padding(.top, 28)
                }
                if let goal = shelf.closest {
                    next(goal, now: now, calendar: calendar)
                        .padding(.top, 32)
                }
            }
            .foregroundStyle(Theme.ink)
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity)
        }
        .coveredStatusBar()
        .overlay(alignment: .topLeading) {
            PlainIconButton(icon: .back, label: "Back", color: Theme.ink) { dismiss() }
                .padding(.leading, 10)
        }
        .background(Theme.background)
        .toolbar(.hidden, for: .navigationBar)
        .edgeSwipeBack { dismiss() }
    }

    private func hint(shelf: BadgeShelf, worn: [BadgeKind]) -> String {
        if shelf.earned.isEmpty { return "The ones you earn go on your picture" }
        if worn.count >= WornBadges.maxWorn { return "That’s all \(WornBadges.maxWorn). Take one off to swap." }
        return "Tap up to \(WornBadges.maxWorn) to wear on your picture"
    }

    private static let square: CGFloat = 72

    private func mine(_ rows: [BadgeShelf.Earned], worn: [BadgeKind], badges: [ClassDomain.Badge], now: Date,
                      calendar: Calendar) -> some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 6, alignment: .top),
                            count: typeSize.isAccessibilitySize ? 2 : typeSize > .large ? 3 : 4)
        return LazyVGrid(columns: columns, spacing: 22) {
            ForEach(rows) { row in
                earned(row, isWorn: worn.contains(row.kind), worn: worn, badges: badges, now: now, calendar: calendar)
            }
        }
        .padding(.horizontal, 10)
    }

    private func earned(_ row: BadgeShelf.Earned, isWorn: Bool, worn: [BadgeKind], badges: [ClassDomain.Badge], now: Date,
                        calendar: Calendar) -> some View {
        let note = BadgeWords.note(row, now: now, calendar: calendar)
        let label = [BadgeWords.spoken(row.kind, times: row.times), row.times > 1 && note != "New today" ? nil : note]
            .compactMap { $0 }.joined(separator: ", ")
        return Button { toggle(row.kind, worn: worn, badges: badges) } label: {
            cell(title: BadgeWords.title(row.kind), detail: note) {
                BadgeSquare(kind: row.kind, size: Self.square, border: isWorn ? Theme.ink : nil)
                    .overlay(alignment: .bottomTrailing) {
                        if isWorn { WornTick().offset(x: 5, y: 6) }
                    }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(isWorn ? "On your picture" : "")
        .accessibilityHint(isWorn ? "Takes it off your picture" : "Puts it on your picture. \(BadgeWords.toGet(row.kind))")
        .accessibilityAddTraits(isWorn ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { toggle(row.kind, worn: worn, badges: badges) }
    }

    private func next(_ goal: BadgeShelf.Goal, now: Date, calendar: Calendar) -> some View {
        let title = BadgeWords.title(goal.kind)
        let detail = BadgeWords.goal(goal, now: now, calendar: calendar)
        return VStack(alignment: .leading, spacing: 12) {
            Text(BadgeWords.next(goal))
                .titleFont(size: 22, relativeTo: .title2)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 16) {
                MissingBadgeSquare(kind: goal.kind, size: 62)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.figtree(size: 17, .semibold, relativeTo: .headline))
                    Text(detail).font(.figtree(.subheadline)).foregroundStyle(Theme.inkMute)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(title), not yet. \(detail)")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 22)
    }

    private func cell(title: String, detail: String, @ViewBuilder square: () -> some View) -> some View {
        VStack(spacing: 0) {
            square()
            Text(title)
                .font(.figtree(.footnote, .semibold))
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .padding(.top, 9)
            Text(detail)
                .font(.figtree(.caption))
                .foregroundStyle(Theme.inkMute)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 3)
        }
        .multilineTextAlignment(.center)
        // Bigger than this the longest words don't fit in half the screen and would be cut in two.
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        .frame(maxWidth: .infinity)
    }

    private func toggle(_ kind: BadgeKind, worn: [BadgeKind], badges: [ClassDomain.Badge]) {
        var message: String?
        do {
            message = social.setWornBadges(try BadgeShelf.toggling(kind, worn: worn, earned: badges))
        } catch SocialError.tooManyWornBadges {
            // The line above already says so.
            Haptics.warning()
            return
        } catch {
            message = SocialErrorText.message(for: error)
        }
        withAnimation { error = message }
        if message == nil { Haptics.tap() } else { Haptics.warning() }
    }

    /// My classes this month that haven't got a result yet.
    private func comingThisMonth(now: Date, calendar: Calendar) -> Int {
        let known = model.mySessions
        let month = Scoring.monthInterval(containing: now, calendar: calendar)
        return NotOnThisWeekStore.classes(in: month, now: now, calendar: calendar)
            .filter { $0.scheduledEnd > now && !$0.notOnThisWeek && !$0.isTest && known[$0.id] == nil }
            .count
    }
}

private struct WornTick: View {
    var body: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 11, weight: .heavy))
            .foregroundStyle(Theme.background)
            .frame(width: 28, height: 28)
            .background(Theme.ink, in: Circle())
            .overlay(Circle().strokeBorder(Theme.background, lineWidth: 3))
    }
}

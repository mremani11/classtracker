import SwiftUI
import ClassDomain
import ClassSync

/// The badge shelf (`docs/design/screens/10-badge-shelf.jpg`): my picture with the badges I wear, all
/// the ones I earned (tap to wear, up to 3) and the ones still to get. Works pushed in a navigation
/// stack or presented; it brings its own back arrow.
struct BadgeShelfView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var error: String?

    private var social: SocialModel { SocialModel.shared }
    private var model: AppDataModel { AppDataModel.shared }

    init() {}

    var body: some View {
        let now = Date()
        let calendar = Calendar.current
        let memberID = social.me?.id ?? model.stats?.me.id ?? ""
        let badges = model.stats?.badges ?? []
        let worn = social.wornBadges(memberID)
        let shelf = BadgeShelf.build(badges: badges, worn: worn, memberID: memberID,
                                     sessions: Array(model.mySessions.values),
                                     comingThisMonth: comingThisMonth(now: now, calendar: calendar),
                                     calendar: calendar, at: now)
        ScrollView {
            VStack(spacing: 0) {
                WornBadgesAvatar(memberID: memberID, name: social.name(memberID), size: 150)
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
                earnedGrid(shelf.earned, worn: worn, badges: badges, now: now, calendar: calendar)
                    .padding(.top, 26)
                if !shelf.stillToGet.isEmpty {
                    stillToGet(shelf.stillToGet, now: now, calendar: calendar)
                        .padding(.top, shelf.earned.isEmpty ? 0 : 44)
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
        return "Pick up to \(WornBadges.maxWorn) to wear on your picture"
    }

    // MARK: Earned

    private func earnedGrid(_ rows: [BadgeShelf.Earned], worn: [BadgeKind], badges: [ClassDomain.Badge], now: Date,
                            calendar: Calendar) -> some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 4, alignment: .top),
                            count: typeSize.isAccessibilitySize ? 2 : 4)
        return LazyVGrid(columns: columns, spacing: 20) {
            ForEach(rows) { row in
                let on = worn.contains(row.kind)
                let title = BadgeWords.title(row.kind)
                let times = BadgeWords.times(row, now: now, calendar: calendar)
                Button { toggle(row.kind, worn: worn, badges: badges) } label: {
                    VStack(spacing: 0) {
                        BadgeSquare(kind: row.kind, size: 76, border: on ? Theme.ink : nil)
                            .overlay(alignment: .bottomTrailing) {
                                if on { WornTick().offset(x: 5, y: 6) }
                            }
                        Text(title)
                            .font(.figtree(.footnote, .semibold))
                            .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                            .minimumScaleFactor(0.8)
                            .multilineTextAlignment(.center)
                            .padding(.top, 9)
                        Text(times)
                            .font(.figtree(.caption))
                            .foregroundStyle(Theme.inkMute)
                            .padding(.top, 3)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(title), \(times)")
                .accessibilityValue(on ? "On your picture" : "")
                .accessibilityHint(on ? "Takes it off your picture" : "Puts it on your picture. \(BadgeWords.toGet(row.kind))")
                .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction { toggle(row.kind, worn: worn, badges: badges) }
            }
        }
        .padding(.horizontal, 12)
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

    // MARK: Still to get

    private func stillToGet(_ goals: [BadgeShelf.Goal], now: Date, calendar: Calendar) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Still to get")
                .titleFont(size: 22, relativeTo: .title2)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, 8)
            ForEach(goals) { goal in
                let title = BadgeWords.title(goal.kind)
                let detail = BadgeWords.goal(goal, now: now, calendar: calendar)
                HStack(spacing: 14) {
                    MissingBadgeSquare(kind: goal.kind)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).font(.figtree(.headline))
                        Text(detail).font(.figtree(.footnote)).foregroundStyle(Theme.inkMute)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 9)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(title), not yet. \(detail)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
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

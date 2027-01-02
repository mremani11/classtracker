import SwiftUI
import UIKit
import ClassDomain
import ClassSync

// Page 2 of the first start and what belongs to joining; page 1 is in JoinFlowView.swift.

// MARK: - When are your classes?

/// Page 2. The calendar's own question comes only from the import, after "Use my calendar".
struct ClassesPage: View {
    var model: JoinFlowModel
    var add: (TimetableImportFlow.Start) -> Void

    var body: some View {
        JoinPage(back: model.flow.canGoBack ? { model.back() } : nil, holdsTop: true, problem: model.problem) {
            JoinTitle(text: "When are your classes?")
                .padding(.top, 16)
                .accessibilityIdentifier("classes.title")
            JoinText(text: "So we know when a photo counts").padding(.top, 8)
            VStack(spacing: 12) {
                ChoiceCard(title: "Use my calendar", detail: "About a minute", symbol: "calendar") { add(.calendars) }
                    .accessibilityIdentifier("classes.calendar")
                ChoiceCard(title: "Type them in", detail: "Best for a few classes", symbol: "pencil") { add(.typeIn) }
                    .accessibilityIdentifier("classes.typeIn")
            }
            .padding(.top, 28)
            // Under the two cards and not one of them: still the way for a school without a calendar.
            Button { add(.everything) } label: {
                Text("Use a screenshot")
                    .font(.figtree(size: 16, .semibold, relativeTo: .callout))
                    .foregroundStyle(Theme.inkSoft)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .accessibilityIdentifier("classes.screenshot")
            .padding(.top, 8)
        } buttons: {
            Button { model.finish() } label: { QuietButtonLabel(title: "Do this later") }
                .buttonStyle(.pressable)
                .accessibilityIdentifier("classes.later")
        }
    }
}

private struct ChoiceCard: View {
    var title: String
    var detail: String
    var symbol: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Image(systemName: symbol)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .frame(width: 32)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.figtree(size: 18, .semibold, relativeTo: .headline)).foregroundStyle(Theme.ink)
                    Text(detail).font(.figtree(size: 15, .medium, relativeTo: .subheadline)).foregroundStyle(Theme.inkSoft)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(20)
            .frame(maxWidth: .infinity, minHeight: 88, alignment: .leading)
            .background(Theme.raised, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .buttonStyle(.pressable)
    }
}

/// iOS's share sheet, which says whether something was sent (`ShareLink` doesn't).
struct ShareSheet: UIViewControllerRepresentable {
    var text: String
    var onDone: (Bool) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let sheet = UIActivityViewController(activityItems: [text], applicationActivities: nil)
        sheet.completionWithItemsHandler = { _, completed, _, _ in onDone(completed) }
        return sheet
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

// MARK: - You're already in

/// I typed the code of a Crew I'm in. The only page between the code and my classes.
struct AlreadyInPage: View {
    var model: JoinFlowModel

    private var crewName: String { model.flow.crew?.groupName ?? "your crew" }

    var body: some View {
        JoinPage(holdsTop: true, problem: model.problem) {
            MySeat(picture: ProfilePictureCache.shared.mine, drop: 1, width: 227)
                .frame(maxWidth: .infinity)
            Spacer(minLength: 32)
            JoinTitle(text: "You’re already in", size: 46)
                .accessibilityIdentifier("join.youAreIn")
            JoinText(text: model.hasClasses ? "Your classes count in \(crewName) too."
                     : "Add your classes so \(crewName) knows when to look for you.")
                .padding(.top, 8)
                .padding(.bottom, 24)
        } buttons: {
            JoinButton(title: model.hasClasses ? "Done" : "Add my classes", id: "join.addClasses") { model.goOnFromMyCrew() }
        }
    }
}

// MARK: - Reminders

/// Asked once, after the first photo was sent (`AlertsQuestion`). Not drawn: one plain sentence and its button
/// (docs/design/README.md, "Not designed yet"). iOS's own question follows only on "Turn on reminders".
struct RemindersPage: View {
    var onDone: () -> Void

    @State private var asking = false

    var body: some View {
        JoinPage {
            JoinTitle(text: "Don’t miss the moment").padding(.top, 45)
            JoinText(text: "A photo in class is how a class counts. Tendance can remind you when each one starts.")
                .padding(.top, 8)
        } buttons: {
            JoinButton(title: "Turn on reminders", id: "reminders.turnOn", isBusy: asking) {
                asking = true
                Task {
                    await Reminders.ask()
                    onDone()
                }
            }
            Button(action: onDone) { QuietButtonLabel(title: "Not now") }
                .buttonStyle(.pressable)
                .accessibilityIdentifier("reminders.notNow")
        }
    }
}

import SwiftUI
import ClassDomain

/// "No classes from … to …": one step for reading week or holidays.
struct BreakView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var first: Date
    @State private var last: Date
    @State private var problem: String?

    private let calendar = Calendar.current

    init(now: Date = .now) {
        // Next week, Monday to Friday: the usual reading week.
        let calendar = Calendar.current
        let monday = Scoring.weekInterval(containing: now, calendar: calendar).end
        _first = State(initialValue: monday)
        _last = State(initialValue: calendar.date(byAdding: .day, value: 4, to: monday) ?? monday)
    }

    private var days: (first: CalendarDay, last: CalendarDay) {
        (CalendarDay(first, calendar: calendar), CalendarDay(last, calendar: calendar))
    }

    var body: some View {
        let classes = TrackingEngine.shared.schedule.classes(from: days.first, to: days.last, now: .now)
        Form {
            Section {
                DatePicker("From", selection: $first, in: calendar.startOfDay(for: .now)..., displayedComponents: .date)
                DatePicker("To", selection: $last, in: first..., displayedComponents: .date)
            } header: {
                Text("No classes")
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    Text(BreakText.covers(classes.count))
                    Text("They won’t count for or against you, and your streaks wait. Your Crews can see these classes are off.")
                }
            }
            .cardRows()

            Section {
                Button("Take these days off", action: save)
                    .buttonStyle(PrimaryButtonStyle())
                InlineError(message: problem)
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        }
        .themedList()
        .navigationTitle("Add a break")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: first) { _, day in if last < day { last = day } }
    }

    private func save() {
        do {
            try BreakStore.add(from: days.first, to: days.last)
            Feedback.shared.done("Your break is set")
            dismiss()
        } catch {
            problem = BreakText.problem(error)
        }
    }
}

/// The breaks in the timetable: the ones that aren't over, each with an Undo, and the way to add one.
struct BreaksSection: View {
    @State private var problem: String?

    var body: some View {
        // Read so it redraws after a change.
        let _ = AppDataModel.shared.lastLoaded
        let breaks = BreakStore.read()
        let marks = TrackingEngine.shared.schedule.notOn?.entries ?? []
        Section {
            ForEach(breaks?.coming(now: .now, calendar: .current) ?? []) { one in
                BreakRow(one: one, count: marks.filter { one.contains(CalendarDay($0.scheduledStart, calendar: .current)) }.count) {
                    do {
                        let (back, stillOff) = try BreakStore.undo(one.id)
                        problem = nil
                        Feedback.shared.done(BreakText.undone(back: back, stillOff: stillOff))
                    } catch { problem = BreakText.problem(error) }
                }
            }
            if breaks == nil {
                Text("Your breaks can’t be read right now. Classes that are off stay off.").foregroundStyle(Theme.inkMute)
            } else {
                NavigationLink { BreakView() } label: {
                    Label("Add a break", systemImage: "calendar.badge.minus")
                        .font(.figtree(.body, .semibold))
                        .frame(minHeight: 44)
                }
            }
            InlineError(message: problem)
        } header: {
            Text("Breaks")
        } footer: {
            Text("For reading week or holidays: no classes, no reminders and nothing missed.")
        }
        .cardRows()
    }
}

private struct BreakRow: View {
    var one: ClassBreak
    var count: Int
    var undo: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                label
                Spacer(minLength: 8)
                button
            }
            VStack(alignment: .leading, spacing: 4) {
                label
                button
            }
        }
    }

    private var label: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(BreakText.days(one))
            Text(BreakText.off(count)).font(.figtree(.subheadline)).foregroundStyle(Theme.inkMute)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    private var hasStarted: Bool { one.first <= CalendarDay(.now, calendar: .current) }

    private var button: some View {
        Button(hasStarted ? "End it now" : "Undo", action: undo)
            .font(.figtree(size: 16, .bold, relativeTo: .body))
            .foregroundStyle(Theme.accentLine)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .buttonStyle(.borderless)
            .accessibilityHint("Puts the coming classes of this break back on")
    }
}

enum BreakText {
    /// "Mon 15 Feb – Fri 19 Feb".
    static func days(_ one: ClassBreak, calendar: Calendar = .current) -> String {
        let names = (one.first == one.last ? [one.first] : [one.first, one.last]).compactMap { $0.date(in: calendar).map(ClassText.shortDay) }
        return names.joined(separator: " – ")
    }

    static func off(_ count: Int) -> String {
        count == 0 ? "No classes on these days" : "\(count) class\(count == 1 ? "" : "es") off"
    }

    static func covers(_ count: Int) -> String {
        switch count {
        case 0: return "Your timetable has no classes on these days. Any you add later will be off too."
        case 1: return "1 class is off on these days."
        default: return "\(count) classes are off on these days."
        }
    }

    /// After an undo. Classes another break covers stay off.
    static func undone(back: Int, stillOff: Int) -> String {
        switch (back, stillOff) {
        case (0, 0): return "That break is gone"
        case (_, 0): return "Your classes are back on"
        case (0, _): return "Still off: another break covers these classes"
        default: return "\(back) back on, \(stillOff) still off for another break"
        }
    }

    static func problem(_ error: Error) -> String { (error as? ClassBreakError)?.message ?? "That didn’t work. Try again." }
}

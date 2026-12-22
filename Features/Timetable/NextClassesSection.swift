import SwiftUI
import ClassDomain

/// "It's not on this week" from the timetable: the next few classes, each with a button to take it off
/// and an Undo. It works on the real timetable, like the calendar on Me (`NotOnThisWeekStore`).
struct NextClassesSection: View {
    var classID: String

    @State private var errorText: String?

    var body: some View {
        // Read so the list redraws after a change here or on Me.
        let _ = AppDataModel.shared.lastLoaded
        let next = NextClasses.of(classID)
        if !next.isEmpty {
            Section {
                ForEach(next) { occ in
                    NextClassRow(occurrence: occ, isOff: NotOnThisWeekStore.isMarked(occ.id)) { off in
                        errorText = NextClasses.set(off, occ)
                    }
                }
                if let errorText {
                    Text(errorText).font(.figtree(.footnote)).foregroundStyle(Theme.accentLine)
                }
            } header: {
                Text("Next classes")
            } footer: {
                Text("A class that's off won't count for or against you. Your crews can see you changed it.")
            }
            .cardRows()
        }
    }
}

private struct NextClassRow: View {
    var occurrence: ClassOccurrence
    var isOff: Bool
    var set: (Bool) -> Void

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
            Text(ClassText.shortDay(occurrence.start))
                .strikethrough(isOff)
                .foregroundStyle(isOff ? Theme.inkMute : Theme.ink)
            Text(isOff ? "Off" : occurrence.start.formatted(date: .omitted, time: .shortened))
                .font(.figtree(.subheadline, isOff ? .semibold : .regular))
                .foregroundStyle(Theme.inkMute)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(occurrence.start.formatted(.dateTime.weekday(.wide).day().month(.wide))), \(isOff ? "off" : occurrence.start.formatted(date: .omitted, time: .shortened))")
    }

    private var button: some View {
        Button(isOff ? "Undo" : "It’s not on") { set(!isOff) }
            .font(.figtree(size: 16, .bold, relativeTo: .body))
            .foregroundStyle(Theme.accentLine)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .buttonStyle(.borderless)
            .accessibilityHint(isOff ? "Puts this class back on" : "This class won't count for or against you")
    }
}

/// The classes of one timetable class that can still be taken off or put back.
@MainActor
enum NextClasses {
    static func of(_ classID: String, limit: Int = 4, now: Date = .now) -> [ClassOccurrence] {
        upcoming(classID, in: TrackingEngine.shared.schedule, limit: limit, now: now, calendar: .current)
    }

    /// Pure: up to `limit` classes that haven't ended, in the next eight weeks, marked ones included.
    nonisolated static func upcoming(_ classID: String, in schedule: Schedule, limit: Int, now: Date,
                                     calendar: Calendar) -> [ClassOccurrence] {
        let all = schedule.occurrences(from: now, days: 56, calendar: calendar, includingNotOn: true)
        return Array(all.filter { TimetableConversion.classID(fromMeetingID: $0.meeting.id) == classID && $0.end > now }.prefix(limit))
    }

    /// Takes a class off or puts it back. Nil = done, else the message to show.
    static func set(_ off: Bool, _ occ: ClassOccurrence) -> String? {
        do {
            if off { try NotOnThisWeekStore.mark(occ) } else { try NotOnThisWeekStore.undo(occ.id) }
            return nil
        } catch {
            return (error as? NotOnThisWeekError)?.message ?? "That didn't work. Try again."
        }
    }
}

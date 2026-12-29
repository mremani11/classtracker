import SwiftUI
import ClassDomain

/// The fields of a class, shared by the class editor and the check screen of an import: name, room, how
/// often, days and time.
struct ClassFormSections: View {
    @Binding var draft: ClassDraft
    /// The form has unsaved changes, for the screen that opens on top of it.
    var hasChanges = false

    /// The weekdays at the shared time, and the ones that differ. Monday first.
    private var shared: [Int] { weekdays.filter { draft.dayTimes[$0] == nil } }
    private var differing: [Int] { weekdays.filter { draft.dayTimes[$0] != nil } }
    private var weekdays: [Int] { ClassText.ordered(draft.meetingWeekdays()) }
    /// Not when every day has a time of its own: then nothing uses the shared one.
    private var showsShared: Bool { differing.isEmpty || !shared.isEmpty }

    var body: some View {
        Section("Class") {
            TextField("Name (e.g. BIO 201)", text: $draft.name)
            TextField("Room (optional)", text: $draft.room)
        }
        .cardRows()

        if showsShared || draft.howOften != .exactDays { when }

        ForEach(differing, id: \.self) { day in
            DifferentDaySection(draft: $draft, weekday: day, hasOthers: !shared.isEmpty)
        }

        Section("How often") {
            HowOftenPicker(selection: $draft.howOften)
                .listRowSeparator(.hidden)
            if draft.howOften == .everyTwoWeeks {
                NextWeekRow(draft: $draft)
            }
            NavigationLink {
                ExactDaysView(draft: $draft, hasChangesBelow: hasChanges).plainBack()
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Pick the exact days")
                    if draft.howOften == .exactDays, !draft.dates.isEmpty {
                        Text(ClassText.dates(draft.dates)).font(.figtree(.subheadline)).foregroundStyle(Theme.inkMute)
                    }
                }
            }
        }
        .cardRows()
    }

    private var when: some View {
        Section("When") {
            if draft.howOften != .exactDays {
                WeekdayPicker(selection: $draft.weekdays)
                    .listRowSeparator(.hidden)
                    // Seven buttons of 44 pt need the width, also on the smallest phone.
                    .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
            }
            if showsShared {
                if !differing.isEmpty {
                    Text(ClassText.longDays(shared)).font(.figtree(.body, .bold))
                }
                TimeRow(title: "Starts", minute: $draft.startMinute, suggestion: 9 * 60)
                TimeRow(title: "Ends", minute: $draft.endMinute, suggestion: (draft.startMinute ?? 9 * 60) + 50)
                if let start = draft.startMinute, let end = draft.endMinute, end > start {
                    LabeledContent("Length", value: "\(end - start) min")
                }
            }
            // One day always stays at the shared time.
            if shared.count > 1, draft.startMinute != nil {
                anotherTime
            }
        }
        .cardRows()
    }
}

extension ClassFormSections {
    /// "Different time on one day": which one.
    private var anotherTime: some View {
        Menu {
            ForEach(shared, id: \.self) { day in
                Button("On \(ClassText.weekday(day))") { draft.dayTimes[day] = DayTime() }
            }
        } label: {
            Label("Different time on one day", systemImage: "plus")
                .font(.figtree(size: 16, .bold, relativeTo: .body))
                .foregroundStyle(Theme.accentLine)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .accessibilityHint("Choose the day")
    }
}

/// One weekday with a time or room of its own. It starts out like the other days.
private struct DifferentDaySection: View {
    @Binding var draft: ClassDraft
    var weekday: Int
    /// There are days at the shared time to be the same as.
    var hasOthers: Bool

    var body: some View {
        Section(ClassText.weekday(weekday)) {
            TimeRow(title: "Starts", minute: Binding(
                get: { draft.times.start(on: weekday) },
                set: { if let minute = $0 { draft.times.setStart(minute, on: weekday) } }
            ), suggestion: 9 * 60)
            TimeRow(title: "Ends", minute: Binding(
                get: { draft.times.end(on: weekday) },
                set: { if let minute = $0 { draft.times.setEnd(minute, on: weekday) } }
            ), suggestion: (draft.times.start(on: weekday) ?? 9 * 60) + 50)
            TextField("Room, if it’s another one", text: Binding(
                get: { draft.dayTimes[weekday]?.room ?? "" },
                set: { draft.dayTimes[weekday]?.room = $0.isEmpty ? nil : $0 }
            ))
            if hasOthers {
                Button("Same as the other days") { draft.dayTimes[weekday] = nil }
                    .font(.figtree(size: 16, .bold, relativeTo: .body))
                    .foregroundStyle(Theme.accentLine)
                    .frame(minHeight: 44)
                    .accessibilityLabel("\(ClassText.weekday(weekday)): same as the other days")
            }
        }
        .cardRows()
    }
}

/// A time wheel that can also be empty: "Set" until an import's missing time is filled in.
private struct TimeRow: View {
    var title: String
    @Binding var minute: Int?
    var suggestion: Int

    var body: some View {
        if let value = minute {
            DatePicker(title, selection: Binding(
                get: { ClassText.date(value) },
                set: { minute = ClassText.minute(of: $0) }
            ), displayedComponents: .hourAndMinute)
        } else {
            LabeledContent(title) {
                Button("Set the time") { minute = min(suggestion, 23 * 60 + 55) }
                    .font(.figtree(.body, .bold))
                    .frame(minHeight: 44)
            }
        }
    }
}

/// A date with its name, above it at the largest text sizes, where they don't fit side by side.
struct DayRow: View {
    var title: String
    @Binding var date: Date
    var earliest: Date = .distantPast

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).accessibilityHidden(true)
                picker.labelsHidden()
            }
        } else {
            picker
        }
    }

    private var picker: some View {
        DatePicker(title, selection: $date, in: earliest..., displayedComponents: .date)
    }
}

/// "Every week" / "Every 2 weeks", two outlined pills. Exact days are picked on the month calendar.
struct HowOftenPicker: View {
    @Binding var selection: ClassDraft.HowOften?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { pills }.pickedCapsule(picked, color: Theme.accent)
            VStack(spacing: 8) { pills }.pickedCapsule(picked, color: Theme.accent)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("How often")
    }

    @ViewBuilder
    private var pills: some View {
        pill("Every week", .weekly)
        pill("Every 2 weeks", .everyTwoWeeks)
    }

    private func pill(_ title: String, _ value: ClassDraft.HowOften) -> some View {
        ChoicePill(title: title, selected: selection == value, fillsItself: false) { selection = value }
            .pickSpot(value.rawValue)
    }

    private var picked: Picked { Picked(id: selection?.rawValue) }
}

/// One of a few choices: filled apricot when picked, else an outline.
struct ChoicePill: View {
    var title: String
    var selected: Bool
    /// Long texts, on a row of their own: they take more lines when they don't fit, instead of making the
    /// screen wider.
    var wraps = false
    /// False: the row draws the filling, which glides from one to the other.
    var fillsItself = true
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.figtree(size: 16, .bold, relativeTo: .body))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: !wraps, vertical: wraps)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, minHeight: 48)
                .foregroundStyle(selected ? Theme.onAccent : Theme.inkSoft)
                .background(selected && fillsItself ? Theme.accent : Color.clear, in: Capsule())
                .overlay(Capsule().strokeBorder(!selected ? Theme.line : fillsItself ? Theme.accent : Color.clear, lineWidth: 2))
                .contentShape(Capsule())
        }
        .buttonStyle(.pressable)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// "Next one is on   7 January": tap to choose the other week.
struct NextWeekRow: View {
    @Binding var draft: ClassDraft

    var body: some View {
        let choices = draft.twoWeekChoices()
        let next = draft.nextTwoWeekDay()
        if let next {
            Menu {
                ForEach(choices, id: \.self) { day in
                    Button {
                        draft.anchor = day
                    } label: {
                        if day == next {
                            Label(ClassText.day(day), systemImage: "checkmark")
                        } else {
                            Text(ClassText.day(day))
                        }
                    }
                }
            } label: {
                HStack {
                    Text("Next one is on").foregroundStyle(Theme.ink)
                    Spacer(minLength: 12)
                    Text(ClassText.day(next)).font(.figtree(size: 16, .bold, relativeTo: .body)).foregroundStyle(Theme.ink)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.inkMute)
                        .accessibilityHidden(true)
                }
                .font(.figtree(size: 16, relativeTo: .body))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("Next one is on \(ClassText.day(next))")
            .accessibilityHint("Choose the other week")
        } else {
            Text("Pick the weekday first.").font(.figtree(.subheadline)).foregroundStyle(Theme.inkMute)
        }
    }
}

/// Seven toggle buttons, Monday first. Values are Calendar weekdays (1 = Sunday). Each is at least 44 pt
/// wide; where seven don't fit (Display Zoom, large text) they take two rows.
struct WeekdayPicker: View {
    @Binding var selection: Set<Int>

    private static let order = [2, 3, 4, 5, 6, 7, 1]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(Self.order)
            VStack(spacing: 4) {
                row(Array(Self.order.prefix(4)))
                row(Array(Self.order.suffix(3)))
            }
        }
    }

    private func row(_ days: [Int]) -> some View {
        // No space between the buttons: the gap you see is inside them, so it counts as a target.
        HStack(spacing: 0) { ForEach(days, id: \.self, content: button) }
    }

    private func button(_ day: Int) -> some View {
        let on = selection.contains(day)
        return Button {
            if on { selection.remove(day) } else { selection.insert(day) }
        } label: {
            Text(Self.short(day))
                .font(.figtree(.caption, .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(minWidth: 42, maxWidth: .infinity, minHeight: 44)
                .background(on ? Theme.ink : Theme.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .foregroundStyle(on ? Theme.background : Theme.ink)
                .padding(.horizontal, 1)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(Self.full(day))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    static func short(_ weekday: Int) -> String { ClassText.shortWeekday(weekday) }
    static func full(_ weekday: Int) -> String { ClassText.weekday(weekday) }
}

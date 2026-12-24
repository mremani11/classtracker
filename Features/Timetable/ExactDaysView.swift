import SwiftUI
import ClassDomain

/// "Tap your lab days": a normal month calendar where you tap the days the class is on. The time comes
/// from the timetable (docs/design/screens/09-timetable-3-lab-days.jpg). Past days can't be changed.
struct ExactDaysView: View {
    @Binding var draft: ClassDraft
    /// The form under this screen has unsaved changes: a swipe down would lose those too.
    var hasChangesBelow = false

    @Environment(\.dismiss) private var dismiss
    @State private var picked: Set<CalendarDay> = []
    @State private var original: Set<CalendarDay> = []
    @State private var month = MonthPage(containing: CalendarDay(.now, calendar: .current))
    @State private var loaded = false

    private let calendar = Calendar.current
    private let today = CalendarDay(.now, calendar: .current)

    private var isLab: Bool { ClassText.isLab(draft.name) }
    private var firstMonth: MonthPage {
        min(MonthPage(containing: today), picked.min().map { MonthPage(containing: $0) } ?? MonthPage(containing: today))
    }
    private var lastMonth: MonthPage { MonthPage(year: today.year + 1, month: today.month) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(isLab ? "Tap your lab days" : "Tap your class days")
                    .titleFont(size: 38, relativeTo: .largeTitle)
                    .accessibilityAddTraits(.isHeader)
                if draft.startMinute != nil {
                    Text("We already have the time from your timetable.")
                        .font(.figtree(.callout))
                        .foregroundStyle(Theme.inkMute)
                        .padding(.top, 8)
                }
                monthBar.padding(.top, 22)
                grid.padding(.top, 6)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
        }
        .background(Theme.background)
        .safeAreaInset(edge: .bottom, spacing: 0) { footer }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .asksBeforeLeaving(picked != original, below: hasChangesBelow, what: "The days you tapped aren’t saved yet.")
        .onAppear {
            guard !loaded else { return }
            loaded = true
            picked = draft.dates
            // Coming from "every 2 weeks": start with those days, to move the ones that differ.
            if picked.isEmpty, draft.howOften == .everyTwoWeeks, let recurrence = draft.recurrence() {
                let last = CalendarDay(draft.termEnd, calendar: calendar)
                picked = Set(ClassDays.next(30, weekdays: draft.weekdays, recurrence: recurrence, from: .now, calendar: calendar)
                    .filter { $0 <= last })
            }
            original = picked
            if let next = picked.sorted().first(where: { $0 >= today }) { month = MonthPage(containing: next) }
        }
    }

    // MARK: Month

    private var monthBar: some View {
        HStack {
            monthButton("Previous month", "chevron.left", enabled: month > firstMonth) { month = month.previous }
            Spacer()
            Text(ClassText.month(month))
                .titleFont(size: 23, relativeTo: .title2)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            monthButton("Next month", "chevron.right", enabled: month < lastMonth) { month = month.next }
        }
        .padding(.horizontal, -10)
    }

    private func monthButton(_ label: String, _ symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .opacity(enabled ? 1 : 0.35)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    private var grid: some View {
        let columns = Array(repeating: GridItem(.flexible(minimum: 40), spacing: 4), count: 7)
        let cells = Array(month.cells(calendar: calendar).enumerated())
        return LazyVGrid(columns: columns, spacing: 6) {
            ForEach([2, 3, 4, 5, 6, 7, 1], id: \.self) { weekday in
                let isClassDay = draft.weekdays.contains(weekday)
                Text(WeekdayPicker.short(weekday))
                    .font(.figtree(.footnote, isClassDay ? .bold : .regular))
                    .foregroundStyle(isClassDay ? Theme.ink : Theme.inkMute)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(minHeight: 24)
                    .accessibilityHidden(true)   // each day says its weekday
            }
            ForEach(cells, id: \.offset) { cell in
                if let day = cell.element {
                    DayCell(day: day, isClassDay: isClassDay(day), selected: picked.contains(day), enabled: day >= today) {
                        if picked.contains(day) { picked.remove(day) } else { picked.insert(day) }
                    }
                } else {
                    Color.clear.frame(height: 48).accessibilityHidden(true)
                }
            }
        }
    }

    private func isClassDay(_ day: CalendarDay) -> Bool {
        day.weekday(in: calendar).map { draft.weekdays.contains($0) } ?? false
    }

    // MARK: Footer

    private var footer: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                ClassStripe(index: 0, height: 46)
                VStack(alignment: .leading, spacing: 2) {
                    Text(footerTitle).titleFont(size: 21, relativeTo: .title3)
                    Text(picked.isEmpty ? (isLab ? "No labs yet" : "No days yet") : ClassText.dates(picked))
                        .font(.figtree(.subheadline))
                        .foregroundStyle(Theme.inkSoft)
                        .lineLimit(3)
                }
            }
            .accessibilityElement(children: .combine)
            Button("Save") {
                draft.dates = picked
                draft.howOften = .exactDays
                dismiss()
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(picked.isEmpty)
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.background)
    }

    private var footerTitle: String {
        let name = draft.name.isEmpty ? "This class" : draft.name
        let days = Set(picked.compactMap { $0.weekday(in: calendar) })
        let slots = draft.times.slots(for: days.isEmpty ? draft.weekdays : days)
        if slots.count > 1 {
            // "BIO, Tue 8:30, Fri 9:30"
            return ([name] + slots.compactMap { slot in slot.startMinute.map { "\(ClassText.days(slot.weekdays)) \(ClassText.time($0))" } }).joined(separator: ", ")
        }
        guard let start = slots.first?.startMinute ?? draft.startMinute, let end = slots.first?.endMinute ?? draft.endMinute else { return name }
        return "\(name), \(ClassText.timeRange(start, end))"
    }
}

/// One day: filled when picked, an outline on the class's usual weekday, plain otherwise.
private struct DayCell: View {
    var day: CalendarDay
    var isClassDay: Bool
    var selected: Bool
    var enabled: Bool
    var action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        Button(action: action) {
            Text("\(day.day)")
                .font(.figtree(size: 17, selected || isClassDay ? .bold : .medium, relativeTo: .body))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .foregroundStyle(selected ? ClassStripe.onFill : isClassDay ? Theme.ink : Theme.inkMute)
                .frame(maxWidth: 48, minHeight: 48, maxHeight: 48)
                .background(selected ? ClassStripe.fill : Color.clear, in: shape)
                .overlay {
                    // The picked day also gets an ink edge in light mode, where the fill is pale.
                    if selected {
                        shape.strokeBorder(ClassStripe.onFill.opacity(0.35), lineWidth: 1)
                    } else if isClassDay {
                        shape.strokeBorder(Theme.inkFaint, lineWidth: 2)
                    }
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .disabled(!enabled)
        .opacity(enabled || selected ? 1 : 0.45)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var label: String {
        day.date(in: .current)?.formatted(.dateTime.weekday(.wide).day().month(.wide)) ?? "\(day.day)"
    }
}

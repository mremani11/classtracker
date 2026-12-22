import SwiftUI
import UIKit
import EventKit
import ClassDomain

/// Classes from the phone's calendars: which calendars, which dates (the next 2 weeks at first), and which
/// of the events are classes. The choice goes on to the check screen.
struct CalendarImportView: View {
    /// Closes the whole import, once it's saved.
    var onDone: () -> Void

    @State private var found: TimetableImportResult?

    @State private var permission = CalendarPermission(status: { CalendarReader.status }, ask: { try await CalendarReader.ask() })
    @State private var tries = 0
    /// From when access is allowed.
    @State private var reader: CalendarReader?
    @State private var calendars: [CalendarReader.Choice] = []
    @State private var chosen: Set<String> = []
    @State private var from = Calendar.current.startOfDay(for: .now)
    /// The last day looked at.
    @State private var to = Calendar.current.date(byAdding: .day, value: 13, to: Calendar.current.startOfDay(for: .now)) ?? .now
    @State private var candidates: [CalendarCandidate] = []
    @State private var ticked: Set<String> = []
    /// Everything seen so far, so a class unticked by hand stays that way when the dates change.
    @State private var seen: Set<String> = []
    /// Goes up with every search, so a slow one can't replace a later one.
    @State private var searchID = 0
    @State private var searching = false

    var body: some View {
        ZStack {   // not a Group: that would run `task` again for every page
            switch permission.page {
            case .allowed: form
            case .refused: refused
            case .waiting(let isSlow): CalendarsWaiting(isSlow: isSlow) { tries += 1 }
            }
        }
        .background(Theme.background)
        .navigationTitle("Your calendars")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $found) { ImportCheckView(result: $0, onDone: onDone) }
        .task(id: tries) { await permission.find() }
        .onChange(of: permission.page, initial: true) { _, _ in load() }
        // The first look can come before iOS has its calendars ready, and accounts can be added meanwhile.
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged).receive(on: RunLoop.main)) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in permission.look() }
    }

    // MARK: No access

    private var refused: some View {
        VStack(spacing: 18) {
            Text("Tendance can’t see your calendars. Allow full access in the iPhone’s Settings to find your classes.")
                .multilineTextAlignment(.center)
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            .buttonStyle(PrimaryButtonStyle())
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Choosing

    private var form: some View {
        Form {
            Section {
                if searching && candidates.isEmpty {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("Looking in your calendars…").foregroundStyle(Theme.inkMute)
                    }
                } else if candidates.isEmpty {
                    Text("No events with a time in these calendars and dates.").foregroundStyle(Theme.inkMute)
                }
                ForEach(candidates) { c in
                    TickRow(title: c.titles.first ?? c.name, detail: detail(c), ticked: ticked.contains(c.id)) {
                        if ticked.contains(c.id) { ticked.remove(c.id) } else { ticked.insert(c.id) }
                    }
                }
            } header: {
                Text("Which events are classes?")
            } footer: {
                Text("We ticked the ones that start with a course code. Nothing is uploaded while you choose. The names and times of the classes you save are shown to your Crews.")
            }
            .cardRows()

            Section {
                DayRow(title: "From", date: $from)
                DayRow(title: "To", date: $to, earliest: from)
            } header: {
                Text("Dates to look at")
            } footer: {
                Text("Look at 4 weeks or more if some classes are every 2 weeks.")
            }
            .cardRows()

            Section {
                if calendars.isEmpty {
                    Text("There are no calendars on this iPhone.").foregroundStyle(Theme.inkMute)
                }
                ForEach(calendars) { c in
                    TickRow(title: c.title, detail: c.account, ticked: chosen.contains(c.id), dot: c.colour) {
                        if chosen.contains(c.id) { chosen.remove(c.id) } else { chosen.insert(c.id) }
                    }
                }
            } header: {
                Text("Calendars")
            }
            .cardRows()
        }
        .themedList()
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button("Continue", action: finish)
                .buttonStyle(PrimaryButtonStyle())
                .disabled(picked.isEmpty || searching)
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .background(Theme.background)
        }
        .onChange(of: chosen) { _, _ in search() }
        .onChange(of: from) { _, new in
            if to < new { to = new } else { search() }
        }
        .onChange(of: to) { _, _ in search() }
    }

    private var picked: [CalendarCandidate] { candidates.filter { ticked.contains($0.id) } }

    private func detail(_ c: CalendarCandidate) -> String {
        let when = c.classes.map { one in
            ClassText.summary(ClassDraft(imported: one, termStart: from, termEnd: to, calendar: .current), showsEnd: true)
        }.joined(separator: " · ")
        return [c.isCancelled ? "Cancelled · \(when)" : when, c.otherTitles, c.savedAs].compactMap { $0 }.joined(separator: "\n")
    }

    private func load() {
        guard permission.page == .allowed, reader == nil else { return }
        reader = CalendarReader()
        refresh()
    }

    /// Reads the calendars, and their events. New ones are ticked; the ones unticked by hand stay that way.
    private func refresh() {
        guard let reader else { return }
        let known = Set(calendars.map(\.id))
        calendars = reader.calendars()
        chosen.formUnion(calendars.map(\.id).filter { !known.contains($0) })
        search()
    }

    private func range(_ calendar: Calendar) -> DateInterval? {
        let start = calendar.startOfDay(for: from)
        // EventKit looks at 4 years at most; a year is plenty for a term.
        let latest = calendar.date(byAdding: .year, value: 1, to: start) ?? start
        let end = min(calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: to)) ?? to, latest)
        return start < end ? DateInterval(start: start, end: end) : nil
    }

    private func search() {
        let calendar = Calendar.current
        guard let reader, let range = range(calendar) else { return }
        searchID += 1
        searching = true
        let id = searchID, chosen = chosen
        Task {
            let found = await reader.candidates(in: chosen, range: range, calendar: calendar)
            guard id == searchID else { return }
            searching = false
            candidates = found
            for c in found where !seen.contains(c.id) {
                seen.insert(c.id)
                if c.looksLikeClass { ticked.insert(c.id) }
            }
        }
    }

    private func finish() {
        let calendar = Calendar.current
        guard let range = range(calendar) else { return }
        found = TimetableImportResult(classes: TimetableImport.ordered(picked.flatMap(\.classes)),
                                      lookedAt: CalendarDay(range.start, calendar: calendar)...CalendarDay(range.end.addingTimeInterval(-1), calendar: calendar))
    }
}

extension CalendarCandidate {
    /// Events with other titles under the same tick, so none is hidden.
    var otherTitles: String? {
        let others = titles.dropFirst()
        guard !others.isEmpty else { return nil }
        let shown = others.prefix(3).map { "“\($0)”" }.joined(separator: ", ")
        return "Also \(shown)" + (others.count > 3 ? " and \(others.count - 3) more" : "")
    }

    /// The name the Crews will see, when it isn't the event's own title.
    var savedAs: String? { titles == [name] ? nil : "Saved as “\(name)”" }
}

/// Until iOS has answered.
struct CalendarsWaiting: View {
    var isSlow: Bool
    var tryAgain: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            HStack(spacing: 12) {
                ProgressView()
                Text("Looking in your calendars…").foregroundStyle(Theme.inkMute)
            }
            .accessibilityElement(children: .combine)
            if isSlow {
                Text("Nothing yet. If you’ve allowed it, try again.")
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.center)
                Button("Try again", action: tryAgain)
                    .buttonStyle(PrimaryButtonStyle(fullWidth: false))
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A row with a tick: chosen or not.
private struct TickRow: View {
    var title: String
    var detail: String
    var ticked: Bool
    var dot: CGColor?
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: ticked ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 24))
                    .foregroundStyle(ticked ? Theme.accentLine : Theme.line)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        if let dot { Circle().fill(Color(cgColor: dot)).frame(width: 10, height: 10) }
                        Text(title).font(.figtree(.body, .semibold)).foregroundStyle(Theme.ink)
                    }
                    if !detail.isEmpty {
                        Text(detail).font(.figtree(.subheadline)).foregroundStyle(Theme.inkMute)
                    }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(ticked ? .isSelected : [])
    }
}

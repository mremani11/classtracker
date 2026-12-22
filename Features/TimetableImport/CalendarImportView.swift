import SwiftUI
import UIKit
import ClassDomain

/// Classes from the phone's calendars: which calendars, which dates (the next 2 weeks at first), and which
/// of the events are classes. The choice goes on to the check screen.
struct CalendarImportView: View {
    /// Closes the whole import, once it's saved.
    var onDone: () -> Void

    @State private var found: TimetableImportResult?

    @State private var reader = CalendarReader()
    @State private var access = CalendarReader.access
    @State private var calendars: [CalendarReader.Choice] = []
    @State private var chosen: Set<String> = []
    @State private var from = Calendar.current.startOfDay(for: .now)
    /// The last day looked at.
    @State private var to = Calendar.current.date(byAdding: .day, value: 13, to: Calendar.current.startOfDay(for: .now)) ?? .now
    @State private var candidates: [CalendarCandidate] = []
    @State private var ticked: Set<String> = []
    /// Everything seen so far, so a class unticked by hand stays that way when the dates change.
    @State private var seen: Set<String> = []
    @State private var loaded = false

    var body: some View {
        Group {
            switch access {
            case .allowed: form
            case .refused: refused
            case .notAsked: Color.clear
            }
        }
        .background(Theme.background)
        .navigationTitle("Your calendars")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $found) { ImportCheckView(result: $0, onDone: onDone) }
        .task {
            access = await reader.requestAccess()
            load()
        }
    }

    // MARK: No access

    private var refused: some View {
        VStack(spacing: 18) {
            Text("Tendance can’t see your calendars. Allow full access in Settings to find your classes.")
                .multilineTextAlignment(.center)
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            .buttonStyle(PrimaryButtonStyle())
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            access = CalendarReader.access
            load()
        }
    }

    // MARK: Choosing

    private var form: some View {
        Form {
            Section {
                if candidates.isEmpty {
                    Text("No events with a time in these calendars and dates.").foregroundStyle(Theme.inkMute)
                }
                ForEach(candidates) { c in
                    TickRow(title: c.name, detail: detail(c), ticked: ticked.contains(c.id)) {
                        if ticked.contains(c.id) { ticked.remove(c.id) } else { ticked.insert(c.id) }
                    }
                }
            } header: {
                Text("Which events are classes?")
            }
            .cardRows()

            Section {
                DatePicker("From", selection: $from, displayedComponents: .date)
                DatePicker("To", selection: $to, in: from..., displayedComponents: .date)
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
                .disabled(picked.isEmpty)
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
        c.classes.map { one in
            ClassText.summary(ClassDraft(imported: one, termStart: from, termEnd: to, calendar: .current))
        }.joined(separator: " · ")
    }

    private func load() {
        guard access == .allowed, !loaded else { return }
        loaded = true
        calendars = reader.calendars()
        chosen = Set(calendars.map(\.id))
        search()
    }

    private func search() {
        guard access == .allowed else { return }
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: from)
        // EventKit looks at 4 years at most; a year is plenty for a term.
        let latest = calendar.date(byAdding: .year, value: 1, to: start) ?? start
        let end = min(calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: to)) ?? to, latest)
        guard start < end else { return }
        let range = DateInterval(start: start, end: end)
        candidates = CalendarRepetition.candidates(reader.events(in: chosen, range: range), in: range, calendar: calendar)
        for c in candidates where !seen.contains(c.id) {
            seen.insert(c.id)
            if c.looksLikeClass { ticked.insert(c.id) }
        }
    }

    private func finish() {
        found = TimetableImportResult(classes: TimetableImport.ordered(picked.flatMap(\.classes)))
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

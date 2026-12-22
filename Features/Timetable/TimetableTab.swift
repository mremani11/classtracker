import SwiftUI
import SwiftData

/// The timetable (SwiftData is its source of truth): classes and watched places.
/// Every change is pushed into `TrackingEngine.shared.schedule`.
struct TimetableTab: View {
    var body: some View {
        NavigationStack {
            TimetableList()
        }
        .modelContainer(TimetableStore.container)
    }
}

private struct TimetableList: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \TimetableClass.name) private var classes: [TimetableClass]
    @Query(sort: \TimetablePlace.name) private var places: [TimetablePlace]

    @State private var editingPlace: TimetablePlace?
    @State private var addingRing: RingChoice?
    @State private var trackerSummary = ""

    private var active: [TimetableClass] { classes.filter { $0.archivedAt == nil } }

    var body: some View {
        List {
            Section {
                if active.isEmpty {
                    Text("No classes yet. Tap + to add your first one.").foregroundStyle(Theme.inkMute)
                }
                ForEach(active) { c in
                    NavigationLink {
                        ClassEditorView(existing: c)
                    } label: {
                        ClassRow(entry: c.entry, placeName: placeName(c.placeID))
                    }
                }
                .onDelete(perform: deleteClasses)
            } header: {
                Text("Classes")
            } footer: {
                Text("Deleting a class stops it from today on; past sessions stay in your history.")
            }
            .cardRows()

            Section {
                ForEach(places) { p in
                    Button {
                        editingPlace = p
                    } label: {
                        PlaceRow(place: p, classCount: active.filter { $0.placeID == p.placeID }.count)
                    }
                    .foregroundStyle(Theme.ink)
                    .deleteDisabled(isUsed(p))
                }
                .onDelete(perform: deletePlaces)
                if !places.contains(where: { $0.kind == .homeRing }) {
                    Button("Add home ring…") { addingRing = RingChoice(kind: .homeRing) }
                }
                if !places.contains(where: { $0.kind == .campusRing }) {
                    Button("Add campus ring…") { addingRing = RingChoice(kind: .campusRing) }
                }
            } header: {
                Text("Places")
            } footer: {
                Text("Adding home is optional. It only helps the app wake up a little earlier before class, and your home location never leaves this phone. Without it, entering a class building or the campus ring (~600 m) still works. A building used by a class can't be deleted.")
            }
            .cardRows()

            Section("Tracker") {
                Text(trackerSummary).font(.figtree(.footnote)).foregroundStyle(Theme.inkMute)
                Button("Re-send timetable to tracker") {
                    TimetableSync.push(context)
                    refreshSummary()
                }
            }
            .cardRows()
        }
        .themedList()
        .navigationTitle("Timetable")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                NavigationLink {
                    ClassEditorView(existing: nil)
                } label: {
                    Label("Add class", systemImage: "plus")
                }
            }
        }
        .sheet(item: $editingPlace) { place in
            PlacePickerView(title: place.name,
                            initial: PlaceDraft(name: place.name, latitude: place.latitude,
                                                longitude: place.longitude, radius: place.radius),
                            defaultName: place.name, defaultRadius: place.radius,
                            radiusRange: place.kind == .building ? 50...1000 : 100...3000) { draft in
                var p = place.watchedPlace
                p.name = draft.name
                p.latitude = draft.latitude
                p.longitude = draft.longitude
                p.radius = draft.radius
                place.update(from: p)
                TimetableSync.push(context)
                refreshSummary()
            }
        }
        .sheet(item: $addingRing) { choice in
            let kind = choice.kind
            PlacePickerView(title: kind == .homeRing ? "Home ring" : "Campus ring", initial: nil,
                            defaultName: kind == .homeRing ? "Home" : "Campus",
                            defaultRadius: kind == .homeRing ? TimetableConversion.defaultHomeRadius
                                                             : TimetableConversion.defaultCampusRadius,
                            radiusRange: 100...3000) { draft in
                context.insert(TimetablePlace(place: WatchedPlace(
                    id: UUID().uuidString, name: draft.name, kind: kind,
                    latitude: draft.latitude, longitude: draft.longitude, radius: draft.radius)))
                TimetableSync.push(context)
                refreshSummary()
            }
        }
        .onAppear(perform: refreshSummary)
    }

    private func placeName(_ id: String) -> String {
        places.first { $0.placeID == id }?.name ?? "Unknown place"
    }

    /// Used by any class, current or past (past sessions still point at it).
    private func isUsed(_ p: TimetablePlace) -> Bool {
        p.kind == .building && classes.contains { c in
            c.placeID == p.placeID || c.entry.retired.contains { $0.placeID == p.placeID }
        }
    }

    private func deleteClasses(at offsets: IndexSet) {
        let calendar = Calendar.current
        for c in offsets.map({ active[$0] }) {
            if let archived = TimetableConversion.archive(c.entry, today: .now, calendar: calendar) {
                c.update(from: archived)
            } else {
                context.delete(c)
            }
        }
        TimetableSync.push(context)
        refreshSummary()
    }

    private func deletePlaces(at offsets: IndexSet) {
        for p in offsets.map({ places[$0] }) where !isUsed(p) {
            context.delete(p)
        }
        TimetableSync.push(context)
        refreshSummary()
    }

    private func refreshSummary() {
        let s = TrackingEngine.shared.schedule
        let tests = s.meetings.filter(\.isTest).count
        trackerSummary = "Tracker has \(s.meetings.count - tests) class meetings, \(tests) test classes, \(s.places.count) places."
    }
}

/// Which ring the "Add … ring" sheet is for.
private struct RingChoice: Identifiable {
    var kind: WatchedPlace.Kind
    var id: String { kind.rawValue }
}

private struct ClassRow: View {
    var entry: TimetableEntry
    var placeName: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(entry.name).font(.figtree(.headline))
            Text("\(entry.weekdays.sorted { ($0 + 5) % 7 < ($1 + 5) % 7 }.map(WeekdayPicker.short).joined(separator: " ")) · \(hm(entry.startMinute))–\(hm(entry.endMinute))")
                .font(.figtree(.subheadline))
            Text("\(placeName) · \(entry.termStart.formatted(date: .abbreviated, time: .omitted)) – \(entry.termEnd.formatted(date: .abbreviated, time: .omitted))")
                .font(.figtree(.caption)).foregroundStyle(Theme.inkMute)
        }
    }

    private func hm(_ minute: Int) -> String {
        ClassEditorView.time(minute).formatted(date: .omitted, time: .shortened)
    }
}

private struct PlaceRow: View {
    var place: TimetablePlace
    var classCount: Int

    var body: some View {
        HStack {
            Image(systemName: symbol).foregroundStyle(.tint).frame(width: 24)
            VStack(alignment: .leading) {
                Text(place.name)
                Text("\(kindName) · \(Int(place.radius)) m" + (place.kind == .building ? " · \(classCount) class\(classCount == 1 ? "" : "es")" : ""))
                    .font(.figtree(.caption)).foregroundStyle(Theme.inkMute)
            }
        }
    }

    private var symbol: String {
        switch place.kind {
        case .building: return "building.columns"
        case .homeRing: return "house"
        case .campusRing: return "circle.dashed"
        case .gym: return "dumbbell"
        }
    }

    private var kindName: String {
        switch place.kind {
        case .building: return "Building"
        case .homeRing: return "Home ring"
        case .campusRing: return "Campus ring"
        case .gym: return "Gym"
        }
    }
}

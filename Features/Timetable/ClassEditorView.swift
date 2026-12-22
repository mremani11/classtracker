import SwiftUI
import SwiftData

/// Add or edit one class: name, building (map), weekdays, start/end time, term dates.
/// Saving writes SwiftData and pushes the whole timetable into the tracker.
struct ClassEditorView: View {
    /// nil = adding a new class.
    let existing: TimetableClass?

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \TimetablePlace.name) private var allPlaces: [TimetablePlace]

    @State private var name = ""
    @State private var placeID: String?
    /// A new building picked on the map that didn't match an existing one (inserted on save).
    @State private var newPlace: WatchedPlace?
    @State private var placeNote = ""
    @State private var weekdays: Set<Int> = []
    @State private var start = ClassEditorView.time(9 * 60)
    @State private var end = ClassEditorView.time(9 * 60 + 50)
    @State private var termStart = Calendar.current.startOfDay(for: .now)
    @State private var termEnd = Calendar.current.date(byAdding: .month, value: 4, to: Calendar.current.startOfDay(for: .now))!
    @State private var showMap = false
    @State private var loaded = false

    private var buildings: [TimetablePlace] { allPlaces.filter { $0.kind == .building } }

    private var startMinute: Int { Self.minute(of: start) }
    private var endMinute: Int { Self.minute(of: end) }

    private var problem: String? {
        if name.trimmingCharacters(in: .whitespaces).isEmpty { return "Give the class a name." }
        if placeID == nil && newPlace == nil { return "Choose the building on the map." }
        if weekdays.isEmpty { return "Pick at least one weekday." }
        if endMinute <= startMinute { return "The class must end after it starts (same day)." }
        if Calendar.current.startOfDay(for: termEnd) < Calendar.current.startOfDay(for: termStart) { return "The term must end after it starts." }
        return nil
    }

    var body: some View {
        Form {
            Section("Class") {
                TextField("Name (e.g. Bio 101)", text: $name)
            }
            .cardRows()

            Section {
                if let p = newPlace {
                    LabeledContent("New building", value: p.name)
                }
                Picker("Building", selection: $placeID) {
                    Text(newPlace == nil ? "None" : "New: \(newPlace!.name)").tag(String?.none)
                    ForEach(buildings) { place in
                        Text(place.name).tag(Optional(place.placeID))
                    }
                }
                .onChange(of: placeID) { _, id in
                    if id != nil { newPlace = nil; placeNote = "" }
                }
                Button("Choose on map…") { showMap = true }
                if !placeNote.isEmpty {
                    Text(placeNote).font(.figtree(.footnote)).foregroundStyle(Theme.inkMute)
                }
            } header: {
                Text("Building")
            } footer: {
                Text("Classes in the same building share one zone. A pin within 30 m of a saved building reuses it.")
            }
            .cardRows()

            Section("When") {
                WeekdayPicker(selection: $weekdays)
                DatePicker("Starts", selection: $start, displayedComponents: .hourAndMinute)
                DatePicker("Ends", selection: $end, displayedComponents: .hourAndMinute)
                LabeledContent("Length", value: "\(max(0, endMinute - startMinute)) min")
            }
            .cardRows()

            Section {
                DatePicker("First day", selection: $termStart, displayedComponents: .date)
                DatePicker("Last day", selection: $termEnd, displayedComponents: .date)
            } header: {
                Text("Term")
            } footer: {
                if existing != nil {
                    Text("Changes apply from the next session that hasn't started: today, or tomorrow if today's class has already begun. Past sessions keep the old time and place.")
                }
            }
            .cardRows()

            if let problem {
                Section { Text(problem).foregroundStyle(Theme.accentLine) }
                .cardRows()
            }
        }
        .themedList()
        .navigationTitle(existing == nil ? "Add class" : "Edit class")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { save() }.disabled(problem != nil)
            }
        }
        .sheet(isPresented: $showMap) {
            PlacePickerView(title: "Building", initial: currentDraft, defaultName: name.isEmpty ? "Building" : name,
                            defaultRadius: TimetableConversion.defaultBuildingRadius) { draft in
                pick(draft)
            }
        }
        .onAppear(perform: load)
    }

    private var currentDraft: PlaceDraft? {
        if let p = newPlace { return PlaceDraft(name: p.name, latitude: p.latitude, longitude: p.longitude, radius: p.radius) }
        if let id = placeID, let p = buildings.first(where: { $0.placeID == id }) {
            return PlaceDraft(name: p.name, latitude: p.latitude, longitude: p.longitude, radius: p.radius)
        }
        return nil
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        guard let e = existing?.entry else { return }
        name = e.name
        placeID = e.placeID
        weekdays = Set(e.weekdays)
        start = Self.time(e.startMinute)
        end = Self.time(e.endMinute)
        termStart = e.termStart
        termEnd = e.termEnd
    }

    private func pick(_ draft: PlaceDraft) {
        if let match = TimetableConversion.matchingPlace(latitude: draft.latitude, longitude: draft.longitude,
                                                         in: buildings.map(\.watchedPlace)) {
            newPlace = nil
            placeID = match.id
            placeNote = "Within 30 m of \(match.name), so this class shares that building's zone."
        } else {
            placeID = nil
            newPlace = WatchedPlace(id: UUID().uuidString, name: draft.name, kind: .building,
                                    latitude: draft.latitude, longitude: draft.longitude, radius: draft.radius)
            placeNote = "New building, radius \(Int(draft.radius)) m."
        }
    }

    private func save() {
        guard problem == nil else { return }
        let calendar = Calendar.current
        let resolvedPlaceID: String
        if let p = newPlace {
            context.insert(TimetablePlace(place: p))
            resolvedPlaceID = p.id
        } else if let id = placeID {
            resolvedPlaceID = id
        } else { return }

        let edited = TimetableEntry(id: existing?.classID ?? UUID().uuidString,
                                    name: name.trimmingCharacters(in: .whitespaces), placeID: resolvedPlaceID,
                                    weekdays: weekdays.sorted(), startMinute: startMinute, endMinute: endMinute,
                                    termStart: calendar.startOfDay(for: termStart),
                                    termEnd: calendar.startOfDay(for: termEnd))
        if let existing {
            let updated = TimetableConversion.applyEdit(old: existing.entry, edited: edited, now: .now, calendar: calendar)
            existing.update(from: updated)
        } else {
            context.insert(TimetableClass(entry: edited))
        }
        TimetableSync.push(context)
        dismiss()
    }

    // MARK: Time helpers (minutes after midnight <-> a Date today)

    static func time(_ minute: Int) -> Date {
        Calendar.current.date(byAdding: .minute, value: minute, to: Calendar.current.startOfDay(for: .now)) ?? .now
    }

    static func minute(of date: Date) -> Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }
}

/// Seven toggle buttons, Monday first. Values are Calendar weekdays (1 = Sunday).
struct WeekdayPicker: View {
    @Binding var selection: Set<Int>

    private static let order = [2, 3, 4, 5, 6, 7, 1]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Self.order, id: \.self) { day in
                let on = selection.contains(day)
                Button {
                    if on { selection.remove(day) } else { selection.insert(day) }
                } label: {
                    Text(Self.short(day))
                        .font(.figtree(.caption, .bold))
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .background(on ? Theme.ink : Theme.raised, in: RoundedRectangle(cornerRadius: 8))
                        .foregroundStyle(on ? Theme.background : Theme.ink)
                }
                .buttonStyle(.plain)
            }
        }
    }

    static func short(_ weekday: Int) -> String {
        let symbols = Calendar.current.shortWeekdaySymbols   // index 0 = Sunday
        return symbols[(weekday - 1 + 7) % 7]
    }
}

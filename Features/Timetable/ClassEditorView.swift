import SwiftUI
import SwiftData
import ClassDomain

/// Add or edit one class: name, room, days, how often (every week, every 2 weeks, exact days), time,
/// term, and "Not on this week" for its next classes. A building is optional and only matters with
/// location on. Saving writes SwiftData and pushes the whole timetable into the tracker.
struct ClassEditorView: View {
    /// nil = adding a new class.
    let existing: TimetableClass?
    /// Called after saving instead of just going back (the import flow closes itself).
    var onSaved: (() -> Void)?

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \TimetablePlace.name) private var allPlaces: [TimetablePlace]

    @State private var draft = ClassDraft()
    /// As it was when it opened, to know if there is anything to lose.
    @State private var original = ClassDraft()
    /// A new building picked on the map that didn't match an existing one (inserted on save).
    @State private var newPlace: WatchedPlace?
    @State private var placeNote = ""
    @State private var showMap = false
    @State private var loaded = false

    init(existing: TimetableClass?, onSaved: (() -> Void)? = nil) {
        self.existing = existing
        self.onSaved = onSaved
    }

    private var buildings: [TimetablePlace] { allPlaces.filter { $0.kind == .building } }

    /// Most people never turn location on, so they don't see a building here.
    private var showsBuilding: Bool { LocationSetting.isOn || draft.placeID != ClassMeeting.noPlaceID || newPlace != nil }

    private var hasChanges: Bool { loaded && (draft != original || newPlace != nil) }

    var body: some View {
        Form {
            if let change { changeSection(change) }

            if let existing {
                NextClassesSection(classID: existing.classID)
            }

            ClassFormSections(draft: $draft, hasChanges: hasChanges)

            if draft.howOften != .exactDays {
                Section {
                    DayRow(title: "First day", date: $draft.termStart)
                    DayRow(title: "Last day", date: $draft.termEnd)
                } header: {
                    Text("Term")
                }
                .cardRows()
            }

            if showsBuilding { buildingSection }

            if existing != nil {
                Section {
                    EmptyView()
                } footer: {
                    Text(change?.changesOn.map { LaterChangeText.belowForm($0) }
                         ?? "Changes start with the next class that hasn't begun. Past classes stay as they were.")
                }
            }

            if let problem = draft.problem() {
                Section { Text(problem).foregroundStyle(Theme.accentLine) }
                    .cardRows()
            }
        }
        .themedList()
        .navigationTitle(existing == nil ? "Add class" : "Edit class")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { save() }.disabled(draft.problem() != nil)
            }
        }
        .sheet(isPresented: $showMap) {
            PlacePickerView(title: "Building", initial: currentPlace, defaultName: draft.name.isEmpty ? "Building" : draft.name,
                            defaultRadius: TimetableConversion.defaultBuildingRadius) { place in
                pick(place)
            }
        }
        .asksBeforeLeaving(hasChanges)
        .onAppear(perform: load)
    }

    private var buildingSection: some View {
        Section {
            Picker("Building", selection: Binding(
                get: { draft.placeID },
                set: { id in
                    draft.placeID = id
                    newPlace = nil
                    placeNote = ""
                }
            )) {
                if let newPlace { Text("New: \(newPlace.name)").tag(newPlace.id) }
                Text("No place").tag(ClassMeeting.noPlaceID)
                ForEach(buildings) { place in
                    Text(place.name).tag(place.placeID)
                }
            }
            Button("Choose on map…") { showMap = true }
            if !placeNote.isEmpty {
                Text(placeNote).font(.figtree(.footnote)).foregroundStyle(Theme.inkMute)
            }
        } header: {
            Text("Building (optional)")
        } footer: {
            Text("Only used when Location is on. Without a building, a photo, a friend or a note counts the class.")
        }
        .cardRows()
    }

    /// Set while it still has other times until some day. The form has the ones after that.
    private var change: ClassNowText? {
        guard let existing else { return nil }
        let text = ClassNowText(existing.entry) { id in allPlaces.first { $0.placeID == id }?.name }
        return text.changesOn == nil ? nil : text
    }

    private func changeSection(_ change: ClassNowText) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text("\(ClassText.summary(ClassDraft(entry: change.now))) · \(change.place)")
                ForEach(change.coming, id: \.self) { Text($0).foregroundStyle(Theme.inkMute) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
        } header: {
            Text("Now")
        } footer: {
            if let day = change.changesOn { Text(LaterChangeText.aboveForm(day)) }
        }
        .cardRows()
    }

    private var currentPlace: PlaceDraft? {
        if let p = newPlace { return PlaceDraft(name: p.name, latitude: p.latitude, longitude: p.longitude, radius: p.radius) }
        if let p = buildings.first(where: { $0.placeID == draft.placeID }) {
            return PlaceDraft(name: p.name, latitude: p.latitude, longitude: p.longitude, radius: p.radius)
        }
        return nil
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        if let existing { draft = ClassDraft(entry: existing.entry, room: ClassRoomStore.room(for: existing.classID)) }
        original = draft
    }

    private func pick(_ place: PlaceDraft) {
        if let match = TimetableConversion.matchingPlace(latitude: place.latitude, longitude: place.longitude,
                                                         in: buildings.map(\.watchedPlace)) {
            newPlace = nil
            draft.placeID = match.id
            placeNote = "Within 30 m of \(match.name), so the app uses that building for this class too."
        } else {
            let new = WatchedPlace(id: UUID().uuidString, name: place.name, kind: .building,
                                   latitude: place.latitude, longitude: place.longitude, radius: place.radius)
            newPlace = new
            draft.placeID = new.id
            placeNote = "New building, radius \(Int(place.radius)) m."
        }
    }

    private func save() {
        let calendar = Calendar.current
        guard existing?.hasUnreadablePast != true else { return Feedback.shared.result(of: TimetableSync.problem, done: "") }
        guard let edited = draft.entry(id: existing?.classID ?? UUID().uuidString, calendar: calendar) else { return }
        let changesOn = change?.changesOn
        if let newPlace, newPlace.id == edited.placeID {
            context.insert(TimetablePlace(place: newPlace))
        }
        if let existing {
            let before = existing.entry
            let after = TimetableConversion.applyEdit(old: before, edited: edited, now: .now, calendar: calendar)
            existing.update(from: after)
            ClassRoomStore.follow(before, to: after)
        } else {
            context.insert(TimetableClass(entry: edited))
        }
        ClassRoomStore.set(draft.room, for: edited.id)
        Feedback.shared.result(of: TimetableSync.push(context) ? nil : TimetableSync.problem,
                               done: changesOn.map { LaterChangeText.saved(edited.name, $0) } ?? "\(edited.name) saved")
        if let onSaved { onSaved() } else { dismiss() }
    }
}

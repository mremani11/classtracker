import SwiftUI
import SwiftData
import ClassDomain

/// The timetable (SwiftData is its source of truth): classes, bringing them in from a screenshot or a
/// calendar, "Not on this week", and watched places when location is on.
/// Every change is pushed into `TrackingEngine.shared.schedule`.
struct TimetableTab: View {
    var body: some View {
        TimetableGate {
            NavigationStack {
                TimetableList()
            }
        }
        .showsFeedback(.above(0))
    }
}

private struct TimetableList: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \TimetableClass.name) private var classes: [TimetableClass]
    @Query(sort: \TimetablePlace.name) private var places: [TimetablePlace]

    @State private var editingPlace: TimetablePlace?
    @State private var addingRing: RingChoice?
    @State private var trackerSummary = ""
    @State private var importing = false
    /// The first class is being added: then the question about reminders comes, if it never did.
    @State private var hadNoClasses = false
    @State private var askingForReminders = false
    /// The class just taken off, shown with an Undo.
    @State private var justOff: ClassOccurrence?
    @State private var errorText: String?
    /// Swiped away, waiting for "Delete" in the question.
    @State private var deletingClass: TimetableClass?
    @State private var deletingPlace: TimetablePlace?

    private var active: [TimetableClass] { classes.filter { $0.archivedAt == nil } }

    var body: some View {
        List {
            if let occ = justOff, NotOnThisWeekStore.isMarked(occ.id) {
                offNotice(occ)
            }

            Section {
                if active.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("You have no classes yet.").foregroundStyle(Theme.inkMute)
                        Button("Bring in your timetable") { importing = true }
                            .buttonStyle(PrimaryButtonStyle())
                    }
                    .padding(.vertical, 6)
                } else {
                    ForEach(Array(active.enumerated()), id: \.element.classID) { index, c in
                        row(c, index)
                    }
                    Button {
                        importing = true
                    } label: {
                        Label("Bring in more classes", systemImage: "square.and.arrow.down")
                            .font(.figtree(.body, .semibold))
                            .frame(minHeight: 44)
                    }
                }
            } header: {
                Text("Classes")
            } footer: {
                if !active.isEmpty {
                    Text("Deleting a class stops it from today on; past classes stay in your history.")
                }
            }
            .cardRows()

            if !active.isEmpty || BreakStore.read()?.list.isEmpty != true { BreaksSection() }

            // Places only matter with location on, which most people never turn on.
            if LocationSetting.isOn || !places.isEmpty {
                placesSection
                if TestScreens.areShown() { trackerSection }
            }
        }
        .themedList()
        .navigationTitle("Timetable")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                NavigationLink {
                    ClassEditorView(existing: nil).plainBack()
                } label: {
                    Label("Add class", systemImage: "plus")
                }
            }
        }
        .fullScreenCover(isPresented: $importing, onDismiss: cameBack) {
            TimetableImportFlow { importing = false }
        }
        .sheet(isPresented: $askingForReminders) {
            RemindersPage { askingForReminders = false }.tendanceTheme()
        }
        .questions {
            $0
                .alert("That didn't work", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text(errorText ?? "")
                }
                .alert(deletingClass.map { "Delete \($0.name)?" } ?? "",
                       isPresented: Binding(get: { deletingClass != nil }, set: { if !$0 { deletingClass = nil } }), presenting: deletingClass) { c in
                    Button("Delete", role: .destructive) { deleteClass(c) }
                    Button("Cancel", role: .cancel) {}
                } message: { c in
                    Text(DeleteText.message(c.entry, today: .now, calendar: .current, photos: PhotoStore.shared.photos))
                }
                .alert(deletingPlace.map { "Delete \($0.name)?" } ?? "",
                       isPresented: Binding(get: { deletingPlace != nil }, set: { if !$0 { deletingPlace = nil } }), presenting: deletingPlace) { p in
                    Button("Delete", role: .destructive) { deletePlace(p) }
                    Button("Cancel", role: .cancel) {}
                } message: { _ in
                    Text("The app stops watching this place. Your classes and history don’t change.")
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
            PlacePickerView(title: kind == .homeRing ? "Your home" : "Your campus", initial: nil,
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
        .onAppear(perform: cameBack)
    }

    /// Opened, or back from the import or the class editor.
    private func cameBack() {
        refreshSummary()
        let isEmpty = !Reminders.hasClasses()
        let hasFirstClass = hadNoClasses && !isEmpty
        hadNoClasses = isEmpty
        guard hasFirstClass else { return }
        Task { if await Reminders.canAsk() { askingForReminders = true } }
    }

    private func row(_ c: TimetableClass, _ index: Int) -> some View {
        // Read so the row redraws after "It's not on" here, in the editor or on Me.
        let _ = AppDataModel.shared.lastLoaded
        let next = NextClasses.of(c.classID)
        let off = next.filter { NotOnThisWeekStore.isMarked($0.id) }
        let text = ClassNowText(c.entry) { id in places.first { $0.placeID == id }?.name }
        return NavigationLink {
            ClassEditorView(existing: c).plainBack()
        } label: {
            ClassRow(entry: text.now, index: index, place: text.place, coming: text.coming, off: off.map(\.start))
        }
        .swipeActions(edge: .leading) {
            if let first = next.first {
                let isOff = off.contains(first)
                Button(isOff ? "Undo off" : "Not on \(ClassText.shortDay(first.start))") {
                    errorText = NextClasses.set(!isOff, first)
                    justOff = isOff || errorText != nil ? nil : first
                }
                .tint(Color(uiColor: ThemeToken.inkMute.uiColor))
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            // Not `role: .destructive`: that takes the row away before the question is answered.
            Button("Delete") { deletingClass = c }.tint(.red)
        }
    }

    /// "Friday's BIO is off", with Undo (docs/design/screens/04-class-not-on-done.jpg).
    private func offNotice(_ occ: ClassOccurrence) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text("\(occ.start.formatted(.dateTime.weekday(.wide)))’s \(occ.meeting.className) is off")
                    .titleFont(size: 23, relativeTo: .title2)
                Text("It won’t count for or against you. Your crews can see you changed it.")
                    .font(.figtree(.callout))
                    .foregroundStyle(Theme.inkMute)
                Button("Undo") {
                    errorText = NextClasses.set(false, occ)
                    justOff = nil
                }
                .font(.figtree(size: 16, .bold, relativeTo: .body))
                .foregroundStyle(Theme.accentLine)
                .frame(minHeight: 44)
                .buttonStyle(.borderless)
            }
        }
        .listRowBackground(Color.clear)
    }

    private var placesSection: some View {
        Section {
            ForEach(places) { p in
                Button {
                    editingPlace = p
                } label: {
                    PlaceRow(place: p, classCount: active.filter { $0.placeID == p.placeID }.count)
                }
                .foregroundStyle(Theme.ink)
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    if !isUsed(p) { Button("Delete") { deletingPlace = p }.tint(.red) }
                }
            }
            if !places.contains(where: { $0.kind == .homeRing }) {
                Button("Add your home…") { addingRing = RingChoice(kind: .homeRing) }
            }
            if !places.contains(where: { $0.kind == .campusRing }) {
                Button("Add your campus…") { addingRing = RingChoice(kind: .campusRing) }
            }
        } header: {
            Text("Places")
        } footer: {
            Text("Adding home is optional. It only helps the app wake up a little earlier before class, and your home location never leaves this phone. Without it, arriving at a class building or on campus still works. A building used by a class can't be deleted.")
        }
        .cardRows()
    }

    private var trackerSection: some View {
        Section("For testing") {
            Text(trackerSummary).font(.figtree(.footnote)).foregroundStyle(Theme.inkMute)
            Button("Re-send timetable to tracker") {
                push(done: "Timetable sent to the tracker")
            }
        }
        .cardRows()
    }

    /// Used by any class, current or past (past sessions still point at it).
    private func isUsed(_ p: TimetablePlace) -> Bool {
        p.kind == .building && classes.contains { c in
            c.placeID == p.placeID || c.entry.retired.contains { $0.placeID == p.placeID }
        }
    }

    /// Saves, and says how that went.
    private func push(done: String) {
        Feedback.shared.result(of: TimetableSync.push(context) ? nil : TimetableSync.problem, done: done)
        refreshSummary()
    }

    private func deleteClass(_ c: TimetableClass) {
        guard !c.hasUnreadablePast else {
            errorText = "Its past classes can’t be read right now, so nothing was changed. Try again in a moment."
            return
        }
        let name = c.name   // it may be gone after this
        if let archived = TimetableConversion.archive(c.entry, today: .now, calendar: .current, photos: PhotoStore.shared.photos) {
            c.update(from: archived)
        } else {
            ClassRoomStore.forget(c.classID)
            context.delete(c)
        }
        push(done: "\(name) deleted")
    }

    private func deletePlace(_ p: TimetablePlace) {
        guard !isUsed(p) else { return }
        let name = p.name
        context.delete(p)
        push(done: "\(name) deleted")
    }

    private func refreshSummary() {
        let s = TrackingEngine.shared.schedule
        let tests = s.meetings.filter(\.isTest).count
        trackerSummary = "Tracker has \(s.meetings.count - tests) class meetings, \(tests) test classes, \(s.places.count) places."
    }
}

/// What deleting a class does, in words.
enum DeleteText {
    static func message(_ entry: TimetableEntry, today: Date, calendar: Calendar, photos: [PhotoRecord] = []) -> String {
        guard !TimetableConversion.countsToday(entry, photos: photos, now: today, calendar: calendar) else {
            return "It stops after today’s class, which counts because of your photo. Your past classes and their results stay in your history and keep counting."
        }
        guard TimetableConversion.hasPast(entry, today: today, calendar: calendar) || !entry.retired.isEmpty else {
            return "It has no past classes, so nothing of it stays."
        }
        return "It stops from today on. Your past classes and their results stay in your history and keep counting."
    }
}

/// Which ring the "Add … ring" sheet is for.
private struct RingChoice: Identifiable {
    var kind: WatchedPlace.Kind
    var id: String { kind.rawValue }
}

/// One class in the list: when and where it is now, then what changes later (`ClassNowText`).
struct ClassRow: View {
    var entry: TimetableEntry
    var index: Int
    /// The room when there is one, else the watched building, else "No place".
    var place: String
    var coming: [String] = []
    /// The coming classes marked "Not on this week".
    var off: [Date]

    var body: some View {
        HStack(spacing: 14) {
            ClassStripe(index: index)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.name).titleFont(size: 20, relativeTo: .title3)
                Text(ClassText.summary(ClassDraft(entry: entry)))
                    .font(.figtree(.subheadline))
                    .foregroundStyle(Theme.inkMute)
                Text(details)
                    .font(.figtree(.caption))
                    .foregroundStyle(Theme.inkMute)
                ForEach(coming, id: \.self) { line in
                    Text(line)
                        .font(.figtree(.subheadline))
                        .foregroundStyle(Theme.inkMute)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !off.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "calendar.badge.minus").accessibilityHidden(true)
                        Text("Off on \(off.map(ClassText.shortDay).joined(separator: ", "))")
                    }
                    .font(.figtree(.subheadline, .semibold))
                    .foregroundStyle(Theme.inkSoft)
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private var details: String {
        guard !entry.recurrence.isExactDates else { return place }
        return "\(place) · until \(entry.termEnd.formatted(date: .abbreviated, time: .omitted))"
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
        case .homeRing: return "Home"
        case .campusRing: return "Campus"
        case .gym: return "Gym"
        }
    }
}

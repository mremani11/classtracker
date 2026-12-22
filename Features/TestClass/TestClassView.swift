import SwiftUI
import CoreLocation
import ClassDomain

/// Adds test classes (home, library, café) and shows today's visit records.
/// Saving writes `TrackingEngine.shared.schedule`, which re-registers regions and reminders.
struct TestClassView: View {
    @State private var name = "Test class"
    @State private var latitude = ""
    @State private var longitude = ""
    @State private var radius = 150.0
    @State private var startsInMinutes = 20
    @State private var durationMinutes = 30
    @State private var locationNote = ""
    @State private var message = ""

    @State private var schedule = Schedule()
    @State private var records: [VisitRecord] = []

    var body: some View {
        Form {
            Section("New test class") {
                TextField("Name", text: $name)
                TextField("Latitude", text: $latitude)
                    .keyboardType(.numbersAndPunctuation)
                TextField("Longitude", text: $longitude)
                    .keyboardType(.numbersAndPunctuation)
                Button("Use my current location") { fillCurrentLocation() }
                if !locationNote.isEmpty {
                    Text(locationNote).font(.figtree(.footnote)).foregroundStyle(Theme.inkMute)
                }
                Stepper("Radius: \(Int(radius)) m", value: $radius, in: 50...1000, step: 25)
                Stepper("Starts in \(startsInMinutes) min", value: $startsInMinutes, in: 0...720, step: 5)
                Stepper("Lasts \(durationMinutes) min", value: $durationMinutes, in: 5...240, step: 5)
                Button("Save test class") { save() }
                    .disabled(Double(latitude) == nil || Double(longitude) == nil || name.isEmpty)
                if !message.isEmpty {
                    Text(message).font(.figtree(.footnote))
                }
            }
            .cardRows()

            Section("Test classes") {
                let tests = schedule.meetings.filter(\.isTest)
                if tests.isEmpty {
                    Text("None yet").foregroundStyle(Theme.inkMute)
                }
                ForEach(tests) { meeting in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(meeting.className).font(.figtree(.headline))
                        Text(Self.describe(meeting, place: schedule.place(id: meeting.placeID)))
                            .font(.figtree(.footnote)).foregroundStyle(Theme.inkMute)
                    }
                }
                .onDelete { offsets in delete(tests: tests, at: offsets) }
            }
            .cardRows()

            Section("Today's records") {
                if records.isEmpty {
                    Text("No records today").foregroundStyle(Theme.inkMute)
                }
                ForEach(records, id: \.occurrenceID) { rec in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(schedule.meetings.first { $0.id == rec.meetingID }?.className ?? rec.meetingID)
                            .font(.figtree(.headline))
                        Text(Self.summary(rec)).font(.figtree(.footnote))
                        Text(Self.timeline(rec)).font(.figtree(.footnote)).foregroundStyle(Theme.inkMute)
                    }
                }
                Button("Reconcile finished classes now") {
                    TrackingEngine.shared.reconcile()
                    reload()
                }
            }
            .cardRows()
        }
        .themedList()
        .navigationTitle("Test classes")
        .onAppear {
            if LocationSetting.isOn { TrackingEngine.shared.requestOneLocation() }
            reload()
        }
        .refreshable { reload() }
    }

    private func reload() {
        schedule = TrackingEngine.shared.schedule
        let calendar = Calendar.current
        records = VisitStore.all().values
            .filter { calendar.isDateInToday($0.scheduledStart) }
            .sorted { $0.scheduledStart > $1.scheduledStart }
    }

    private func fillCurrentLocation() {
        guard let loc = TrackingEngine.shared.lastKnownLocation else {
            locationNote = "No location yet. Wait a few seconds and tap again."
            TrackingEngine.shared.requestOneLocation()
            return
        }
        latitude = String(format: "%.6f", loc.coordinate.latitude)
        longitude = String(format: "%.6f", loc.coordinate.longitude)
        let age = Int(-loc.timestamp.timeIntervalSinceNow)
        locationNote = "±\(Int(loc.horizontalAccuracy)) m, \(age) s old"
        TrackingEngine.shared.requestOneLocation()
    }

    private func save() {
        guard let lat = Double(latitude), let lon = Double(longitude),
              (-90.0...90.0).contains(lat), (-180.0...180.0).contains(lon) else {
            message = "Latitude/longitude not valid."
            return
        }
        let calendar = Calendar.current
        let start = Date().addingTimeInterval(TimeInterval(startsInMinutes * 60))
        let day = calendar.startOfDay(for: start)
        let startMinute = ClassTime.minute(of: start, calendar: calendar)

        let place = WatchedPlace(id: UUID().uuidString, name: name, kind: .building,
                                 latitude: lat, longitude: lon, radius: radius)
        let meeting = ClassMeeting(id: UUID().uuidString, className: name, placeID: place.id,
                                   weekday: calendar.component(.weekday, from: start),
                                   startMinute: startMinute, endMinute: startMinute + durationMinutes,
                                   termStart: day, termEnd: day, isTest: true)
        var s = TrackingEngine.shared.schedule
        s.places.append(place)
        s.meetings.append(meeting)
        TrackingEngine.shared.schedule = s
        CLMonitorAB.shared.sync()
        TrackingLog.write("test_class.add", ["class": name, "startMinute": startMinute,
                                             "duration": durationMinutes, "radius": radius])
        message = "Saved: \(name) at \(Self.time(start)) for \(durationMinutes) min."
        reload()
    }

    private func delete(tests: [ClassMeeting], at offsets: IndexSet) {
        let ids = Set(offsets.map { tests[$0].id })
        var s = TrackingEngine.shared.schedule
        s.meetings.removeAll { ids.contains($0.id) }
        let usedPlaces = Set(s.meetings.map(\.placeID))
        s.places.removeAll { $0.kind == .building && !usedPlaces.contains($0.id) }
        TrackingEngine.shared.schedule = s
        CLMonitorAB.shared.sync()
        TrackingLog.write("test_class.delete", ["count": ids.count])
        reload()
    }

    static func describe(_ m: ClassMeeting, place: WatchedPlace?) -> String {
        let day = DateFormatter.localizedString(from: m.termStart, dateStyle: .short, timeStyle: .none)
        let hm = { (minute: Int) in String(format: "%02d:%02d", (minute / 60) % 24, minute % 60) }
        var text = "\(day) \(hm(m.startMinute))–\(hm(m.endMinute))"
        if let place {
            text += String(format: " · %.5f, %.5f · %ld m", place.latitude, place.longitude, Int(place.radius))
        }
        return text
    }

    static func summary(_ rec: VisitRecord) -> String {
        var text = "\(rec.status.rawValue) · \(rec.minutesPresent) of \(rec.classMinutes) min"
        if rec.attended { text += " · attended" }
        if rec.usedSimulatedLocation { text += " · simulated" }
        return text
    }

    static func timeline(_ rec: VisitRecord) -> String {
        var text = "Class " + time(rec.scheduledStart) + "–" + time(rec.scheduledEnd)
        text += " · arrived " + (rec.arrival.map { time($0) } ?? "-")
        text += " · left " + (rec.leftAt.map { time($0) } ?? "-")
        if rec.checkInTappedAt != nil { text += " · tapped I'm here" }
        return text
    }

    static func time(_ date: Date) -> String {
        DateFormatter.localizedString(from: date, dateStyle: .none, timeStyle: .short)
    }
}

import SwiftUI
import CoreLocation
import ClassDomain

/// Settings → Location: "Count classes without a photo" (docs/design/screens/11-location.jpg,
/// `docs/design/source/PickLoc.html`). Off by default. Turning it on asks for location permission
/// right then. The sentence and the day's timeline say exactly what `TrackingEngine` does: change them together.
struct LocationSettingView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var isOn = LocationSetting.isOn
    @State private var authorization: CLAuthorizationStatus = .notDetermined
    @State private var precise = true
    @State private var rows: [LocationTimeline.Row] = []
    @State private var hasClasses = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Count classes without a photo")
                    .titleFont(size: 38, relativeTo: .largeTitle)
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(LocationTimeline.explanation)
                    .font(.figtree(size: 16, relativeTo: .callout))
                    .foregroundStyle(Theme.inkMute)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12)

                Group {
                    if rows.isEmpty {
                        Text(hasClasses
                             ? "None of your coming classes has a place, so nothing is checked. Open a class in your timetable to add one."
                             : "Add your timetable first, with a place for each class.")
                            .font(.figtree(size: 16, relativeTo: .callout))
                            .foregroundStyle(Theme.inkMute)
                    } else {
                        LocationTimelineView(rows: rows)
                    }
                }
                .padding(.top, 40)

                if isOn, let note = permissionNote {
                    permissionSection(note)
                        .padding(.top, 24)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .safeAreaInset(edge: .bottom) {
            toggleButton
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .background(Theme.background)
        }
        .background(Theme.background)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: TrackingEngine.authorizationChanged)) { _ in
            refresh()
        }
    }

    @ViewBuilder
    private var toggleButton: some View {
        if isOn {
            Button("On ✓ Tap to turn off") { toggle() }
                .buttonStyle(QuietPillButtonStyle())
        } else {
            Button("Turn it on") { toggle() }
                .buttonStyle(PrimaryButtonStyle())
        }
    }

    // MARK: Permission (only while the setting is on)

    private enum PermissionNote {
        case waiting, denied, whileUsing, notPrecise
    }

    private var permissionNote: PermissionNote? {
        switch authorization {
        case .notDetermined: return .waiting
        case .denied, .restricted: return .denied
        case .authorizedWhenInUse: return .whileUsing
        case .authorizedAlways: return precise ? nil : .notPrecise
        @unknown default: return nil
        }
    }

    @ViewBuilder
    private func permissionSection(_ note: PermissionNote) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            switch note {
            case .waiting:
                noteText("Answer the location question to start.")
            case .denied:
                noteText("Location is off for Tendance in the iPhone's Settings, so nothing is checked. Photos still count your classes.")
                OpenSettingsButton()
            case .whileUsing:
                noteText("To check when Tendance is closed, allow location Always.")
                Button("Allow Always") { TrackingEngine.shared.requestAlwaysUpgrade() }
                noteText("If no prompt appears, open the iPhone's Settings, find Tendance, tap Location and pick Always.")
                OpenSettingsButton()
            case .notPrecise:
                noteText("Turn on Precise Location for Tendance in the iPhone's Settings. The app can't tell which building you're in without it.")
                OpenSettingsButton()
            }
        }
        .font(.figtree(.callout, .semibold))
        .tint(Theme.accentLine)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardBackground()
    }

    private func noteText(_ text: String) -> some View {
        Text(text)
            .font(.figtree(.footnote))
            .foregroundStyle(Theme.inkSoft)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Actions

    private func toggle() {
        TrackingEngine.shared.setLocationEnabled(!isOn)
        refresh()
    }

    private func refresh() {
        let engine = TrackingEngine.shared
        isOn = LocationSetting.isOn
        authorization = engine.authorizationStatus
        precise = engine.accuracyAuthorization == .fullAccuracy
        hasClasses = !engine.schedule.meetings.isEmpty
        rows = LocationTimeline.rows(for: LocationTimeline.sampleDay(engine.schedule, now: .now, calendar: .current))
    }
}

/// The day on the Location screen: "Off" stretches with dashed lines, and an apricot "Checking for
/// BIO 201" pill per class, from the moment location is read for it. Pure, so it can be tested.
enum LocationTimeline {
    /// What location does, in full. The minutes are the tracker's own.
    static var explanation: String {
        let before = Int(TrackingEngine.approachWindow / 60), after = Int(Attendance.graceAfter / 60)
        return """
        Tendance checks where you are from \(before) minutes before class until \(after) minutes after, and when you tap a button \
        that asks for it. The rest of the day, your iPhone only tells it when you reach or leave a place in your timetable.

        It keeps when it checked and when you were in class, not where you were. Friends see whether you went, never where.
        """
    }

    enum Row: Equatable, Identifiable {
        /// Not checking. `label` is the time it starts; the last row also says "Night".
        case off(label: String, isLast: Bool)
        case checking(label: String, className: String)

        var id: String {
            switch self {
            case .off(let label, let isLast): return "off-\(label)-\(isLast)"
            case .checking(let label, let name): return "on-\(label)-\(name)"
            }
        }
    }

    /// The classes location checks today, or on the next day it does (within a week): those with a place.
    /// Real classes first: test classes only when there are no real ones.
    static func sampleDay(_ schedule: Schedule, now: Date, calendar: Calendar) -> [ClassOccurrence] {
        let today = calendar.startOfDay(for: now)
        for offset in 0..<7 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { continue }
            let all = schedule.occurrences(on: day, calendar: calendar).filter(schedule.canTrack)
            let real = all.filter { !$0.meeting.isTest }
            if !real.isEmpty { return real }
            if !all.isEmpty { return all }
        }
        return []
    }

    static func rows(for occurrences: [ClassOccurrence],
                     time: (Date) -> String = { $0.formatted(date: .omitted, time: .shortened) }) -> [Row] {
        let sorted = occurrences.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
        guard let first = sorted.first else { return [] }
        var rows: [Row] = [.off(label: time(first.checkStart.addingTimeInterval(-3600)), isLast: false)]
        var checkedUntil = first.checkStart
        for occ in sorted {
            // No "Off" when the next class's check has begun by then.
            if occ.checkStart > checkedUntil { rows.append(.off(label: time(checkedUntil), isLast: false)) }
            rows.append(.checking(label: time(max(occ.checkStart, checkedUntil)), className: occ.meeting.className))
            checkedUntil = max(checkedUntil, occ.watchEnd)
        }
        rows.append(.off(label: time(checkedUntil), isLast: true))
        return rows
    }
}

private struct LocationTimelineView: View {
    var rows: [LocationTimeline.Row]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(rows) { row in
                switch row {
                case .off(let label, let isLast):
                    HStack(alignment: .top, spacing: 0) {
                        VStack(alignment: .leading, spacing: 0) {
                            timeLabel(label)
                            if isLast {
                                timeLabel("Night").padding(.top, 72)
                            }
                        }
                        .frame(width: 74, alignment: .leading)
                        Text("Off")
                            .font(.figtree(size: 16, relativeTo: .callout))
                            .foregroundStyle(Theme.inkMute)
                            .frame(maxWidth: .infinity, minHeight: isLast ? 120 : 60, alignment: .leading)
                            .padding(.leading, 16)
                            .overlay(alignment: .leading) {
                                VerticalLine()
                                    .stroke(Theme.line, style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
                                    .frame(width: 2)
                            }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Self.offDescription(label, isLast: isLast))
                case .checking(let label, let className):
                    HStack(alignment: .top, spacing: 0) {
                        timeLabel(label)
                            .frame(width: 74, alignment: .leading)
                            .padding(.top, 4)
                        Label("Checking for \(className)", systemImage: "eye")
                            .font(.figtree(size: 16, .bold, relativeTo: .callout))
                            .foregroundStyle(Theme.onAccent)
                            .padding(.horizontal, 16)
                            .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
                            .background(Theme.accent, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private static func offDescription(_ label: String, isLast: Bool) -> String {
        isLast ? "From \(label) through the night, not checking" : "From \(label), not checking"
    }

    private func timeLabel(_ text: String) -> some View {
        Text(text)
            .font(.figtree(size: 14, relativeTo: .footnote))
            .foregroundStyle(Theme.inkMute)
    }
}

private struct VerticalLine: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        return path
    }
}

/// The "on" state of the Location button: a calm pill (the design's cream on dark), so apricot
/// stays for "do this now".
private struct QuietPillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.figtree(size: 16, .bold, relativeTo: .body))
            .multilineTextAlignment(.center)
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 24)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(Theme.raised, in: Capsule())
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

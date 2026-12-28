import Foundation
import CoreLocation

/// Test build A/B (handoff 5.5): the first test place is also watched with `CLMonitor`
/// (iOS 17+), and its events go to the same log as the classic region events, so a week of
/// tests shows which API wakes the app more reliably.
///
/// Fully separate from `TrackingEngine`: it never changes a `VisitRecord`, and every failure is
/// caught and logged, so it cannot break classic tracking. Turn it off in the Debug screen.
@MainActor
final class CLMonitorAB {
    static let shared = CLMonitorAB()

    static let enabledKey = "debug.clmonitorAB.enabled"
    private static let monitorName = "ClassTrackerAB"
    private static let identifierPrefix = "ab:"

    private var monitor: CLMonitor?
    private var eventsTask: Task<Void, Never>?
    /// Taking back what was watched, by this launch or an earlier one. Two monitors with one name may not exist at a time.
    private var cleanup: Task<Void, Never>?

    /// Off until it's asked for: it watches a place all day and no class needs it.
    var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? false }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.enabledKey)
            if newValue { start() } else { stop() }
        }
    }

    /// Called on every launch (right after `TrackingEngine.bootstrap`) and when the toggle turns on.
    /// Only one `CLMonitor` with a given name may exist at a time, so the instance is kept for the
    /// app's lifetime and re-created only after `stop()`.
    func start() {
        guard isEnabled else {
            removeLeftovers()   // it used to be on by default, and iOS goes on watching until told otherwise
            return
        }
        // Location work only while Settings → Location is on.
        guard LocationSetting.isOn else {
            TrackingLog.write("clmonitor.skipped_location_off")
            return
        }
        let status = TrackingEngine.shared.authorizationStatus
        guard status == .authorizedAlways || status == .authorizedWhenInUse else {
            TrackingLog.write("clmonitor.skipped_not_authorized", ["auth": status.rawValue])
            return
        }
        guard eventsTask == nil else {
            sync()
            return
        }
        eventsTask = Task { @MainActor [weak self] in
            await self?.cleanup?.value
            guard !Task.isCancelled else { return }
            let m = await CLMonitor(Self.monitorName)
            guard let self, !Task.isCancelled else { return }
            self.monitor = m
            await self.applyCondition(to: m)
            TrackingLog.write("clmonitor.start")
            do {
                for try await event in await m.events {
                    TrackingLog.write("clmonitor.event", [
                        "state": Self.name(of: event.state),
                        "date": event.date.timeIntervalSince1970,
                    ])
                }
                TrackingLog.write("clmonitor.events_ended")
            } catch {
                TrackingLog.write("clmonitor.fail", ["err": "\(error)"])
            }
        }
    }

    /// Call after the schedule changes so the watched place follows the first test place.
    func sync() {
        guard isEnabled, let m = monitor else { return }
        Task { @MainActor in await self.applyCondition(to: m) }
    }

    /// Launch with the Location setting off: CLMonitor conditions persist across launches, so a
    /// condition added by an earlier build would keep waking the app. Open the monitor only to
    /// remove them (its events are never read), then let it go.
    func removeLeftovers() {
        guard monitor == nil, eventsTask == nil else { stop(); return }
        guard cleanup == nil else { return }   // once per launch
        let status = TrackingEngine.shared.authorizationStatus
        guard status == .authorizedAlways || status == .authorizedWhenInUse else { return }
        cleanup = Task { @MainActor in
            let m = await CLMonitor(Self.monitorName)
            let ids = await m.identifiers
            for id in ids { await m.remove(id) }
            if !ids.isEmpty { TrackingLog.write("clmonitor.leftovers_removed", ["count": ids.count]) }
        }
    }

    func stop() {
        eventsTask?.cancel()
        eventsTask = nil
        if let m = monitor {
            cleanup = Task {
                for id in await m.identifiers { await m.remove(id) }
            }
        }
        monitor = nil
        TrackingLog.write("clmonitor.stop")
    }

    /// The place of the first test meeting (falls back to the first building).
    private func testPlace() -> WatchedPlace? {
        let schedule = TrackingEngine.shared.schedule
        if let meeting = schedule.meetings.first(where: { $0.isTest }), let place = schedule.place(id: meeting.placeID) {
            return place
        }
        return schedule.places.first { $0.kind == .building }
    }

    private func applyCondition(to m: CLMonitor) async {
        let place = testPlace()
        let wanted = place.map { Self.identifierPrefix + $0.id }
        for id in await m.identifiers where id != wanted {
            await m.remove(id)
        }
        guard let place, let wanted else { return }
        let condition = CLMonitor.CircularGeographicCondition(center: place.center, radius: place.radius)
        await m.add(condition, identifier: wanted, assuming: .unsatisfied)
        TrackingLog.write("clmonitor.add")
    }

    private static func name(of state: CLMonitor.Event.State) -> String {
        switch state {
        case .unknown: return "unknown"
        case .satisfied: return "satisfied"
        case .unsatisfied: return "unsatisfied"
        case .unmonitored: return "unmonitored"
        @unknown default: return "other"
        }
    }
}

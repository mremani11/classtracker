import Foundation
import UserNotifications
import ClassDomain

/// Everything the phone says by itself (docs/PRODUCT.md, "Notifications"):
/// - **a class starts:** "BIO 201 is on". Tapping it opens the camera for that class;
/// - **"Were you there?"** after a class without a photo or a result, once per class. It opens the question;
/// - **the week's recap** on Monday morning, if there is one;
/// - **classes are back**, the evening before the first one after a break.
///
/// There is no server to send these, so they're handed to iOS ahead of time. When each comes and which of them
/// get one of the 64 places is `AlertPlan` (pure, tested). The plan is made again at every launch, every time the
/// app comes to the front, every timetable save and whenever my classes or my Crew change (`refresh`).
///
/// What can't be read is never taken for nothing: without a readable timetable, photo list or answers, the
/// alerts that depend on it stay as they are.
enum ClassReminders {
    static let identifierPrefix = "classstart:"
    static let questionPrefix = "question:"
    static let recapPrefix = "recap:"
    static let backPrefix = "backToClass:"
    /// Identifier prefixes of the reminders this replaced, cleared when rescheduling.
    static let legacyPrefixes = ["backup:"]
    /// `userInfo` keys: the occurrence id of a class that starts, or of the one that's asked about, and the recap.
    static let occurrenceKey = "classReminderOccurrenceID"
    static let questionKey = "questionOccurrenceID"
    static let recapKey = "recapReady"
    /// `userInfo` keys of the old backup reminder and photo nudge: a delivered one tapped after the
    /// update still opens the camera (and nothing else).
    static let legacyOccurrenceKeys = ["occurrenceID", "photoNudgeOccurrenceID"]
    /// How far ahead classes are looked up. The 60 places are usually full before that.
    static let daysAhead = 56

    static func identifier(for occurrenceID: String) -> String { identifierPrefix + occurrenceID }

    static func identifier(for alert: PlannedAlert) -> String {
        switch alert.kind {
        case .classStart: return identifierPrefix + alert.key
        case .question: return questionPrefix + alert.key
        case .recap: return recapPrefix + alert.key
        case .backToClass: return backPrefix + alert.key
        }
    }

    static func title(for occ: ClassOccurrence) -> String { "\(occ.meeting.className) is on" }
    static let body = "Take a photo so it counts"

    // MARK: The plan (pure)

    /// What the plan depends on besides the timetable.
    struct Facts {
        var photographed: Set<String> = []
        /// Answered with a note, or location gave a result.
        var settled: Set<String> = []
        /// I told my Crews they're cancelled.
        var cancelled: Set<String> = []
        /// Asked before: a class is asked about once.
        var asked: Set<String> = []
        /// When each class was added to the timetable: what was before that gets no result.
        var addedAt: [String: Date] = [:]
        var countsTests = false
        /// Weeks (their start) whose recap I'll be able to see and haven't seen.
        var recapWeeks: [Date] = []
        var breaks = ClassBreaks()
        /// False with fake data on: my own classes aren't on the screen then.
        var asks = true
        /// False: photos or answers can't be read, so what is planned stays.
        var canTellAnswers = true
    }

    struct Plan: Equatable {
        var alerts: [PlannedAlert] = []
        /// The classes and recaps an alert that's already on the Lock Screen may still be about.
        var openQuestions: Set<String> = []
        var openRecaps: Set<String> = []
        var classes: [String: ClassOccurrence] = [:]
        var keepsQuestions = false
    }

    static func plan(_ schedule: Schedule, facts: Facts, now: Date, calendar: Calendar) -> Plan {
        var plan = Plan(keepsQuestions: !facts.canTellAnswers)
        var all: [PlannedAlert] = []
        // From yesterday on: a class that ended late is asked about in the morning.
        let from = calendar.date(byAdding: .day, value: -1, to: now) ?? now
        for occ in schedule.occurrences(from: from, days: daysAhead + 1, calendar: calendar) {
            guard !facts.photographed.contains(occ.id), !facts.cancelled.contains(occ.id) else { continue }
            plan.classes[occ.id] = occ
            all.append(PlannedAlert(kind: .classStart, key: occ.id, fireAt: occ.start))
            guard facts.asks, facts.canTellAnswers, facts.countsTests || !occ.meeting.isTest, !facts.settled.contains(occ.id),
                  now < occ.end.addingTimeInterval(Attendance.unverifiedDeadline),
                  facts.addedAt[occ.meeting.id].map({ occ.start >= $0 }) ?? true else { continue }
            plan.openQuestions.insert(occ.id)
            if !facts.asked.contains(occ.id) {
                all.append(PlannedAlert(kind: .question, key: occ.id, fireAt: AlertPlan.questionTime(scheduledEnd: occ.end, calendar: calendar)))
            }
        }
        if facts.asks {
            for week in facts.recapWeeks {
                let key = dayKey(week, calendar: calendar)
                plan.openRecaps.insert(key)
                all.append(PlannedAlert(kind: .recap, key: key, fireAt: AlertPlan.recapTime(forWeekOf: week, calendar: calendar)))
            }
        }
        var returns: [String: PlannedAlert] = [:]
        for one in facts.breaks.list where schedule.notOn?.entries.contains(where: { $0.breakID == one.id }) == true {
            // Noon, so that a day more is always the next day.
            guard let last = one.last.date(in: calendar)?.addingTimeInterval(12 * 3600), let next = calendar.date(byAdding: .day, value: 1, to: last),
                  let first = schedule.occurrences(from: next, days: daysAhead, calendar: calendar)
                      .first(where: { !$0.meeting.isTest && !facts.cancelled.contains($0.id) }),
                  let time = AlertPlan.backTime(firstClass: first.start, calendar: calendar) else { continue }
            plan.classes[first.id] = first
            // Two breaks in a row have one first day back.
            returns[first.id] = PlannedAlert(kind: .backToClass, key: first.id, fireAt: time)
        }
        all += returns.values
        plan.alerts = AlertPlan.choose(all, now: now, limit: AlertPlan.limit - (plan.keepsQuestions ? AlertPlan.questionLimit : 0))
        return plan
    }

    private static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let day = CalendarDay(date, calendar: calendar)
        return "\(day.year)-\(day.month)-\(day.day)"
    }

    // MARK: What is said

    static func request(for alert: PlannedAlert, about occ: ClassOccurrence?, calendar: Calendar = .current) -> UNNotificationRequest? {
        let content = UNMutableNotificationContent()
        content.sound = .default
        switch alert.kind {
        case .classStart:
            guard let occ else { return nil }
            content.title = title(for: occ)
            content.body = body
            content.userInfo = [occurrenceKey: occ.id]
            // Breaks through Focus if the Time Sensitive entitlement is present; otherwise iOS treats
            // it as a normal notification.
            content.interruptionLevel = .timeSensitive
        case .question:
            guard let occ else { return nil }
            content.title = "Were you in \(occ.meeting.className)?"
            content.body = "There’s no photo from it. If you went, it can still count."
            content.userInfo = [questionKey: occ.id]
        case .recap:
            content.title = "Your recap is ready"
            content.body = "See how last week went in your Crew."
            content.userInfo = [recapKey: true]
        case .backToClass:
            guard let occ else { return nil }
            content.title = "Classes are back tomorrow"
            content.body = "\(occ.meeting.className) is first, at \(occ.start.formatted(date: .omitted, time: .shortened))."
        }
        // By the clock, so 9:00 stays 9:00 in another time zone.
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: alert.fireAt)
        return UNNotificationRequest(identifier: identifier(for: alert), content: content,
                                     trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false))
    }

    /// The occurrence a tapped reminder is for (also the old backup reminder and photo nudge).
    static func occurrenceID(from userInfo: [AnyHashable: Any]) -> String? {
        for key in [occurrenceKey] + legacyOccurrenceKeys {
            if let id = userInfo[key] as? String { return id }
        }
        return nil
    }

    /// No actions any more: this also clears the old "I'm here" category.
    static func registerCategories() {
        UNUserNotificationCenter.current().setNotificationCategories([])
    }

    // MARK: Handing it to iOS

    @MainActor private static var latest: Plan?
    /// One change at a time: each looks at what is pending, and would miss what another is about to add.
    @MainActor private static var work: Task<Void, Never>?

    /// Plans everything again from what is saved. Nothing happens while the timetable can't be read: it would look
    /// empty and every alert would go.
    @MainActor
    static func reschedule(now: Date = .now) {
        guard !TrackingEngine.shared.isSavedDataUnread, !TrackingEngine.shared.isScheduleUnreadable else {
            TrackingLog.write("class_reminders.timetable_unread")
            return
        }
        reschedule(schedule: TrackingEngine.shared.schedule, now: now)
    }

    /// Only when something changed: called at every new state of my classes and my Crew.
    @MainActor
    static func refresh(now: Date = .now) {
        guard !TrackingEngine.shared.isSavedDataUnread, !TrackingEngine.shared.isScheduleUnreadable else { return }
        let schedule = TrackingEngine.shared.schedule
        let next = plan(schedule, facts: facts(now: now), now: now, calendar: .current)
        guard next != latest else { return }
        reschedule(schedule: schedule, now: now)
    }

    /// Replaces every pending alert with the plan for this timetable.
    @MainActor
    static func reschedule(schedule: Schedule, now: Date = .now) {
        let calendar = Calendar.current
        let next = plan(schedule, facts: facts(now: now), now: now, calendar: calendar)
        latest = next
        if !next.keepsQuestions { remember(next.alerts.filter { $0.kind == .question }, now: now) }
        let requests = next.alerts.compactMap { request(for: $0, about: next.classes[$0.key], calendar: calendar) }
        let prefixes = [identifierPrefix, recapPrefix, backPrefix] + (next.keepsQuestions ? [] : [questionPrefix]) + legacyPrefixes
        enqueue { center in
            let pending = await center.pendingNotificationRequests().map(\.identifier)
            center.removePendingNotificationRequests(withIdentifiers: pending.filter { id in prefixes.contains { id.hasPrefix($0) } })
            for request in requests { try? await center.add(request) }
            // Answered, too late to answer, or watched: gone from the Lock Screen too.
            let delivered = await center.deliveredNotifications().map(\.request.identifier)
            center.removeDeliveredNotifications(withIdentifiers: delivered.filter { id in
                if id.hasPrefix(questionPrefix) { return !next.keepsQuestions && !next.openQuestions.contains(String(id.dropFirst(questionPrefix.count))) }
                if id.hasPrefix(recapPrefix) { return !next.openRecaps.contains(String(id.dropFirst(recapPrefix.count))) }
                return false
            })
        }
        TrackingLog.write("class_reminders", ["scheduled": requests.count])
    }

    @MainActor
    private static func enqueue(_ change: @escaping @MainActor (UNUserNotificationCenter) async -> Void) {
        let before = work
        work = Task { @MainActor in
            await before?.value
            await change(.current())
        }
    }

    /// A photo was taken for this class, or it's off: nothing more about it.
    @MainActor
    static func clear(occurrenceID: String) {
        let ids = [identifierPrefix + occurrenceID, questionPrefix + occurrenceID]
        func remove(_ center: UNUserNotificationCenter) {
            center.removePendingNotificationRequests(withIdentifiers: ids)
            center.removeDeliveredNotifications(withIdentifiers: ids)
        }
        remove(.current())
        enqueue { remove($0) }   // a plan from before may be on its way
    }

    /// Immediate alert (location health problems, signing expiry, swipe-away warning).
    static func postNow(title: String, body: String, id: String = UUID().uuidString) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    // MARK: What the plan knows

    static let askedKey = "reminders.asked.v1"
    static let crewKey = "reminders.crew.v1"

    /// The last thing known about the Crew on screen: the plan is also made before it has loaded.
    struct CrewFacts: Codable, Equatable {
        var crewID: String
        var cancelled: Set<String> = []
        var recapWeeks: [Date] = []
    }

    @MainActor
    static func facts(now: Date) -> Facts {
        let defaults = AppGroup.defaults
        var facts = Facts()
        facts.photographed = PhotoStore.shared.savedOccurrenceIDs
        facts.canTellAnswers = PhotoStore.shared.canReadList
            && !SavedJSON.isUnreadable([String: SessionResolution].self, key: ResolutionStore.savedKey, in: defaults)
            && !SavedJSON.isUnreadable([String: VisitRecord].self, key: VisitStore.visitsKey, in: defaults)
        facts.settled = settled(records: VisitStore.all(), resolutions: ResolutionStore.shared.all())
        // Those whose time has come were shown, whatever the clock or the time zone says later.
        facts.asked = Set(asked().filter { $0.value <= now.timeIntervalSince1970 }.keys)
        facts.addedAt = ResultBackfill.addedAt()
        facts.countsTests = DataFlags.countTestClasses
        facts.breaks = BreakStore.read() ?? ClassBreaks()   // only says when classes are back
        facts.asks = !DataFlags.useFakeData
        if facts.asks, let crew = SavedJSON.read(CrewFacts.self, key: crewKey, from: defaults) {
            facts.cancelled = crew.cancelled
            facts.recapWeeks = crew.recapWeeks
        }
        return facts
    }

    /// Classes that need no answer any more.
    static func settled(records: [String: VisitRecord], resolutions: [String: SessionResolution]) -> Set<String> {
        let byLocation = records.values.filter { $0.status != .watching && $0.status != .unverified }.map(\.occurrenceID)
        let answered = resolutions.filter { r in
            r.value.photoID != nil || !(r.value.note ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }.map(\.key)
        return Set(byLocation).union(answered)
    }

    /// When each class was, or will be, asked about.
    private static func asked() -> [String: Double] {
        AppGroup.defaults.dictionary(forKey: askedKey) as? [String: Double] ?? [:]
    }

    private static func remember(_ questions: [PlannedAlert], now: Date) {
        AppGroup.defaults.set(askedAfter(asked(), planning: questions, now: now), forKey: askedKey)
    }

    /// The ones that came stay for a week (nobody can answer that long); the ones to come are replaced (pure).
    static func askedAfter(_ asked: [String: Double], planning questions: [PlannedAlert], now: Date) -> [String: Double] {
        let time = now.timeIntervalSince1970
        let shown = asked.filter { $0.value <= time && $0.value > time - 7 * 86_400 }
        return shown.merging(questions.map { ($0.key, $0.fireAt.timeIntervalSince1970) }) { shown, _ in shown }
    }

    /// Remembers what the Crew on screen says about my classes and its recaps, once it has loaded.
    @MainActor
    static func noteCrew(now: Date = .now) {
        let social = SocialModel.shared, defaults = AppGroup.defaults
        guard !DataFlags.useFakeData else { return }
        guard let crewID = social.selectedCrewID else {
            defaults.removeObject(forKey: crewKey)
            return
        }
        var known = SavedJSON.read(CrewFacts.self, key: crewKey, from: defaults) ?? CrewFacts(crewID: crewID)
        let before = known
        if known.crewID != crewID { known = CrewFacts(crewID: crewID) }
        if let snapshot = social.snapshot, social.inGroup, snapshot.group.id == crewID, snapshot.loaded == .all {
            known.cancelled = CrewScreens.myCancelledClasses
            let week = Scoring.weekInterval(containing: now, calendar: social.calendar)
            known.recapWeeks = [Recaps.lastFinishedWeek(before: now, calendar: social.calendar).start, week.start].filter {
                social.recap(.week, containing: $0, at: now)?.hasActivity == true
            }
        }
        known.recapWeeks.removeAll { RecapCenter.shared.hasWatched($0, crewID: crewID) }
        if known != before || defaults.data(forKey: crewKey) == nil, let data = try? JSONEncoder().encode(known) { defaults.set(data, forKey: crewKey) }
    }
}

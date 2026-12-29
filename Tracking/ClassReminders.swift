import Foundation
import UserNotifications
import ClassDomain
import ClassSync

/// Everything the phone says by itself (docs/PRODUCT.md, "Notifications"):
/// - **a class starts:** "BIO 201 is on". Tapping it opens the camera for that class;
/// - **"Were you there?"** after a class without a photo or a result, once per class, for the last classes of the
///   day, and not again and again to somebody who doesn't answer. It opens the question;
/// - **the week's recap** on Monday morning, if there is one;
/// - **classes are back**, the evening before the first one after a break.
///
/// Except for the first, none of them comes while a class of mine is on, or at night.
///
/// There is no server to send these, so they're handed to iOS ahead of time. When each comes and which of them
/// get one of the 64 places is `AlertPlan` (pure, tested). The plan is made again at every launch, every time the
/// app comes to the front, every timetable save and whenever my classes or my Crew change (`refresh`).
///
/// What can't be read is never taken for nothing: without a readable timetable, photo list, answers, breaks or
/// Crew facts, the alerts that depend on it stay as they are (`Plan.keeps`).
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

    static func identifier(for alert: PlannedAlert) -> String { prefix(for: alert.kind) + alert.key }

    static func prefix(for kind: PlannedAlert.Kind) -> String {
        switch kind {
        case .classStart: return identifierPrefix
        case .question: return questionPrefix
        case .recap: return recapPrefix
        case .backToClass: return backPrefix
        }
    }

    static func title(for occ: ClassOccurrence) -> String { "\(occ.meeting.className) is on" }
    static let body = "Take a photo so it counts"

    // MARK: The plan (pure)

    /// What the plan depends on besides the timetable.
    struct Facts {
        var photographed: Set<String> = []
        /// Answered with a note or "I missed it", or location gave a result.
        var settled: Set<String> = []
        /// I told my Crews they're cancelled.
        var cancelled: Set<String> = []
        /// Asked before: a class is asked about once.
        var asked: Set<String> = []
        /// When those questions came, and when the app was last opened.
        var askedAt: [Date] = []
        var opened: Date?
        /// Results from before then can't be read (`LostResults`): nothing is asked about those classes.
        var lostUntil: Date?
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
        /// The same for breaks (when classes are back), and for what the Crew says (its recaps, cancelled classes).
        var canTellBreaks = true
        var canTellCrew = true
    }

    struct Plan: Equatable {
        var alerts: [PlannedAlert] = []
        /// The classes and recaps an alert that's already on the Lock Screen may still be about.
        var openQuestions: Set<String> = []
        var openRecaps: Set<String> = []
        var classes: [String: ClassOccurrence] = [:]
        /// What it depends on can't be read: the pending ones stay, and so do those on the Lock Screen.
        var keeps: Set<PlannedAlert.Kind> = []
    }

    static func plan(_ schedule: Schedule, facts: Facts, now: Date, calendar: Calendar) -> Plan {
        var plan = Plan()
        if !facts.canTellAnswers || !facts.canTellCrew { plan.keeps.insert(.question) }
        if !facts.canTellCrew { plan.keeps.insert(.recap) }
        if !facts.canTellBreaks { plan.keeps.insert(.backToClass) }
        var all: [PlannedAlert] = [], questions: [PlannedAlert] = []
        // From yesterday on: a class that ended late is asked about in the morning.
        let from = calendar.date(byAdding: .day, value: -1, to: now) ?? now
        let occurrences = schedule.occurrences(from: from, days: daysAhead + 1, calendar: calendar)
        /// When I'm in class, also one that has its photo.
        func inClass(_ occurrences: [ClassOccurrence]) -> [DateInterval] {
            occurrences.filter { !facts.cancelled.contains($0.id) }.map { DateInterval(start: $0.start, end: max($0.start, $0.end)) }
        }
        let classes = inClass(occurrences)
        for occ in occurrences {
            guard !facts.photographed.contains(occ.id), !facts.cancelled.contains(occ.id) else { continue }
            plan.classes[occ.id] = occ
            all.append(PlannedAlert(kind: .classStart, key: occ.id, fireAt: occ.start))
            guard facts.asks, !plan.keeps.contains(.question), facts.countsTests || !occ.meeting.isTest, !facts.settled.contains(occ.id),
                  Attendance.canAnswer(scheduledEnd: occ.end, at: now),
                  !LostResults.isUnknown(scheduledEnd: occ.end, lostUntil: facts.lostUntil),
                  facts.addedAt[occ.meeting.id].map({ occ.start >= $0 }) ?? true else { continue }
            plan.openQuestions.insert(occ.id)
            if !facts.asked.contains(occ.id),
               let time = AlertPlan.questionTime(scheduledEnd: occ.end, classes: classes, calendar: calendar) {
                questions.append(PlannedAlert(kind: .question, key: occ.id, fireAt: time))
            }
        }
        all += AlertPlan.questions(questions, asked: facts.askedAt, opened: facts.opened, now: now, calendar: calendar)
        if facts.asks, !plan.keeps.contains(.recap) {
            for week in facts.recapWeeks {
                let key = dayKey(week, calendar: calendar)
                plan.openRecaps.insert(key)
                if let time = AlertPlan.recapTime(forWeekOf: week, classes: classes, calendar: calendar) {
                    all.append(PlannedAlert(kind: .recap, key: key, fireAt: time))
                }
            }
        }
        var returns: [String: PlannedAlert] = [:]
        for one in facts.breaks.list where schedule.notOn?.entries.contains(where: { $0.breakID == one.id }) == true {
            // Noon, so that a day more is always the next day.
            guard let last = one.last.date(in: calendar)?.addingTimeInterval(12 * 3600), let next = calendar.date(byAdding: .day, value: 1, to: last),
                  let first = schedule.occurrences(from: next, days: daysAhead, calendar: calendar)
                      .first(where: { !$0.meeting.isTest && !facts.cancelled.contains($0.id) }),
                  let before = calendar.date(byAdding: .day, value: -2, to: first.start),
                  let time = AlertPlan.backTime(firstClass: first.start, classes: inClass(schedule.occurrences(from: before, days: 2, calendar: calendar)),
                                                calendar: calendar) else { continue }
            plan.classes[first.id] = first
            // Two breaks in a row have one first day back.
            returns[first.id] = PlannedAlert(kind: .backToClass, key: first.id, fireAt: time)
        }
        all += returns.values
        // Room for the ones that stay.
        let kept = (plan.keeps.contains(.question) ? AlertPlan.questionLimit : 0)
            + (plan.keeps.contains(.recap) || plan.keeps.contains(.backToClass) ? AlertPlan.rareLimit : 0)
        plan.alerts = AlertPlan.choose(all, now: now, limit: AlertPlan.limit - kept)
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
        if !next.keeps.contains(.question) { remember(next.alerts.filter { $0.kind == .question }, now: now) }
        let requests = next.alerts.compactMap { request(for: $0, about: next.classes[$0.key], calendar: calendar) }
        let prefixes = PlannedAlert.Kind.allCases.filter { !next.keeps.contains($0) }.map(prefix(for:)) + legacyPrefixes
        enqueue { center in
            let pending = await center.pendingNotificationRequests().map(\.identifier)
            center.removePendingNotificationRequests(withIdentifiers: pending.filter { id in prefixes.contains { id.hasPrefix($0) } })
            for request in requests { try? await center.add(request) }
            // Answered, too late to answer, or watched: gone from the Lock Screen too.
            let delivered = await center.deliveredNotifications().map(\.request.identifier)
            center.removeDeliveredNotifications(withIdentifiers: delivered.filter { id in
                if id.hasPrefix(questionPrefix) { return !next.keeps.contains(.question) && !next.openQuestions.contains(String(id.dropFirst(questionPrefix.count))) }
                if id.hasPrefix(recapPrefix) { return !next.keeps.contains(.recap) && !next.openRecaps.contains(String(id.dropFirst(recapPrefix.count))) }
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
    static let openedKey = "reminders.opened.v1"

    /// The app came to the front: from here on questions count as unanswered again.
    static func noteOpened(now: Date = .now) {
        AppGroup.defaults.set(now.timeIntervalSince1970, forKey: openedKey)
    }

    private static var opened: Date? {
        (AppGroup.defaults.object(forKey: openedKey) as? Double).map(Date.init(timeIntervalSince1970:))
    }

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
        let came = asked().filter { $0.value <= now.timeIntervalSince1970 }
        facts.asked = Set(came.keys)
        facts.askedAt = came.values.map(Date.init(timeIntervalSince1970:))
        facts.opened = opened
        facts.lostUntil = LostData.until(now: now)
        facts.addedAt = ResultBackfill.addedAt()
        facts.countsTests = DataFlags.countTestClasses
        let breaks = BreakStore.read()   // only says when classes are back
        facts.breaks = breaks ?? ClassBreaks()
        facts.canTellBreaks = breaks != nil
        facts.asks = !DataFlags.useFakeData
        if facts.asks {
            facts.canTellCrew = !SavedJSON.isUnreadable(CrewFacts.self, key: crewKey, in: defaults)
            if let crew = SavedJSON.read(CrewFacts.self, key: crewKey, from: defaults) {
                facts.cancelled = crew.cancelled
                facts.recapWeeks = crew.recapWeeks
            }
        }
        return facts
    }

    /// Classes that I or my Crew said something about: an answer, a photo, a cancellation, off or in a break. Location
    /// leaves those alone afterwards. Nil: part of it can't be read.
    @MainActor
    static func settledByWord(_ schedule: Schedule) -> Set<String>? {
        let defaults = AppGroup.defaults
        guard PhotoStore.shared.canReadList, !SavedJSON.isUnreadable(CrewFacts.self, key: crewKey, in: defaults),
              !SavedJSON.isUnreadable([String: SessionResolution].self, key: ResolutionStore.savedKey, in: defaults) else { return nil }
        return settled(records: [:], resolutions: ResolutionStore.shared.all())
            .union(PhotoStore.shared.savedOccurrenceIDs)
            .union(SavedJSON.read(CrewFacts.self, key: crewKey, from: defaults)?.cancelled ?? [])
            .union(schedule.notOnIDs)
    }

    /// Classes that need no answer any more.
    static func settled(records: [String: VisitRecord], resolutions: [String: SessionResolution]) -> Set<String> {
        let byLocation = records.values.filter { $0.status != .watching && $0.status != .unverified }.map(\.occurrenceID)
        let answered = resolutions.filter { r in
            r.value.photoID != nil || r.value.missed == true || !(r.value.note ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }.map(\.key)
        return Set(byLocation).union(answered)
    }

    /// When each class was, or will be, asked about.
    private static func asked() -> [String: Double] {
        AppGroup.defaults.dictionary(forKey: askedKey) as? [String: Double] ?? [:]
    }

    private static func remember(_ questions: [PlannedAlert], now: Date) {
        AppGroup.defaults.set(askedAfter(asked(), planning: questions, opened: opened, now: now), forKey: askedKey)
    }

    /// The ones that came stay for a week (nobody can answer that long), and until the app is opened: they're
    /// counted. The ones to come are replaced (pure).
    static func askedAfter(_ asked: [String: Double], planning questions: [PlannedAlert], opened: Date?, now: Date) -> [String: Double] {
        let time = now.timeIntervalSince1970
        let since = min(time - 7 * 86_400, opened?.timeIntervalSince1970 ?? 0)
        let shown = asked.filter { $0.value <= time && $0.value > since }
        return shown.merging(questions.map { ($0.key, $0.fireAt.timeIntervalSince1970) }) { shown, _ in shown }
    }

    /// Remembers what the Crew on screen says about my classes and its recaps, once it has loaded.
    @MainActor
    static func noteCrew(now: Date = .now) {
        let social = SocialModel.shared, defaults = AppGroup.defaults
        guard !DataFlags.useFakeData, !TrackingEngine.shared.isSavedDataUnread else { return }
        guard let crewID = social.selectedCrewID else {
            // Crews that can't be read are not no Crew.
            if !SavedJSON.isUnreadable(CrewList.self, key: CircleStore.crewsKey, in: .standard) { defaults.removeObject(forKey: crewKey) }
            return
        }
        let isUnreadable = SavedJSON.isUnreadable(CrewFacts.self, key: crewKey, in: defaults)
        var hasLoaded = false
        var known = SavedJSON.read(CrewFacts.self, key: crewKey, from: defaults) ?? CrewFacts(crewID: crewID)
        let before = known
        if known.crewID != crewID { known = CrewFacts(crewID: crewID) }
        if let snapshot = social.snapshot, social.inGroup, snapshot.group.id == crewID, snapshot.loaded == .all {
            hasLoaded = true
            known.cancelled = CrewScreens.myCancelledClasses
            let week = Scoring.weekInterval(containing: now, calendar: social.calendar)
            known.recapWeeks = [Recaps.lastFinishedWeek(before: now, calendar: social.calendar).start, week.start].filter {
                social.recap(.week, containing: $0, at: now)?.hasActivity == true
            }
        }
        // Until the Crew says how it is, what can't be read isn't replaced by nothing.
        if isUnreadable, !hasLoaded { return }
        known.recapWeeks.removeAll { RecapCenter.shared.hasWatched($0, crewID: crewID) }
        if known != before || isUnreadable || defaults.data(forKey: crewKey) == nil, let data = try? JSONEncoder().encode(known) { defaults.set(data, forKey: crewKey) }
    }
}

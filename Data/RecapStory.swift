import Foundation
import ClassDomain
import ClassSync

/// Everything the weekly recap shows, taken from the Crew's snapshot in one go, so its parts agree: the
/// reel's photos, the winner and the page.
struct RecapStory: Equatable {
    var recap: Recap
    var crewID: String?
    var crewName: String
    var names: [String: String]
    /// My member id.
    var me: String?
    /// Monday to Friday, only days with a photo. Empty for a month or a season.
    var clips: [WeekReel.Clip] = []
    /// The class each clip's photo was taken in, by item id.
    var classLabels: [String: String] = [:]
    /// Item ids of clips that made everyone laugh.
    var laughedAt: Set<String> = []
    var page: WeekPage?

    init(recap: Recap, snapshot: GroupSnapshot?, me: String?, now: Date = .now, calendar: Calendar = .current) {
        self.recap = recap
        self.me = me
        crewID = snapshot?.group.id
        crewName = snapshot?.group.name ?? "Your Crew"
        names = Dictionary((snapshot?.members ?? []).map { ($0.id, $0.displayName) }, uniquingKeysWith: { a, _ in a })
        guard let snapshot, recap.period == .week else { return }
        clips = WeekReel.clips(week: recap.interval, posts: snapshot.posts, reactions: snapshot.reactions,
                               comments: snapshot.comments, sessions: snapshot.summaries, calendar: calendar, at: now)
        for clip in clips {
            classLabels[clip.id] = snapshot.session(for: clip.item)?.classLabel
            if WeekReel.madeEveryoneLaugh(clip.item, reactions: snapshot.reactions) { laughedAt.insert(clip.id) }
        }
        let lastMoment = min(now, recap.interval.end.addingTimeInterval(-1))
        page = WeekPages.page(from: recap, crewID: snapshot.group.id, crewName: snapshot.group.name, names: names,
                              sessions: snapshot.summaries, posts: snapshot.posts, reactions: snapshot.reactions,
                              comments: snapshot.comments, season: snapshot.settings(at: lastMoment).season, calendar: calendar)
    }

    /// This story brought up to date with a newer one while photo number `step` is on screen: that photo
    /// stays under your thumb, the rest follows, the winner and who pays above all. Returns the new story
    /// and where in it that photo is.
    func following(_ new: RecapStory, step: Int) -> (story: RecapStory, step: Int) {
        var next = new
        next.names.merge(names) { newName, _ in newName }
        next.classLabels.merge(classLabels) { newLabel, _ in newLabel }
        if new.clips.isEmpty {
            // Photos don't go away: the feed didn't load this time.
            next.clips = clips
            next.laughedAt = laughedAt
            if next.page?.photo == nil { next.page?.photo = page?.photo }
        }
        guard clips.indices.contains(step) else { return (next, next.clips.count) }
        let current = clips[step]
        if let same = next.clips.firstIndex(where: { $0.id == current.id }) { return (next, same) }
        if laughedAt.contains(current.id) { next.laughedAt.insert(current.id) }
        if let sameDay = next.clips.firstIndex(where: { $0.day == current.day }) {
            next.clips[sameDay] = current
            return (next, sameDay)
        }
        let place = next.clips.firstIndex { $0.day > current.day } ?? next.clips.count
        next.clips.insert(current, at: place)
        return (next, place)
    }
}

/// What the recap says. Pure, tested. Nothing here says a photo was picked for its reactions.
enum ReelCopy {
    // MARK: The reel

    static func title(_ clip: WeekReel.Clip, in story: RecapStory, calendar: Calendar = .current) -> String {
        switch clip.fact {
        case .caption(let text): return "“\(text)”"
        case .comeback(let missed):
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: missed), to: clip.day).day ?? 0
            guard (0..<7).contains(days) else { return "Back after missing one" }
            return "Back after missing \(missed.formatted(.dateTime.weekday(.wide)))"
        case .streak(let n): return "\(word(n).capitalizedFirst) classes in a row"
        case .plain: return story.classLabels[clip.id].map { "Made it to \($0)" } ?? "Made it to class"
        }
    }

    static func subtitle(_ clip: WeekReel.Clip, in story: RecapStory) -> String {
        let id = clip.item.memberID
        let who = name(id, in: story)
        if case .comeback = clip.fact,
           story.recap.newBadges.contains(where: { $0.memberID == id && $0.badge.kind == .comeback }) {
            return "\(who) earned the Comeback badge"
        }
        var line = who
        // A plain title already names the class.
        if clip.fact != .plain, let label = story.classLabels[clip.id] { line += " in \(label)" }
        if story.laughedAt.contains(clip.id) { line += ", made everyone laugh" }
        return line
    }

    // MARK: The winner

    /// "Jo wins the week", "You and Jo win the week".
    static func winner(_ story: RecapStory) -> String {
        let recap = story.recap
        let what: String
        switch recap.period {
        case .week: what = "the week"
        case .month: what = "the month"
        case .season: what = recap.isFinal ? "the season" : "the season so far"
        }
        guard someoneShowedUp(recap) else { return recap.notAllIn.isEmpty ? "Nobody wins \(what)" : "No winner yet" }
        let ids = meFirst(recap.crowned, story)
        let one = ids.count == 1 && ids[0] != story.me
        return "\(people(ids, in: story)) \(one ? "wins" : "win") \(what)"
    }

    /// "Never missed a class. You were one behind."
    static func winnerLine(_ story: RecapStory) -> String {
        guard someoneShowedUp(story.recap), let top = story.recap.leaderboard.first?.score else {
            return story.recap.notAllIn.isEmpty ? "A fresh week starts now." : "A few results still have to come in."
        }
        let perfect = top.attendedCount == top.countedCount
        // My own aren't all in: where I came would be a guess.
        let mineAreIn = !story.recap.notAllIn.contains(story.me ?? "")
        let first = perfect ? "Never missed a class." : "Made it to \(top.attendedCount) of \(top.countedCount) classes."
        switch mineAreIn ? WeekReel.standing(of: story.me, in: story.recap.leaderboard) : .noClasses {
        case .won, .noClasses: return first
        case .behind(let n): return "\(first) You were \(word(n)) behind."
        case .place(let n): return "\(first) You came \(place(n))."
        }
    }

    /// Under the winner while somebody's results aren't all in: the week can still turn out differently.
    static func notAllIn(_ story: RecapStory) -> String? {
        let ids = meFirst(story.recap.notAllIn, story)
        guard let first = ids.first else { return nil }
        let missing = ids.count > 1 ? "Not all results are in yet: \(people(ids, in: story))."
            : (first == story.me ? "Not all of your results are in yet." : "Not all of \(name(first, in: story))’s results are in yet.")
        return "\(missing) This can still change."
    }

    /// Who the bet is on. `detail` is the bet's own words when they don't fit in the line. Never an icon,
    /// and never "pays": the bet can be anything. When everybody in the bet did equally well, all of them are
    /// lowest, the winners too: it's on everyone then, unless it was a perfect week. Nobody is named while the
    /// bet waits for results. Nil: no bet, or nobody to compare with.
    static func onTheHook(_ story: RecapStory) -> (headline: String, detail: String?)? {
        guard let stake = story.recap.stake else { return nil }
        if stake.isPerfect {
            return (stake.sittingOut.isEmpty ? "A perfect week for everyone in the bet"
                : "A perfect week for everyone in the bet who had classes", "Nobody’s on the hook")
        }
        if !stake.waitingFor.isEmpty {
            return ("The bet is waiting for results", "Nobody’s on the hook until they’re in")
        }
        guard !stake.onTheHook.isEmpty else { return nil }
        if !everyoneTied(stake), everyoneWithClassesTied(stake) {
            return ("Everyone in the bet who had classes tied, so it’s on all of them", stake.text)
        }
        if everyoneTied(stake) {
            let wholeCrew = story.recap.leaderboard.allSatisfy { stake.inTheBet.contains($0.memberID) }
            return (wholeCrew ? "Everyone tied, so you’re all on the hook"
                : "Everyone in the bet tied, so it’s on all of them", stake.text)
        }
        let ids = meFirst(stake.onTheHook, story)
        if ids.count == 1, ids[0] != story.me, let ending = BetWording.ending(stake.text) {
            return ("\(name(ids[0], in: story)) \(ending)", nil)
        }
        if ids == [story.me] { return ("You’re on the hook", stake.text) }
        return ("\(people(ids, in: story)) \(ids.count == 1 ? "is" : "are") on the hook", stake.text)
    }

    static func everyoneTied(_ stake: Recap.Stake) -> Bool {
        stake.sittingOut.isEmpty && everyoneWithClassesTied(stake)
    }

    /// The same, leaving out who sat out.
    static func everyoneWithClassesTied(_ stake: Recap.Stake) -> Bool {
        stake.onTheHook.count > 1 && Set(stake.onTheHook) == Set(stake.inTheBet).subtracting(stake.sittingOut)
    }

    static func someoneShowedUp(_ recap: Recap) -> Bool { !recap.crowned.isEmpty }

    // MARK: The page

    /// "Jo won, 9 of 9", "Jo, Sam and 2 more won, 9 of 9".
    static func ribbon(_ page: WeekPage) -> String {
        guard let first = page.winners.first, first.attended > 0 else { return "Nobody won" }
        let who = list(page.winners.map(\.name))
        let same = page.winners.allSatisfy { $0.attended == first.attended && $0.counted == first.counted }
        return same ? "\(who) won, \(first.attended) of \(first.counted)" : "\(who) won"
    }

    /// Small, at the bottom of a page made before everyone's results were in: "Made without all the results of Sam".
    static func pageNote(_ page: WeekPage) -> String? {
        guard let people = page.notAllIn, !people.isEmpty else { return nil }
        return "Made without all the results of \(list(people.map(\.name)))"
    }

    static func award(_ award: WeekAward) -> String {
        switch award.kind {
        case .bestComeback: return "Best comeback"
        case .longestStreak: return "Longest streak, \(award.count) classes"
        case .gettingBetter: return "Getting better, up \(award.count) points"
        case .mostPhotos: return "Most photos, \(award.count)"
        case .mysteriousAbsence: return "Mysterious absence"
        }
    }

    /// The handwriting under the photo of the week.
    static func photoCaption(_ photo: WeekPage.Photo) -> String {
        if let caption = photo.caption { return "“\(caption)”" }
        return photo.classLabel.map { "\(photo.name) in \($0)" } ?? photo.name
    }

    // MARK: Words

    static func name(_ id: String, in story: RecapStory) -> String {
        id == story.me ? "You" : (story.names[id] ?? "Someone")
    }

    /// "Jo", "You and Jo", "Jo, Sam and Ria", "Jo, Sam and 2 more".
    static func people(_ ids: [String], in story: RecapStory) -> String {
        list(ids.map { name($0, in: story) })
    }

    static func list(_ names: [String]) -> String {
        switch names.count {
        case 0: return "Nobody"
        case 1: return names[0]
        case 2, 3: return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
        default: return "\(names[0]), \(names[1]) and \(names.count - 2) more"
        }
    }

    private static func meFirst(_ ids: [String], _ story: RecapStory) -> [String] {
        ids.filter { $0 == story.me } + ids.filter { $0 != story.me }
    }

    /// "one" to "ten", then digits.
    static func word(_ n: Int) -> String {
        let words = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"]
        return words.indices.contains(n) ? words[n] : "\(n)"
    }

    static func place(_ n: Int) -> String {
        let words = ["", "first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth"]
        return n > 0 && words.indices.contains(n) ? words[n] : "number \(n)"
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

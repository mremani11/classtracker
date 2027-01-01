import Foundation
import ClassDomain
import ClassSync

/// Fake data: what happens in real Crews and never in tidy made-up ones, to look at it on demand
/// (Me → Settings → More → Debug settings) and in the tests.
@MainActor
enum FakeMoments {
    private nonisolated static let first = "circle-1", second = "circle-2"

    /// Jo is in both Crews and posts to both right now. Nobody knows the class yet (Jo's phone sends it when
    /// it's over), and each Crew has its own talk about the photo.
    static func photoInBothCrews(caption: String? = "one minute to spare", now: Date = .now) async {
        let taken = now.addingTimeInterval(-60), calendar = Calendar.current
        for crewID in [first, second] {
            await SocialModel.shared.changeFakeCrew(crewID) { crew in
                if !crew.group.memberIDs.contains("jo") {
                    crew.members.append(Member(id: "jo", displayName: "Jo"))
                    crew.group.memberIDs.append("jo")
                }
                let photoID = "fresh-\(crewID)"
                let item = FeedItem(id: FeedItem.photoID(photoID), memberID: "jo", createdAt: taken,
                                    kind: .photo(photoID: photoID, sessionID: "still-on-jo:1", caption: caption))
                guard (try? crew.addPost(item)) != nil, crewID == second else { return }
                _ = try? crew.react("🔥", to: item.id, by: "priya", at: now, calendar: calendar)
                _ = try? crew.comment(id: "fresh-comment", text: "save me a seat", on: item.id, by: "priya", at: now, calendar: calendar)
            }
        }
    }

    /// Sam settled one class with a note and said another isn't on this week.
    static func noteAndChange(now: Date = .now) async {
        let week = Scoring.weekInterval(containing: now, calendar: .current)
        await SocialModel.shared.changeFakeCrew(first) { crew in
            let plain = crew.summaries.indices.filter {
                let s = crew.summaries[$0]
                return s.memberID == "sam" && week.start <= s.scheduledStart && s.photoID == nil && !s.isCancelled
            }
            if let i = plain.first {
                crew.summaries[i].status = .unverified
                crew.summaries[i].minutesPresent = 0
                crew.summaries[i].resolutionNote = "Phone died, I was there"
            }
            if plain.count > 1 { crew.summaries[plain[1]].notOnThisWeek = true }
        }
    }

    /// Jordan says a class was cancelled, and nobody has doubted it yet.
    static func undoubtedCancellation(now: Date = .now) async {
        let start = now.addingTimeInterval(-2 * 3600)
        await SocialModel.shared.changeFakeCrew(first) { crew in
            let request = CancellationRequest(sessionID: "phys-jordan:1", classID: "phys", classLabel: "PHYS 151", scheduledStart: start,
                                              scheduledEnd: start.addingTimeInterval(3000))
            _ = try? crew.postCancellation(id: "fake-undoubted", request, by: "jordan", at: now)
        }
    }

    /// The second Crew can't be reached: whatever I send it fails after a few seconds. Again: it's back.
    static func secondCrewUnreachable() {
        let social = SocialModel.shared
        social.unreachableFakeCrews = social.unreachableFakeCrews.isEmpty ? [second: 4] : [:]
    }

    /// Everyone else leaves the second Crew.
    static func aloneInSecondCrew() async {
        let me = SeedData.meID
        await SocialModel.shared.changeFakeCrew(second) { crew in
            for id in crew.group.memberIDs where id != me { crew.removeMember(id) }
        }
    }
}

extension SeedData.Output {
    /// When `FakePreview.friendAway` is on: Casey, who signed the bet, sits out of it. Nothing of Casey's is from after
    /// the app last ran.
    func withFriendAway(now: Date, calendar: Calendar) -> SeedData.Output {
        let id = "casey"
        guard FakePreview.friendAway, group.id == "circle-1", let i = members.firstIndex(where: { $0.id == id }) else { return self }
        var out = self
        let last = now.addingTimeInterval(-40 * 86_400)
        out.members[i].due = DueClasses(from: CalendarDay(last, calendar: calendar), zone: calendar.timeZone.identifier, days: [])
        out.summaries.removeAll { $0.memberID == id && $0.scheduledStart >= last }
        out.posts.removeAll { $0.memberID == id && $0.createdAt >= last }
        return out
    }
}

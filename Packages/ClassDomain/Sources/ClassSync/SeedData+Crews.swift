import Foundation
import ClassDomain

/// Fake data with several Crews, so the screens can be tried without Firebase. The first Crew is
/// the usual seed (`generate`); the second is a smaller Crew of three (Alex, Jordan, Riley) with
/// no bet. Alex's attendance is in both, but Alex's photos went only to the first: the second sees
/// "went" (`classPhotoTaken`, no photo id) and none of Alex's posts or pins.
extension SeedData {
    public static let secondCrewMemberIDs = ["alex", "jordan", "riley"]

    public static func crews(now: Date, calendar: Calendar, weeks: Int = 6, seed: UInt64 = 2026) -> [Output] {
        let first = generate(now: now, calendar: calendar, weeks: weeks, seed: seed)
        return [first, secondCrew(from: first)]
    }

    /// The second fake Crew, cut from the first one's history.
    public static func secondCrew(from first: Output) -> Output {
        let ids = Set(secondCrewMemberIDs)
        let me = first.members[0].id
        let members = first.members.filter { ids.contains($0.id) }.map { m -> Member in
            var m = m
            if m.id == me { m.pinnedPhotos = [] }   // pins point at photos this Crew never got
            return m
        }
        let summaries = first.summaries.filter { ids.contains($0.memberID) }.map { s in
            s.memberID == me ? CrewFanout.summary(s, photoVisible: false) : s
        }
        let posts = first.posts.filter { ids.contains($0.memberID) && $0.memberID != me }
        let postIDs = Set(posts.map(\.id))
        let reactions = first.reactions.filter { ids.contains($0.memberID) && postIDs.contains($0.itemID) }
        let topLevel = first.comments.filter {
            ids.contains($0.authorID) && postIDs.contains($0.itemID) && $0.replyToID == nil
        }
        let topIDs = Set(topLevel.map(\.id))
        let replies = first.comments.filter {
            ids.contains($0.authorID) && postIDs.contains($0.itemID) && ($0.replyToID.map(topIDs.contains) ?? false)
        }
        let group = FriendGroup(id: "circle-2", name: "Lab Rats", memberIDs: members.map(\.id), agreement: "")
        return Output(group: group, members: members, summaries: summaries, terms: first.terms, season: first.season,
                      posts: posts, reactions: reactions, comments: topLevel + replies)
    }
}

import Foundation
import ClassDomain
import ClassSync

extension SeedData.Output {
    /// Fake data only: a photo for every weekday of last week, so the weekly reel can be tried from
    /// Monday to Friday (the seed's own last-week photos usually all land on Friday). Only for a Crew
    /// that has photos from last week; attendance, scores and badges don't change.
    func withPhotosForTheReel(now: Date, calendar: Calendar) -> SeedData.Output {
        let week = Recaps.lastFinishedWeek(before: now, calendar: calendar)
        func inWeek(_ date: Date) -> Bool { week.start <= date && date < week.end }
        guard posts.contains(where: { inWeek($0.createdAt) }) else { return self }
        let captions = ["back row, front row energy", nil, "snack break counts as studying", nil, "made it. barely."]
        var out = self
        for i in 0..<WeekReel.days {
            guard let day = calendar.date(byAdding: .day, value: i, to: week.start),
                  !posts.contains(where: { calendar.isDate($0.createdAt, inSameDayAs: day) }) else { continue }
            let went = summaries.filter {
                calendar.isDate($0.scheduledStart, inSameDayAs: day) && $0.scoringState(at: now) == .counted(attended: true)
            }
            guard !went.isEmpty else { continue }
            let session = went[(i * 2) % went.count]
            let photoID = "fake-reel-\(i)"
            let post = FeedItem(id: FeedItem.photoID(photoID), memberID: session.memberID,
                                createdAt: session.scheduledStart.addingTimeInterval(9 * 60),
                                kind: .photo(photoID: photoID, sessionID: session.id, caption: captions[i]))
            out.posts.append(post)
            out.reactions += members.filter { $0.id != session.memberID }.prefix(2).map {
                Reaction(itemID: post.id, memberID: $0.id, emoji: "😂", createdAt: post.createdAt.addingTimeInterval(1800))
            }
        }
        out.posts.sort { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
        return out
    }
}

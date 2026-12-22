import Foundation

/// One photo in Stories and at the top of Home. The same photo posted to several Crews is one story:
/// its `id` is built from who took it and when, which is the same in every Crew. Each Crew has its own
/// post of it, with its own reactions and comments (`copies`).
public struct StoryPhoto: Sendable, Hashable, Identifiable {
    /// The photo as one Crew has it.
    public struct Copy: Sendable, Hashable {
        public var crewID: String
        public var item: FeedItem
    }

    /// The Crew this copy is from: its reactions and comments are the ones shown.
    public var crewID: String
    public var item: FeedItem
    public var photoID: String
    public var sessionID: String?
    public var caption: String?
    /// Every Crew that has it, the one shown first. `shown(in:)` turns to another.
    public private(set) var copies: [Copy]

    /// Nil when `item` isn't a photo post.
    public init?(crewID: String, item: FeedItem) {
        guard case .photo(let photoID, let sessionID, let caption) = item.kind else { return nil }
        self.crewID = crewID
        self.item = item
        self.photoID = photoID
        self.sessionID = sessionID
        let trimmed = caption?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.caption = trimmed.isEmpty ? nil : trimmed
        copies = [Copy(crewID: crewID, item: item)]
    }

    /// The same photo as another Crew has it; nil when that Crew didn't get it.
    public func shown(in crewID: String) -> StoryPhoto? {
        guard let copy = copies.first(where: { $0.crewID == crewID }),
              var photo = StoryPhoto(crewID: crewID, item: copy.item) else { return nil }
        photo.copies = copies
        return photo
    }

    mutating func add(_ other: StoryPhoto) {
        guard !copies.contains(where: { $0.crewID == other.crewID }) else { return }
        copies.append(Copy(crewID: other.crewID, item: other.item))
    }

    /// "Verified ✓". The camera only opens during class, so a photo with a class is verified before that
    /// class has a result (`session`, nil until the photographer's phone publishes it after class).
    public func isVerified(session: SessionSummary?) -> Bool {
        guard let session else { return sessionID != nil }
        return !session.isCancelled && !session.notOnThisWeek && !session.isTest
    }

    public var memberID: String { item.memberID }
    public var createdAt: Date { item.createdAt }

    /// What "seen" is remembered by on this phone.
    public var id: String { Self.id(memberID: memberID, takenAt: createdAt) }

    public static func id(memberID: String, takenAt: Date) -> String {
        "\(memberID)|\(Int(takenAt.timeIntervalSince1970))"
    }
}

/// One friend's photos of the week, oldest first.
public struct StoryPerson: Sendable, Hashable, Identifiable {
    public var memberID: String
    public var photos: [StoryPhoto]
    public var unseenIDs: Set<String>

    public init(memberID: String, photos: [StoryPhoto], unseenIDs: Set<String>) {
        self.memberID = memberID
        self.photos = photos
        self.unseenIDs = unseenIDs
    }

    public var id: String { memberID }
    public var hasUnseen: Bool { !unseenIDs.isEmpty }
    /// Where their story starts: the first photo not seen yet, or the first one.
    public var startIndex: Int { photos.firstIndex { unseenIDs.contains($0.id) } ?? 0 }
}

/// Stories (docs/PRODUCT.md, "The feed"): one friend after another, unseen first. No ranking: what's
/// newest comes first.
public enum Stories {
    /// The photos of these feeds (in the order I joined the Crews), each once, newest first. A photo in
    /// several Crews is shown from the first feed that has it, and knows the others.
    ///
    /// - Parameter all: every Crew's feed, when `feeds` is only some of them: their copies of these photos
    ///   are remembered too.
    public static func photos(_ feeds: [(crewID: String, items: [FeedItem])],
                              copiesFrom all: [(crewID: String, items: [FeedItem])] = []) -> [StoryPhoto] {
        var index: [String: Int] = [:]
        var out: [StoryPhoto] = []
        for feed in feeds {
            for item in feed.items {
                guard let photo = StoryPhoto(crewID: feed.crewID, item: item) else { continue }
                if let i = index[photo.id] {
                    out[i].add(photo)
                } else {
                    index[photo.id] = out.count
                    out.append(photo)
                }
            }
        }
        for feed in all {
            for item in feed.items {
                guard let photo = StoryPhoto(crewID: feed.crewID, item: item), let i = index[photo.id] else { continue }
                out[i].add(photo)
            }
        }
        return out.sorted { ($0.createdAt, $0.id) > ($1.createdAt, $1.id) }
    }

    /// Friends' photos not seen on this phone yet, newest first. My own are never "new" to me.
    public static func unseen(_ photos: [StoryPhoto], seen: Set<String>, me: String?) -> [StoryPhoto] {
        photos.filter { $0.memberID != me && !seen.contains($0.id) }
    }

    /// Everyone with photos: friends with something unseen first (the newest unseen photo first), then
    /// the others (newest photo first), and me last.
    public static func people(_ photos: [StoryPhoto], seen: Set<String>, me: String?) -> [StoryPerson] {
        let people = Dictionary(grouping: photos, by: \.memberID).map { id, list -> StoryPerson in
            StoryPerson(memberID: id, photos: list.sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) },
                        unseenIDs: Set(unseen(list, seen: seen, me: me).map(\.id)))
        }
        func order(_ p: StoryPerson) -> (group: Int, newest: Date) {
            if p.memberID == me { return (2, p.photos.last?.createdAt ?? .distantPast) }
            if let newest = p.photos.last(where: { p.unseenIDs.contains($0.id) }) { return (0, newest.createdAt) }
            return (1, p.photos.last?.createdAt ?? .distantPast)
        }
        return people.sorted {
            let a = order($0), b = order($1)
            if a.group != b.group { return a.group < b.group }
            if a.newest != b.newest { return a.newest > b.newest }
            return $0.memberID < $1.memberID
        }
    }

    /// "All caught up": the photo of today with the most reactions; without one today, of the week.
    /// `reactions`: counts by `StoryPhoto.id` (missing: not loaded, or none). Ties: the newest.
    public static func mostReacted(_ photos: [StoryPhoto], reactions: [String: Int], at now: Date,
                                   calendar: Calendar) -> (photo: StoryPhoto, isToday: Bool)? {
        let today = photos.filter { calendar.isDate($0.createdAt, inSameDayAs: now) }
        let pool = today.isEmpty ? photos : today
        guard let best = pool.max(by: {
            (reactions[$0.id] ?? 0, $0.createdAt, $0.id) < (reactions[$1.id] ?? 0, $1.createdAt, $1.id)
        }) else { return nil }
        return (best, !today.isEmpty)
    }

    /// Which people to draw along the top when there are more than fit: `limit` of them, with the one
    /// being watched among them.
    public static func window(count: Int, around index: Int, limit: Int) -> Range<Int> {
        guard count > limit, limit > 0 else { return 0..<max(0, count) }
        let start = min(max(0, index - 1), count - limit)
        return start..<(start + limit)
    }
}

/// Going through Stories: right for next, left for back. The order is fixed when it opens, so
/// photos becoming "seen" on the way don't move anyone.
public struct StoryRun: Sendable, Hashable {
    /// Where to start: at a person, or at one photo.
    public enum Start: Sendable, Hashable {
        case person(String)
        case photo(String)
    }

    public let people: [StoryPerson]
    public private(set) var personIndex = 0
    public private(set) var photoIndex = 0
    /// Past the last photo: "You've seen everything".
    public private(set) var isDone: Bool

    public init(people: [StoryPerson], start: Start? = nil) {
        let withPhotos = people.filter { !$0.photos.isEmpty }
        self.people = withPhotos
        isDone = withPhotos.isEmpty
        switch start {
        case .person(let id):
            personIndex = withPhotos.firstIndex { $0.memberID == id } ?? 0
            photoIndex = person?.startIndex ?? 0
        case .photo(let id):
            personIndex = withPhotos.firstIndex { $0.photos.contains { $0.id == id } } ?? 0
            photoIndex = person?.photos.firstIndex { $0.id == id } ?? person?.startIndex ?? 0
        case nil:
            photoIndex = person?.startIndex ?? 0
        }
    }

    public var person: StoryPerson? { people.indices.contains(personIndex) ? people[personIndex] : nil }

    public var current: StoryPhoto? {
        guard !isDone, let person, person.photos.indices.contains(photoIndex) else { return nil }
        return person.photos[photoIndex]
    }

    /// The next photo of this person, then the next person (from their first unseen photo).
    public mutating func next() {
        guard !isDone, let person else { return }
        if photoIndex + 1 < person.photos.count {
            photoIndex += 1
        } else if personIndex + 1 < people.count {
            personIndex += 1
            photoIndex = people[personIndex].startIndex
        } else {
            isDone = true
        }
    }

    /// The previous photo, or the previous person's last one. Stays put at the very start.
    public mutating func back() {
        if isDone {
            isDone = people.isEmpty
        } else if photoIndex > 0 {
            photoIndex -= 1
        } else if personIndex > 0 {
            personIndex -= 1
            photoIndex = max(0, people[personIndex].photos.count - 1)
        }
    }
}

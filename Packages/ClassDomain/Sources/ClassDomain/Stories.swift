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

    /// The photo without the copies that were deleted: from the Crew it's shown from, or else from the first
    /// one that still has it. Nil when no Crew has it any more.
    ///
    /// - Parameter posts: Crew → the ids of the posts it has now. A Crew that isn't in it hasn't loaded, and
    ///   its copy stays.
    public func kept(in posts: [String: Set<String>]) -> StoryPhoto? {
        let left = copies.filter { posts[$0.crewID]?.contains($0.item.id) ?? true }
        guard left.count < copies.count else { return self }
        guard let first = left.first(where: { $0.crewID == crewID }) ?? left.first,
              var photo = StoryPhoto(crewID: first.crewID, item: first.item) else { return nil }
        photo.copies = left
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

/// Whether a photo in Stories was looked at, and so is seen (decision D46). What was only swiped past stays new:
/// Home's dots, the rings and the order of Stories all follow from that.
public enum StoryLook: Sendable, Hashable {
    /// It's on the screen at rest, on its own, for this long now.
    case onScreen(TimeInterval)
    /// I tapped on to the next photo, commented or reacted: a choice about this one, however quick.
    case acted

    /// Long enough to see what's on it; crossing Stories on the way to the Board is shorter.
    public static let enough: TimeInterval = 1

    public var counts: Bool {
        switch self {
        case .onScreen(let time): return time >= Self.enough
        case .acted: return true
        }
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

    /// A Crew's photos of this week. Nil: it hasn't loaded, which is never "none".
    public struct CrewPhotos: Sendable, Hashable {
        public var crewID: String
        public var photos: [StoryPhoto]?

        public init(crewID: String, photos: [StoryPhoto]?) {
            self.crewID = crewID
            self.photos = photos
        }
    }

    /// The Crew that Stories offer after the last photo, or when the one I'm in has none.
    public struct NextCrew: Sendable, Hashable {
        public enum Reason: Sendable, Hashable {
            /// Friends' photos I haven't seen.
            case new(Int)
            /// Photos of mine that the Crew I'm in didn't get.
            case mine(Int)
            /// The Crew I'm in has no photos, this one does.
            case photos(Int)
        }

        public var crewID: String
        public var reason: Reason
        /// The newest photo the reason is about.
        public var photo: StoryPhoto

        /// Where its Stories open: at my photo when that's what was offered (I come last in them), else as always.
        public var start: StoryRun.Start? {
            if case .mine = reason { return .photo(photo.id) }
            return nil
        }
    }

    /// Stories opened from Home show one Crew (decision D60). So that my own photo can always be found, they don't
    /// only offer a Crew with something new, but also one with a photo of mine that isn't here.
    ///
    /// - Parameters:
    ///   - shown: the Crew I'm in; nil: all of them, so nothing of mine is elsewhere.
    ///   - watched: the photos (`StoryPhoto.id`) of the Stories before these, since they opened, whichever Crews they
    ///     were of. A Crew isn't offered for them again, or two Crews would offer each other for ever.
    public static func nextCrew(after shown: String?, watched: Set<String> = [], crews: [CrewPhotos], seen: Set<String>,
                                me: String?) -> NextCrew? {
        let others = crews.filter { $0.crewID != shown }
        for crew in others {
            let new = unseen(crew.photos ?? [], seen: seen, me: me)
            if let first = new.first { return NextCrew(crewID: crew.crewID, reason: .new(new.count), photo: first) }
        }
        guard let shown, let here = crews.first(where: { $0.crewID == shown })?.photos else { return nil }
        let known = watched.union(here.map(\.id))
        for crew in others {
            let mine = (crew.photos ?? []).filter { $0.memberID == me && !known.contains($0.id) }
            if let first = mine.first { return NextCrew(crewID: crew.crewID, reason: .mine(mine.count), photo: first) }
        }
        guard here.isEmpty else { return nil }
        for crew in others {
            if let photos = crew.photos, let first = photos.first(where: { !known.contains($0.id) }) {
                return NextCrew(crewID: crew.crewID, reason: .photos(photos.count), photo: first)
            }
        }
        return nil
    }

    /// Whether "no photos this week" is true of all my Crews: each has loaded, and none has one.
    public static func nobodyPosted(_ crews: [CrewPhotos]) -> Bool { crews.allSatisfy { $0.photos?.isEmpty == true } }

    /// Which people to draw along the top when there are more than fit: `limit` of them, with the one
    /// being watched among them.
    public static func window(count: Int, around index: Int, limit: Int) -> Range<Int> {
        guard count > limit, limit > 0 else { return 0..<max(0, count) }
        let start = min(max(0, index - 1), count - limit)
        return start..<(start + limit)
    }
}

/// Going through Stories: right for next, left for back. The order is fixed when it opens, so
/// photos becoming "seen" on the way don't move anyone. Only a deleted photo leaves it (`keep(in:)`).
public struct StoryRun: Sendable, Hashable {
    /// Where to start: at a person, or at one photo.
    public enum Start: Sendable, Hashable {
        case person(String)
        case photo(String)
    }

    public private(set) var people: [StoryPerson]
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

    /// The photo with this `StoryPhoto.id`; nil when it isn't in here (any more).
    public func photo(_ id: String) -> StoryPhoto? {
        people.lazy.flatMap(\.photos).first { $0.id == id }
    }

    /// The `StoryPhoto.id` of every photo in here.
    public var photoIDs: Set<String> { Set(people.flatMap(\.photos).map(\.id)) }

    /// The Crews' posts changed. With photos in here only the deleted ones go (`keep(in:)`), so nothing moves under
    /// the person watching. Without any, it starts with what has come in since.
    public mutating func follow(_ posts: [String: Set<String>], orStart fresh: () -> StoryRun) {
        keep(in: posts)
        if people.isEmpty { self = fresh() }
    }

    /// Drops the photos that were deleted while I'm watching (`StoryPhoto.kept(in:)`). If the one on screen
    /// goes, what would have come next takes its place.
    public mutating func keep(in posts: [String: Set<String>]) {
        var left: [StoryPerson] = []
        // Where the current photo ends up, or the one after it if it's gone.
        var person = 0, photo = 0
        for (i, p) in people.enumerated() {
            var photos: [StoryPhoto] = []
            if i == personIndex { person = left.count }
            for (k, one) in p.photos.enumerated() {
                if i == personIndex, k == photoIndex { photo = photos.count }
                if let kept = one.kept(in: posts) { photos.append(kept) }
            }
            guard !photos.isEmpty else { continue }
            left.append(StoryPerson(memberID: p.memberID, photos: photos,
                                    unseenIDs: p.unseenIDs.intersection(photos.map(\.id))))
        }
        guard left != people else { return }
        let watched = self.person?.memberID
        people = left
        if !isDone {
            if left.indices.contains(person), left[person].memberID != watched {
                photo = left[person].startIndex   // the last of theirs went: the next person
            } else if left.indices.contains(person), photo >= left[person].photos.count {
                person += 1
                if left.indices.contains(person) { photo = left[person].startIndex }
            }
            isDone = !left.indices.contains(person)
        }
        if isDone {   // "back" goes to the last photo
            person = max(0, left.count - 1)
            photo = max(0, (left.last?.photos.count ?? 0) - 1)
        }
        personIndex = person
        photoIndex = photo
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

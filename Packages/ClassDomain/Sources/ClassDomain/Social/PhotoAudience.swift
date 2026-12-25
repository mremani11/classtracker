import Foundation

/// "Who sees this photo" on the camera's post step (stage 5): which buttons there are, what the tick
/// list says and the line under them. With one or two Crews: "All crews" and a button per Crew.
/// From three: "All crews" and "Choose crews", which opens the list.
///
/// **Nothing picked means every Crew**, so a photo always goes somewhere. What was picked last is
/// remembered with `ClassSync.PhotoCrewChoice`, which this is made from and turned back into.
///
/// **Once some Crews have the photo** (a post to several where some failed, `markPosted`) only the ticks
/// count: the Crews still to get it are ticked, and with none ticked nobody gets it any more. A Crew
/// that has it can't be ticked, is never sent it again and is never said not to get it.
public struct PhotoAudience: Sendable, Hashable {
    public struct Crew: Sendable, Hashable, Identifiable {
        public var id: String
        public var name: String

        public init(id: String, name: String) {
            self.id = id
            self.name = name
        }
    }

    public struct Button: Sendable, Hashable, Identifiable {
        public enum Kind: Sendable, Hashable { case everyone, crew(String), list }
        public var kind: Kind
        public var title: String
        public var isSelected: Bool
        /// This Crew has the photo already: nothing to choose.
        public var isPosted = false

        public var id: Kind { kind }
        public var opensList: Bool { kind == .list }
    }

    /// From this many Crews there is a list instead of a button per Crew.
    public static let listFrom = 3

    public let crews: [Crew]
    /// The ticked Crews; empty = every Crew, or nobody (else) once `posted` isn't empty.
    private var ticked: Set<String>
    /// The Crews that have the photo.
    public private(set) var posted: Set<String>

    /// - Parameters:
    ///   - picked: Crew ids; ones not in `crews` are dropped. Empty = every Crew (nobody else once
    ///     `posted` isn't empty).
    ///   - posted: the Crews that already have the photo.
    public init(crews: [Crew], picked: [String], posted: Set<String> = []) {
        self.crews = crews
        self.posted = posted
        ticked = Set(picked).intersection(crews.map(\.id)).subtracting(posted)
    }

    /// For a photo that is posted later, where some Crews have it: the only one left is ticked (the button that
    /// opened this named it), of several none is. They didn't get it for a reason, so each has to be picked.
    public init(crews: [Crew], alreadyIn posted: Set<String>) {
        let left = crews.filter { !posted.contains($0.id) }
        self.init(crews: crews, picked: left.count == 1 ? left.map(\.id) : [], posted: posted)
    }

    public var usesList: Bool { crews.count >= Self.listFrom }
    /// Every Crew gets it, and none has it yet.
    public var isEveryone: Bool { posted.isEmpty && (ticked.isEmpty || ticked.count == crews.count) }
    /// The Crews the button sends the photo to, in order.
    public var chosen: [String] { crews.map(\.id).filter { isEveryone || ticked.contains($0) } }
    /// The ticked Crews, in order. What `init(crews:picked:posted:)` takes.
    public var picked: [String] { crews.map(\.id).filter(ticked.contains) }
    public func isTicked(_ id: String) -> Bool { ticked.contains(id) }
    public func isPosted(_ id: String) -> Bool { posted.contains(id) }

    // MARK: Changing it

    public mutating func press(_ button: Button) {
        switch button.kind {
        case .everyone: ticked = []
        case .crew(let id): if posted.isEmpty { ticked = [id] } else { toggle(id) }
        case .list: break
        }
    }

    public mutating func toggle(_ id: String) {
        guard crews.contains(where: { $0.id == id }), !posted.contains(id) else { return }
        if ticked.contains(id) { ticked.remove(id) } else { ticked.insert(id) }
    }

    /// These Crews got the photo. The other chosen ones stay ticked ("All crews" becomes a tick each),
    /// so trying again, or not, is up to me.
    public mutating func markPosted(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        ticked = Set(chosen).subtracting(ids)
        posted.formUnion(ids)
    }

    // MARK: Words

    public var buttons: [Button] {
        guard let first = crews.first else { return [] }
        guard posted.isEmpty else {
            // No "All crews": some have it already.
            if usesList { return [Button(kind: .list, title: ticked.isEmpty ? "Choose crews" : countTitle, isSelected: !ticked.isEmpty)] }
            return crews.map {
                Button(kind: .crew($0.id), title: $0.name, isSelected: ticked.contains($0.id), isPosted: posted.contains($0.id))
            }
        }
        // With one Crew, both buttons mean the same; the one tapped is the one that shows.
        let all = crews.count == 1 ? !ticked.contains(first.id) : isEveryone
        let everyone = Button(kind: .everyone, title: "All crews", isSelected: all)
        if usesList {
            return [everyone, Button(kind: .list, title: all ? "Choose crews" : countTitle, isSelected: !all)]
        }
        return [everyone] + crews.map { Button(kind: .crew($0.id), title: $0.name, isSelected: !all && ticked.contains($0.id)) }
    }

    /// The line under the buttons.
    public var hint: String {
        guard let first = crews.first else { return "" }
        guard posted.isEmpty else { return hintAfterPosting }
        if isEveryone { return "Everyone in \(crews.count == 1 ? first.name : "your crews") sees it" }
        let left = crews.filter { !ticked.contains($0.id) }
        let who = left.count == 1 ? left[0].name : "Your other \(left.count) crews"
        return "\(who) will see you went, not the photo"
    }

    private var hintAfterPosting: String {
        let have = crews.filter { posted.contains($0.id) }
        let get = crews.filter { ticked.contains($0.id) }
        let left = crews.filter { !posted.contains($0.id) && !ticked.contains($0.id) }
        let went = left.isEmpty ? nil : "\(Self.who(left)) will see you went, not the photo."
        let has = "\(Self.who(have)) \(have.count == 1 ? "has" : "have") it"
        if get.isEmpty { return went.map { "\(has). \($0)" } ?? has }
        return "Goes to \(Self.who(get)). " + (went ?? "\(Self.who(have)) already \(have.count == 1 ? "has" : "have") it.")
    }

    private static func who(_ crews: [Crew]) -> String { crews.count == 1 ? crews[0].name : "\(crews.count) crews" }

    /// The button that closes the list.
    public var doneTitle: String {
        guard posted.isEmpty else {
            if ticked.isEmpty { return "No more crews" }
            return ticked.count == 1 ? "Show \(countTitle) too" : "Show \(ticked.count) more crews"
        }
        if isEveryone { return "Keep all crews" }
        return ticked.count == 1 ? "Show \(countTitle) only" : "Show \(countTitle)"
    }

    /// The Crew's name when it's one, else "3 crews".
    private var countTitle: String { Self.who(crews.filter { ticked.contains($0.id) }) }
}

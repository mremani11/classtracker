import Foundation

/// "Who sees this photo" on the camera's post step (stage 5): which buttons there are, what the tick
/// list says and the line under them. With one or two Crews: "All crews" and a button per Crew.
/// From three: "All crews" and "Choose crews", which opens the list.
///
/// **Nothing picked means every Crew**, so a photo always goes somewhere. What was picked last is
/// remembered with `ClassSync.PhotoCrewChoice`, which this is made from and turned back into.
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

        public var id: Kind { kind }
        public var opensList: Bool { kind == .list }
    }

    /// From this many Crews there is a list instead of a button per Crew.
    public static let listFrom = 3

    public let crews: [Crew]
    /// The ticked Crews; empty = every Crew.
    private var ticked: Set<String>

    /// - Parameter picked: Crew ids; ones not in `crews` are dropped. Empty = every Crew.
    public init(crews: [Crew], picked: [String]) {
        self.crews = crews
        ticked = Set(picked).intersection(crews.map(\.id))
    }

    public var usesList: Bool { crews.count >= Self.listFrom }
    public var isEveryone: Bool { ticked.isEmpty || ticked.count == crews.count }
    /// The Crews that get the photo, in order.
    public var chosen: [String] { crews.map(\.id).filter { isEveryone || ticked.contains($0) } }
    /// The ticked Crews, in order; empty = every Crew. What `init(crews:picked:)` takes.
    public var picked: [String] { crews.map(\.id).filter(ticked.contains) }
    public func isTicked(_ id: String) -> Bool { ticked.contains(id) }

    /// The chosen Crews that don't have the photo yet (a post to several where some failed).
    public func remaining(posted: Set<String>) -> [String] { chosen.filter { !posted.contains($0) } }

    // MARK: Changing it

    public mutating func press(_ button: Button) {
        switch button.kind {
        case .everyone: ticked = []
        case .crew(let id): ticked = [id]
        case .list: break
        }
    }

    public mutating func toggle(_ id: String) {
        guard crews.contains(where: { $0.id == id }) else { return }
        if ticked.contains(id) { ticked.remove(id) } else { ticked.insert(id) }
    }

    // MARK: Words

    public var buttons: [Button] {
        guard let first = crews.first else { return [] }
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
        if isEveryone { return "Everyone in \(crews.count == 1 ? first.name : "your crews") sees it" }
        let left = crews.filter { !ticked.contains($0.id) }
        let who = left.count == 1 ? left[0].name : "Your other \(left.count) crews"
        return "\(who) will see you went, not the photo"
    }

    /// The button that closes the list.
    public var doneTitle: String {
        if isEveryone { return "Keep all crews" }
        return ticked.count == 1 ? "Show \(countTitle) only" : "Show \(countTitle)"
    }

    /// The Crew's name when it's one, else "3 crews".
    private var countTitle: String {
        if ticked.count == 1, let one = crews.first(where: { ticked.contains($0.id) }) { return one.name }
        return "\(ticked.count) crews"
    }
}

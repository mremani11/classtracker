import SwiftUI
import ClassDomain
import ClassSync

/// The cancelled classes a Crew asks me about, one at a time: at the bottom of Home until I answered (decision D60).
/// An answer stays with "Change" until I go on or leave Home.
struct VoteTurn: Equatable {
    /// Answered here, by `VoteTurn.key`.
    var answered: Set<String> = []
    /// Answered and gone on from.
    var done: Set<String> = []

    static func key(_ crewID: String, _ id: String) -> String { "\(crewID)|\(id)" }

    /// The one to show now.
    @MainActor
    func current(in crew: CrewLook, now: Date) -> Cancellation? {
        let waiting = Set(VoteCard.waiting(in: crew, now: now).map(\.id))
        let members = Set(crew.memberIDs)
        return (crew.snapshot?.cancellations ?? []).first {
            let key = Self.key(crew.id, $0.id)
            return !done.contains(key) && members.contains($0.posterID) && (waiting.contains($0.id) || answered.contains(key))
        }
    }
}

struct VoteCard: View {
    var cancellation: Cancellation
    var crew: CrewLook
    var now: Date
    @Binding var answered: Bool
    /// "OK" beside "Change": on to the next question. Nil: no such button.
    var goOn: (() -> Void)?

    @State private var busy = false
    @State private var error: String?
    /// "No" to one nobody has doubted yet: why, if I want to say.
    @State private var asking: Bool
    @State private var reason = CommentDraft()
    @FocusState private var typing: Bool

    init(cancellation: Cancellation, crew: CrewLook, now: Date, answered: Binding<Bool>, asking: Bool = false,
         goOn: (() -> Void)? = nil) {
        self.cancellation = cancellation
        self.crew = crew
        self.now = now
        _answered = answered
        self.goOn = goOn
        _asking = State(initialValue: asking)
    }

    private var social: SocialModel { SocialModel.shared }

    static func agreedKey(_ crewID: String, _ id: String) -> String { "agreed|\(crewID)|\(id)" }

    /// Those of a Crew that wait for my answer.
    static func waiting(in crew: CrewLook, now: Date) -> [Cancellation] {
        guard let snapshot = crew.snapshot, let me = CrewScreens.myID else { return [] }
        // From someone who left since: nobody is waiting for the answer.
        let members = Set(crew.memberIDs)
        let waiting = CancellationAsk.waiting(for: me, in: snapshot.cancellations, memberIDs: crew.memberIDs, at: now)
            // "Yes" to one nobody doubts needs no vote: it isn't asked again.
            .filter { !($0.startsVote && SeenPhotosStore.shared.seen.contains(agreedKey(crew.id, $0.id))) }
            .map(\.id)
        return snapshot.cancellations.filter { members.contains($0.posterID) && waiting.contains($0.id) }
    }

    private var ask: CancellationAsk? {
        CrewScreens.myID.flatMap { CancellationAsk(cancellation, for: $0, memberIDs: crew.memberIDs, at: now) }
    }

    /// Small: the photos under it are what Home is for (decision D46). Its buttons are still 44 to tap.
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                MemberAvatar(memberID: cancellation.posterID, name: poster, size: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text(Self.question(cancellation, now: now, calendar: .current))
                        .titleFont(size: 21, relativeTo: .title3)
                        .foregroundStyle(Theme.ink)
                    Text(claim)
                        .font(.figtree(.subheadline))
                        .foregroundStyle(Theme.inkSoft)
                    // Not whose it is: the card never says who thinks what.
                    if let doubt = cancellation.challenge?.reason {
                        Text("But: \(CrewCopy.quoted(doubt))")
                            .font(.figtree(.subheadline))
                            .foregroundStyle(Theme.inkSoft)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            if answered {
                HStack {
                    Text(answeredText)
                        .font(.figtree(size: 16, .bold, relativeTo: .callout))
                        .foregroundStyle(Theme.ink)
                    Spacer(minLength: 8)
                    if ask != nil {
                        Button { setAnswered(false) } label: {
                            Text("Change")
                                .font(.figtree(size: 16, .bold, relativeTo: .callout))
                                .foregroundStyle(Theme.accentLine)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Vote again")
                    }
                    if let goOn {
                        Button(action: goOn) {
                            Text("OK")
                                .font(.figtree(size: 16, .bold, relativeTo: .callout))
                                .foregroundStyle(Theme.ink)
                                .padding(.horizontal, 18)
                                .frame(minWidth: 44, minHeight: 44)
                                .background(Theme.raised, in: Capsule())
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Closes this question")
                    }
                }
                .frame(minHeight: 44)
            } else if asking {
                whyNot
            } else {
                HStack(spacing: 8) {
                    Button(yes) { vote(cancelled: true) }
                        .buttonStyle(PillButtonStyle(fill: Theme.accent, text: Theme.onAccent, height: 46, off: Theme.inkMute))
                    Button("No") {
                        if ask?.startsVote == true { setAsking(true) } else { vote(cancelled: false) }
                    }
                        .buttonStyle(PillButtonStyle(fill: Theme.raised, text: Theme.ink, height: 46, off: Theme.inkMute))
                        .accessibilityHint(ask?.startsVote == true ? "Asks the Crew to vote" : "")
                }
                .whileSending(busy)
            }
            if let error {
                Text(error).font(.figtree(.footnote)).foregroundStyle(Theme.accentLine)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    /// Only the one who starts the vote can give a reason.
    private var whyNot: some View {
        let isFine = reason.text.isEmpty || reason.canSend
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField("", text: $reason.text, prompt: Text("Why not? You can skip this").foregroundStyle(Theme.inkSoft))
                    .font(.figtree(size: 16, relativeTo: .callout))
                    .foregroundStyle(Theme.ink)
                    .tint(Theme.accentLine)
                    .focused($typing)
                    .submitLabel(.done)
                    .accessibilityLabel("Why not, optional")
                    .accessibilityHint("At most \(reason.limit) words")
                if !reason.text.isEmpty {
                    Text(reason.counterText).font(.figtree(.footnote)).monospacedDigit().foregroundStyle(Theme.inkSoft)
                        .accessibilityLabel("\(reason.wordCount) of \(reason.limit) words")
                }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .background(Theme.raised, in: Capsule())
            if let message = reason.inlineMessage {
                Text(message).font(.figtree(.footnote)).foregroundStyle(Theme.accentLine)
            }
            HStack(spacing: 8) {
                Button("Ask for a vote") { vote(cancelled: false) }
                    .buttonStyle(PillButtonStyle(fill: Theme.accent, text: Theme.onAccent, height: 46, off: Theme.inkMute))
                    .disabled(!isFine)
                Button("Back") { setAsking(false) }
                    .buttonStyle(PillButtonStyle(fill: Theme.raised, text: Theme.ink, height: 46, off: Theme.inkMute))
            }
        }
        .whileSending(busy)
    }

    private func setAsking(_ on: Bool) {
        withAnimation(.easeInOut(duration: 0.2)) { asking = on }
        typing = on
        if !on { reason.text = "" }
    }

    /// "Is HIST 140 off today?"
    static func question(_ c: Cancellation, now: Date, calendar: Calendar) -> String {
        guard c.scheduledStart > now else { return "Was \(c.classLabel) cancelled?" }
        let day = calendar.isDate(c.scheduledStart, inSameDayAs: now) ? "today" : "on \(CrewCopy.weekday(c.scheduledStart))"
        return "Is \(c.classLabel) off \(day)?"
    }

    private var yes: String { cancellation.scheduledStart > now ? "Yes, it’s off" : "Yes" }

    private var poster: String { crew.memberName(cancellation.posterID) }

    /// "Sam says Tuesday’s was", with the reason they gave.
    private var claim: String {
        // The question above has the day of one that's still to come.
        let said = cancellation.scheduledStart > now ? "\(poster) says so"
            : "\(poster) says \(CrewCopy.weekday(cancellation.scheduledStart))’s was"
        return cancellation.note.map { "\(said): \(CrewCopy.quoted($0))" } ?? said
    }

    private var answeredText: String {
        guard let ask else { return "Voted ✓ It’s decided" }
        return ask.startsVote ? "Got it ✓ Nobody doubts it so far" : "Voted ✓ \(ask.voted) of \(ask.eligible) so far"
    }

    private func setAnswered(_ on: Bool) {
        withAnimation(.easeInOut(duration: 0.2)) { answered = on }
    }

    private func vote(cancelled: Bool) {
        guard let ask else { return }
        let id = cancellation.id, crewID = crew.id
        if ask.startsVote && cancelled {
            SeenPhotosStore.shared.mark(Self.agreedKey(crewID, id))
            setAnswered(true)
            Haptics.tap()
            return
        }
        busy = true
        let why = reason.text.isEmpty ? nil : reason.text
        Task {
            let message: String?
            if ask.startsVote {
                message = await social.challenge(id, reason: why, in: crewID)
            } else {
                message = await social.vote(id, keep: cancelled, in: crewID)
            }
            busy = false
            error = message
            if message == nil {
                asking = false
                setAnswered(true)
                Haptics.success()
            } else {
                Haptics.warning()
            }
        }
    }
}

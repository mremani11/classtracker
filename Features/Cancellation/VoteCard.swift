import SwiftUI
import ClassDomain
import ClassSync

/// The cancelled classes of one Crew still waiting for my answer, as cards on Home
/// (`docs/design/screens/08-cancelled-vote.jpg`). They say how many voted, never which way, and are
/// gone the next time Home comes up after I answered.
struct VoteCards: View {
    var crew: CrewLook
    var now: Date
    /// Keys of the cards answered while Home is up.
    @Binding var answered: Set<String>

    var body: some View {
        ForEach(cards()) { c in
            VoteCard(cancellation: c, crew: crew, now: now, answered: Binding(
                get: { answered.contains(key(c)) },
                set: { on in
                    if on { answered.insert(key(c)) } else { answered.remove(key(c)) }
                }))
        }
    }

    private func key(_ c: Cancellation) -> String { "\(crew.id)|\(c.id)" }

    private func cards() -> [Cancellation] {
        guard let snapshot = crew.snapshot, let me = CrewScreens.myID else { return [] }
        // From someone who left since: nobody is waiting for the answer.
        let members = Set(crew.memberIDs)
        let waiting = CancellationAsk.waiting(for: me, in: snapshot.cancellations, memberIDs: crew.memberIDs, at: now)
            // "Yes" to one nobody doubts needs no vote: it isn't asked again.
            .filter { !($0.startsVote && SeenPhotosStore.shared.seen.contains(VoteCard.agreedKey(crew.id, $0.id))) }
            .map(\.id)
        return snapshot.cancellations.filter {
            members.contains($0.posterID) && (waiting.contains($0.id) || answered.contains(key($0)))
        }
    }
}

struct VoteCard: View {
    var cancellation: Cancellation
    var crew: CrewLook
    var now: Date
    @Binding var answered: Bool

    @State private var busy = false
    @State private var error: String?
    /// "No" to one nobody has doubted yet: why, if I want to say.
    @State private var asking: Bool
    @State private var reason = CommentDraft()
    @FocusState private var typing: Bool

    init(cancellation: Cancellation, crew: CrewLook, now: Date, answered: Binding<Bool>, asking: Bool = false) {
        self.cancellation = cancellation
        self.crew = crew
        self.now = now
        _answered = answered
        _asking = State(initialValue: asking)
    }

    private var social: SocialModel { SocialModel.shared }

    static func agreedKey(_ crewID: String, _ id: String) -> String { "agreed|\(crewID)|\(id)" }

    private var ask: CancellationAsk? {
        CrewScreens.myID.flatMap { CancellationAsk(cancellation, for: $0, memberIDs: crew.memberIDs, at: now) }
    }

    /// Small: the photos under it are what Home is for (decision D46). Its buttons are still 44 to tap.
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                MemberAvatar(memberID: cancellation.posterID, name: poster, size: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Was \(ClassLabel.short(cancellation.classLabel)) cancelled?")
                        .titleFont(size: 18, relativeTo: .headline)
                        .foregroundStyle(InverseCard.text)
                    Text(claim)
                        .font(.figtree(.subheadline))
                        .foregroundStyle(InverseCard.soft)
                    // Not whose it is: the card never says who thinks what.
                    if let doubt = cancellation.challenge?.reason {
                        Text("But: \(CrewCopy.quoted(doubt))")
                            .font(.figtree(.subheadline))
                            .foregroundStyle(InverseCard.soft)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            if answered {
                HStack {
                    Text(answeredText)
                        .font(.figtree(size: 16, .bold, relativeTo: .callout))
                        .foregroundStyle(InverseCard.text)
                    Spacer(minLength: 8)
                    if ask != nil {
                        Button { setAnswered(false) } label: {
                            Text("Change")
                                .font(.figtree(size: 16, .bold, relativeTo: .callout))
                                .foregroundStyle(InverseCard.link)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Vote again")
                    }
                }
                .frame(minHeight: 44)
            } else if asking {
                whyNot
            } else {
                HStack(spacing: 8) {
                    Button("Yes") { vote(cancelled: true) }
                        .buttonStyle(PillButtonStyle(fill: InverseCard.text, text: InverseCard.fill, height: 44))
                    Button("No") {
                        if ask?.startsVote == true { setAsking(true) } else { vote(cancelled: false) }
                    }
                        .buttonStyle(PillButtonStyle(fill: InverseCard.button, text: InverseCard.text, height: 44))
                        .accessibilityHint(ask?.startsVote == true ? "Asks the Crew to vote" : "")
                }
                .whileSending(busy)
            }
            if let error {
                Text(error).font(.figtree(.footnote)).foregroundStyle(InverseCard.link)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(InverseCard.fill, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    /// Only the one who starts the vote can give a reason.
    private var whyNot: some View {
        let isFine = reason.text.isEmpty || reason.canSend
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField("", text: $reason.text, prompt: Text("Why not? You can skip this").foregroundStyle(InverseCard.soft))
                    .font(.figtree(size: 16, relativeTo: .callout))
                    .foregroundStyle(InverseCard.text)
                    .tint(InverseCard.link)
                    .focused($typing)
                    .submitLabel(.done)
                    .accessibilityLabel("Why not, optional")
                    .accessibilityHint("At most \(reason.limit) words")
                if !reason.text.isEmpty {
                    Text(reason.counterText).font(.figtree(.footnote)).monospacedDigit().foregroundStyle(InverseCard.soft)
                        .accessibilityLabel("\(reason.wordCount) of \(reason.limit) words")
                }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .background(InverseCard.button, in: Capsule())
            if let message = reason.inlineMessage {
                Text(message).font(.figtree(.footnote)).foregroundStyle(InverseCard.link)
            }
            HStack(spacing: 8) {
                Button("Ask for a vote") { vote(cancelled: false) }
                    .buttonStyle(PillButtonStyle(fill: InverseCard.text, text: InverseCard.fill, height: 44))
                    .disabled(!isFine)
                Button("Back") { setAsking(false) }
                    .buttonStyle(PillButtonStyle(fill: InverseCard.button, text: InverseCard.text, height: 44))
            }
        }
        .whileSending(busy)
    }

    private func setAsking(_ on: Bool) {
        withAnimation(.easeInOut(duration: 0.2)) { asking = on }
        typing = on
        if !on { reason.text = "" }
    }

    private var poster: String { crew.memberName(cancellation.posterID) }

    /// "Sam says Tuesday’s was", with the reason they gave.
    private var claim: String {
        let day = CrewCopy.weekday(cancellation.scheduledStart)
        let said = "\(poster) says \(day)’s \(cancellation.scheduledStart > now ? "is off" : "was")"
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

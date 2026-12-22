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
        let waiting = CancellationAsk.waiting(for: me, in: snapshot.cancellations, memberIDs: crew.memberIDs, at: now)
            // "Yes" to one nobody doubts needs no vote: it isn't asked again.
            .filter { !($0.startsVote && SeenPhotosStore.shared.seen.contains(VoteCard.agreedKey(crew.id, $0.id))) }
            .map(\.id)
        return snapshot.cancellations.filter { waiting.contains($0.id) || answered.contains(key($0)) }
    }
}

struct VoteCard: View {
    var cancellation: Cancellation
    var crew: CrewLook
    var now: Date
    @Binding var answered: Bool

    @State private var busy = false
    @State private var error: String?

    private var social: SocialModel { SocialModel.shared }

    static func agreedKey(_ crewID: String, _ id: String) -> String { "agreed|\(crewID)|\(id)" }

    private var ask: CancellationAsk? {
        CrewScreens.myID.flatMap { CancellationAsk(cancellation, for: $0, memberIDs: crew.memberIDs, at: now) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 12) {
                MemberAvatar(memberID: cancellation.posterID, name: poster, size: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Was \(ClassLabel.short(cancellation.classLabel)) cancelled?")
                        .titleFont(size: 22, relativeTo: .title2)
                        .foregroundStyle(InverseCard.text)
                    Text(claim)
                        .font(.figtree(.subheadline))
                        .foregroundStyle(InverseCard.soft)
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
                .frame(minHeight: 54)
            } else {
                HStack(spacing: 8) {
                    Button("Yes") { vote(cancelled: true) }
                        .buttonStyle(PillButtonStyle(fill: InverseCard.text, text: InverseCard.fill))
                    Button("No") { vote(cancelled: false) }
                        .buttonStyle(PillButtonStyle(fill: InverseCard.button, text: InverseCard.text))
                        .accessibilityHint(ask?.startsVote == true ? "Asks the Crew to vote" : "")
                }
                .disabled(busy)
            }
            if let error {
                Text(error).font(.figtree(.footnote)).foregroundStyle(InverseCard.link)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(InverseCard.fill, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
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
        Task {
            let message: String?
            if ask.startsVote {
                message = await social.challenge(id, reason: nil, in: crewID)
            } else {
                message = await social.vote(id, keep: cancelled, in: crewID)
            }
            busy = false
            error = message
            if message == nil {
                setAnswered(true)
                Haptics.success()
            } else {
                Haptics.warning()
            }
        }
    }
}

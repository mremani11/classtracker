import SwiftUI
import ClassDomain

/// The brown desk everything about the bet lies on. The same in light and dark.
struct BetDesk: View {
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .top) {
                Theme.Bet.desk
                // The gaps between the planks.
                Printed.deskLine.frame(height: 3).offset(y: geo.size.height * 240 / 874)
                Printed.deskLine.frame(height: 3).offset(y: geo.size.height * 560 / 874)
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// The bet's sheet of paper: its words in handwriting, the small print and everyone's signatures
/// (`docs/design/screens/08-bet-sign.jpg`, `08-bet-signed.jpg`).
struct BetPaper<MySpace: View>: View {
    var text: String
    var smallPrint: String
    /// Everyone who signed, except me.
    var signers: [BetSigner]
    /// "Leo is sitting this one out".
    var sittingOut: String?
    /// My signature, or the box to sign in.
    @ViewBuilder var mySpace: MySpace

    var body: some View {
        Paper {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(BetCopy.heading(text))
                        .font(.figtree(.callout))
                        .foregroundStyle(Theme.Bet.paperMute)
                    Handwriting(text: text, size: BetCopy.size(text, largest: 50))
                        .lineSpacing(-6)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(minHeight: 100, alignment: .topLeading)
                }
                .accessibilityElement(children: .combine)
                Text(smallPrint)
                    .font(.figtree(.subheadline))
                    .foregroundStyle(Theme.Bet.paperMute)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 16)
                if !signers.isEmpty { signatures.padding(.top, 18) }
                if let sittingOut {
                    Text(sittingOut)
                        .font(.figtree(.footnote))
                        .foregroundStyle(Theme.Bet.paperMute)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 12)
                }
                mySpace.padding(.top, 14)
            }
        }
    }

    private var signatures: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 22, alignment: .top), GridItem(.flexible(), alignment: .top)], spacing: 12) {
            ForEach(signers) { SignatureCell(signer: $0) }
        }
    }
}

/// Someone who signed, for the paper.
struct BetSigner: Identifiable {
    var id: String
    var name: String
    /// Nil: signed without a drawing, so their name is written instead.
    var strokes: SignatureStrokes?
    /// Signed this week: in the bet from Monday.
    var startsMonday = false
}

/// One signature on its line. A drawing can be unreadable, so the name is printed small below it.
private struct SignatureCell: View {
    var signer: BetSigner

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Group {
                if let strokes = signer.strokes, !strokes.isEmpty {
                    SignatureDrawing(strokes: strokes)
                } else {
                    WrittenName(name: signer.name)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 50, alignment: .bottomLeading)
            .overlay(alignment: .bottom) { Printed.signatureLine.frame(height: 1.5) }
            if let small {
                Text(small)
                    .font(.figtree(.caption))
                    .foregroundStyle(Theme.Bet.paperMute)
                    .lineLimit(2)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Signed by \(signer.name)\(signer.startsMonday ? ", in from Monday" : "")")
    }

    private var small: String? {
        if signer.strokes?.isEmpty == false { return signer.startsMonday ? "\(signer.name), from Monday" : signer.name }
        return signer.startsMonday ? "from Monday" : nil
    }
}

/// A finished drawing, as wide as it gets.
struct SignatureDrawing: View {
    var strokes: SignatureStrokes

    var body: some View {
        GeometryReader { geo in
            SignatureInk(strokes: strokes.strokes)
                .stroke(Theme.Bet.pen, style: SignatureInk.style(width: geo.size.width))
        }
        .aspectRatio(SignatureInk.aspect, contentMode: .fit)
    }
}

/// My own signature, big, on its red line.
struct MySignature: View {
    var signer: BetSigner

    var body: some View {
        Group {
            if let strokes = signer.strokes, !strokes.isEmpty {
                SignatureDrawing(strokes: strokes)
            } else {
                WrittenName(name: signer.name, size: 66)
                    .frame(maxWidth: .infinity, minHeight: 88, alignment: .bottomLeading)
            }
        }
        .overlay(alignment: .bottom) { Printed.mySignatureLine.frame(height: 2) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Your signature")
    }
}

extension View {
    /// "Sign it for good?", with the bet in it. An alert: on iOS 26 a confirmation dialog is a bubble without
    /// its "Not yet" button, and this can't be undone.
    func signQuestion(_ bet: String, isPresented: Binding<Bool>, sign: @escaping () -> Void) -> some View {
        alert(BetCopy.confirmTitle, isPresented: isPresented) {
            Button("Not yet", role: .cancel) {}
            Button("Sign it", action: sign)
        } message: {
            Text(BetCopy.confirm(bet, startingOn: Proposals.effectiveDate(agreedAt: .now, calendar: .current)))
        }
    }
}

/// The bet's words. Pure, tested.
enum BetCopy {
    /// Printed at the top of the paper.
    static let line = "Whoever goes to class least"

    /// What's printed above these words: the line they finish, or "The bet" above a sentence of its own.
    /// An empty page still asks for the end of the line.
    static func heading(_ text: String) -> String {
        let isEmpty = text.allSatisfy(\.isWhitespace)
        return isEmpty || BetWording.finishesTheLine(text) ? line : "The bet"
    }

    /// The chips on the writing screen: a name and what it writes. Never an icon.
    static let ideas: [(label: String, text: String)] = [
        ("Coffee", "buys everyone coffee"),
        ("Dishes", "does the dishes for a week"),
        ("Karaoke", "sings one song at karaoke, crew picks it"),
        ("Bad photo", "lets us choose their profile picture"),
        ("Blank page", ""),
    ]

    /// Handwriting gets smaller for long bets (up to 500 characters are allowed).
    static func size(_ text: String, largest: CGFloat) -> CGFloat {
        switch text.count {
        case ...45: return largest
        case ...90: return min(largest, 42)
        case ...180: return min(largest, 34)
        default: return min(largest, 27)
        }
    }

    /// "Lab Rats, starting Monday. Changing it takes everyone who signed."
    static func smallPrint(crew: String, startsMonday: Bool) -> String {
        "\(crew)\(startsMonday ? ", starting Monday" : ""). Changing it takes everyone who signed."
    }

    /// "Leo is sitting this one out". Nil when everyone signed.
    static func sittingOut(_ names: [String]) -> String? {
        switch names.count {
        case 0: return nil
        case 1: return "\(names[0]) is sitting this one out"
        default: return "\(ReelCopy.list(names)) are sitting this one out"
        }
    }

    /// "Kim sits out until their app runs again: no word from it for 35 days". They signed. Nil: nobody.
    static func away(_ names: [String]) -> String? {
        guard !names.isEmpty else { return nil }
        let isOne = names.count == 1
        return "\(ReelCopy.list(names)) \(isOne ? "sits" : "sit") out until their \(isOne ? "app runs" : "apps run") again: "
            + "no word from \(isOne ? "it" : "them") for \(DueClasses.daysAhead) days"
    }

    static let confirmTitle = "Sign it for good?"

    /// Quotes the bet, so nobody signs something else than they think.
    static func confirm(_ bet: String, startingOn monday: Date) -> String {
        "“\(sentence(bet))”\nA signature can’t be changed or taken back. You’re in the bet from \(AgreementCopy.day(monday))."
    }

    /// The bet as one sentence: "Whoever goes to class least buys everyone coffee".
    static func sentence(_ bet: String) -> String {
        let bet = bet.trimmingCharacters(in: .whitespacesAndNewlines)
        return BetWording.finishesTheLine(bet) ? "\(line) \(bet)" : bet
    }

    /// Under the paper of someone who hasn't signed.
    static func beforeSigning(startingOn monday: Date) -> String {
        "Sign now and you’re in from \(AgreementCopy.day(monday)). Not signing is fine: you still show on the board."
    }

    /// The text on the paper changed while someone who hasn't signed was looking at it.
    static let changedUnderYou = "The bet just changed, so the signing box is empty again. Read it before you sign."

    /// I was writing the first bet and someone else's came in. `hadSigned`: there was ink of mine.
    static func cameFirst(_ name: String, bet: String, hadSigned: Bool) -> (title: String, text: String) {
        ("\(name)’s bet came first",
         "“\(sentence(bet))”\n" + (hadSigned ? "Your signature wasn’t used. " : "")
            + "You can still put yours to the Crew as a change. Everyone who signed has to agree.")
    }
}

import SwiftUI
import PhotosUI
import UIKit
import ClassDomain
import ClassSync

// The joining screens from "Who's sitting here?" on; the first ones are in JoinFlowView.swift.

// MARK: - Your picture and name

/// The picture completes the logo. It can wait ("Not now"): friends then see a plain silhouette, as
/// everywhere in the app. The name can't.
struct YouPage: View {
    var model: JoinFlowModel

    @State private var name = SyncProvider.shared.displayName
    @State private var picked: PhotosPickerItem?
    @State private var takingPhoto = false
    /// The last picture came from the library, so another one does too.
    @State private var fromLibrary = false
    @FocusState private var typing: Bool

    private var image: UIImage? {
        model.largePicture ?? ProfilePictureCache.shared.mine
    }

    var body: some View {
        JoinPage(back: { model.back() }, skip: skip, problem: model.problem) {
            JoinTitle(text: "Who’s sitting here?")
            Button(action: takePicture) { seat }
                .buttonStyle(.pressable)
                .disabled(model.isBusy)
                .accessibilityLabel(model.hasPicture ? "Your picture. Change it" : "Add your picture")
                .accessibilityIdentifier("join.seat")
                .frame(maxWidth: .infinity)
                .padding(.top, 28)
            JoinField(label: "Your crew sees this", placeholder: "Your name", size: 34, id: "crews.name",
                      text: $name, focus: $typing)
                .textContentType(.givenName)
                .padding(.top, 36)
        } buttons: {
            buttons
        }
        .onChange(of: name) { _, new in model.typing(new) }
        .onChange(of: picked) { _, item in
            guard let item else { return }
            Task { await use(item) }
        }
        .fullScreenCover(isPresented: $takingPhoto) {
            CameraPicker { image in
                takingPhoto = false
                if let image { use(image, fromLibrary: false) }
            }
            .ignoresSafeArea()
        }
    }

    private var skip: JoinSkip? {
        guard !model.hasPicture, !model.isBusy else { return nil }
        return JoinSkip(title: "Not now", id: "join.skipPicture", action: sitDown)
    }

    private var seat: some View {
        Group {
            if model.hasPicture {
                MySeat(picture: image, drop: model.pictures == 0 ? nil : model.pictures, width: 197)
            } else {
                Seat(bar: SeatLook.mine) { side in
                    ZStack {
                        FreeDot(color: SeatLook.mine, lineWidth: 3.4, dash: [13.6, 9.8])
                        SVGIcon.camera.stroked(size: side * 0.3, lineWidth: 2)
                            .foregroundStyle(SeatLook.mine)
                    }
                }
                .frame(width: 197)
            }
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var buttons: some View {
        if model.hasPicture {
            JoinButton(title: model.canTryAgain ? "Try again" : model.flow.way == .start ? "Looks good" : "Sit down", id: "join.sitDown", isBusy: model.isBusy, action: sitDown)
            if !model.isBusy { anotherPicture }
        } else if model.isBusy {
            JoinButton(title: "", id: "join.sitDown", isBusy: true) {}
        } else if model.canTryAgain {
            JoinButton(title: "Try again", id: "join.tryAgain", action: sitDown)
            if ProfileCamera.isAvailable {
                Button(action: takePicture) { QuietButtonLabel(title: "Take my picture") }
                    .buttonStyle(.pressable)
                    .accessibilityIdentifier("join.takePicture")
            } else {
                library { QuietButtonLabel(title: "Pick one from my photos") }
            }
        } else if ProfileCamera.isAvailable {
            JoinButton(title: "Take my picture", id: "join.takePicture", action: takePicture)
            library { QuietButtonLabel(title: "Pick one from my photos") }
        } else {
            library { PrimaryLabel(title: "Pick one from my photos") }
        }
    }

    @ViewBuilder
    private var anotherPicture: some View {
        if fromLibrary || !ProfileCamera.isAvailable {
            library { QuietButtonLabel(title: "Pick another one") }
        } else {
            Button(action: takePicture) { QuietButtonLabel(title: "Take it again") }
                .buttonStyle(.pressable)
                .accessibilityIdentifier("join.takeAgain")
        }
    }

    private func library<Label: View>(@ViewBuilder _ label: () -> Label) -> some View {
        PhotosPicker(selection: $picked, matching: .images, label: label)
            .buttonStyle(.plain)
            .accessibilityIdentifier("join.pickPicture")
    }

    private func takePicture() {
        typing = false
        if let standIn = ProfileCamera.standIn {
            use(standIn, fromLibrary: false)
        } else if ProfileCamera.isRefused || !ProfileCamera.isAvailable {
            model.say("Tendance can’t use the camera. Turn it on in the iPhone’s Settings, or pick a photo.")
        } else {
            takingPhoto = true
        }
    }

    private func use(_ item: PhotosPickerItem) async {
        let data = try? await item.loadTransferable(type: Data.self)
        picked = nil
        use(data.flatMap { UIImage(data: $0) }, fromLibrary: true)
    }

    private func use(_ image: UIImage?, fromLibrary: Bool) {
        self.fromLibrary = fromLibrary
        model.use(image)
    }

    private func sitDown() {
        typing = false
        model.sitDown(as: name)
    }
}

/// The apricot button's look, for a photo picker (which takes no button style of ours).
private struct PrimaryLabel: View {
    var title: String

    var body: some View {
        Text(title)
            .font(.figtree(size: 16, .bold, relativeTo: .body))
            .foregroundStyle(Theme.onAccent)
            .multilineTextAlignment(.center)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(Theme.accent, in: Capsule())
            .contentShape(Capsule())
    }
}

// MARK: - Save some seats

struct SaveSeatsPage: View {
    var model: JoinFlowModel
    /// To the timetable, or done.
    var goOn: () -> Void
    /// Into the app, without the timetable.
    var later: () -> Void

    @State private var members: [Member] = []
    @State private var seats: [String] = []
    @State private var sharing = false
    @State private var copied = false

    private var crew: CrewMembership? { model.flow.crew }
    private var me: String? { model.actions.myID() }

    var body: some View {
        JoinPage(skip: skip, holdsTop: true, problem: model.problem) {
            JoinTitle(text: "Save some seats")
            JoinText(text: "One code works for everyone.").padding(.top, 4)
            SeatGrid(seats: seats, members: members, me: me)
                .padding(.top, 26)
            if seats.count > Seats.shown {
                JoinText(text: "And \(seats.count - Seats.shown) more.").padding(.top, 12)
            }
            Spacer(minLength: 16)
            if model.flow.isInviteSent {
                Text(copied ? "Code copied. Seats fill up as people join." : "Sent. Seats fill up as people join.")
                    .font(.figtree(.body))
                    .foregroundStyle(Theme.inkSoft)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("join.sent")
            }
        } buttons: {
            if model.flow.isInviteSent {
                JoinButton(title: model.hasClasses ? "Done" : "Add my classes", id: "join.addClasses", action: goOn)
                Button { sharing = true } label: { QuietButtonLabel(title: "Send it again") }
                    .buttonStyle(.pressable)
            } else {
                JoinButton(title: "Send the invite", id: "join.sendInvite") { sharing = true }
                codeButton
            }
        }
        .sheet(isPresented: $sharing) {
            ShareSheet(text: invite) { sent in
                sharing = false
                guard sent else { return }
                copied = false
                markSent()
            }
            .presentationDetents([.medium, .large])
            .ignoresSafeArea()
        }
        .task(id: crew?.groupID) { await follow() }
    }

    /// Nobody has to invite somebody right now; the code stays in Settings.
    private var skip: JoinSkip? {
        guard model.flow.isInviteSent else { return JoinSkip(title: "Not now", id: "join.skipInvite", action: goOn) }
        return model.hasClasses ? nil : JoinSkip(title: "Not now", id: "join.skipClasses", action: later)
    }

    private func markSent() {
        model.inviteSent()
        if let crew { InvitesSent.shared.mark(crew.groupID) }   // Home needn't ask for it
    }

    private var invite: String {
        CrewInvite.text(from: model.actions.myName(), crew: crew?.groupName ?? "", code: crew?.inviteCode ?? "")
    }

    private var codeButton: some View {
        let code = InviteCode.display(crew?.inviteCode ?? "")
        let spelled = code.map { String($0) }.joined(separator: " ")
        let shown = Text(code).font(.figtree(size: 16, .bold, relativeTo: .callout)).tracking(1.3).underline(true, pattern: .dash)
        return Button {
            UIPasteboard.general.string = code
            copied = true
            markSent()
            Haptics.success()
        } label: {
            (Text("or share the code ") + shown)
                .font(.figtree(size: 16, relativeTo: .callout))
                .foregroundStyle(Theme.inkSoft)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 46)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("Copy the code \(spelled)")
        .accessibilityIdentifier("join.copyCode")
    }

    private func follow() async {
        if let me, seats.isEmpty {
            members = [Member(id: me, displayName: model.actions.myName(), profilePicture: ProfilePictureStore.shared.data)]
            seats = [me]
        }
        guard let crew, let stream = model.actions.members(crew.groupID) else { return }
        for await list in stream where !list.isEmpty {
            withAnimation(.easeInOut(duration: 0.3)) {
                members = list
                seats = Seats.arrange(seats, members: list.map(\.id), me: me)
            }
        }
    }
}

/// iOS's share sheet, which says whether something was sent (`ShareLink` doesn't).
struct ShareSheet: UIViewControllerRepresentable {
    var text: String
    var onDone: (Bool) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let sheet = UIActivityViewController(activityItems: [text], applicationActivities: nil)
        sheet.completionWithItemsHandler = { _, completed, _, _ in onDone(completed) }
        return sheet
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

// MARK: - You're in

struct YouAreInPage: View {
    var model: JoinFlowModel
    var goOn: () -> Void
    /// Into the app, without the timetable.
    var later: () -> Void

    private var image: UIImage? {
        model.largePicture ?? ProfilePictureCache.shared.mine
    }

    private var crewName: String { model.flow.crew?.groupName ?? "your crew" }

    var body: some View {
        JoinPage(skip: model.hasClasses ? nil : JoinSkip(title: "Not now", id: "join.skipClasses", action: later), problem: model.problem) {
            MySeat(picture: image, drop: 1, width: 227, isIn: !model.flow.wasIn)
                .frame(maxWidth: .infinity)
                .padding(.top, 37)
            Spacer(minLength: 32)
            JoinTitle(text: model.flow.wasIn ? "You’re already in" : "You’re in", size: 46)
                .accessibilityIdentifier("join.youAreIn")
            JoinText(text: model.hasClasses ? "Your classes count in \(crewName) too."
                     : "Add your classes so \(crewName) knows when to look for you.")
                .padding(.top, 8)
                .padding(.bottom, 24)
        } buttons: {
            JoinButton(title: model.hasClasses ? "Done" : "Add my classes", id: "join.addClasses", action: goOn)
        }
    }
}

// MARK: - Reminders

/// Asked once there is a class to be reminded of. Not drawn: one plain sentence and its button
/// (docs/design/README.md, "Not designed yet"). iOS's own question follows only on "Turn on reminders".
struct RemindersPage: View {
    var onDone: () -> Void

    @State private var asking = false

    var body: some View {
        JoinPage {
            JoinTitle(text: "Don’t miss the moment").padding(.top, 45)
            JoinText(text: "A photo in class is how a class counts. Tendance can remind you when each one starts.")
                .padding(.top, 8)
        } buttons: {
            JoinButton(title: "Turn on reminders", id: "reminders.turnOn", isBusy: asking) {
                asking = true
                Task {
                    await Reminders.ask()
                    onDone()
                }
            }
            Button(action: onDone) { QuietButtonLabel(title: "Not now") }
                .buttonStyle(.pressable)
                .accessibilityIdentifier("reminders.notNow")
        }
    }
}

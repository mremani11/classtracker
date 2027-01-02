import SwiftUI
import SwiftData
import PhotosUI
import UIKit
import ClassDomain

/// "Bring in your timetable" (docs/design/screens/09-timetable-1-import.jpg): from a screenshot, from the
/// calendars on this phone, or typed in. Whatever is found goes to the check screen first; nothing is
/// saved before the user says it looks right. Show it full screen; `onClose` is called when it's done or
/// dismissed.
struct TimetableImportFlow: View {
    /// What it opens on.
    enum Start: String, Identifiable {
        /// All the ways in, with the screenshot on top.
        case everything
        /// Every calendar on this iPhone. Asks for them, as its button said so.
        case calendars
        case typeIn

        var id: String { rawValue }
    }

    var start = Start.everything
    var onClose: () -> Void

    var body: some View {
        TimetableGate(onClose: onClose) {
            NavigationStack {
                // The arrow of the last two leaves: there is no page under them.
                switch start {
                case .everything: ImportStartView(onClose: onClose)
                case .calendars: CalendarImportView(account: nil, onDone: onClose).plainBack()
                case .typeIn: ClassEditorView(existing: nil, onSaved: onClose).plainBack()
                }
            }
        }
        .tendanceTheme()
    }
}

private struct ImportStartView: View {
    /// Where to go from here.
    enum Step: Hashable {
        /// Nil = every calendar on this iPhone.
        case calendars(CalendarAccount?)
        case typeIn
        /// With the picture it was read from, which goes when this step does.
        case check(TimetableImportResult, UIImage?)
    }

    var onClose: () -> Void

    @State private var step: Step?
    @State private var picked: PhotosPickerItem?
    @State private var reading = false
    @State private var problem: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Bring in your timetable")
                    .titleFont(size: 38, relativeTo: .largeTitle)
                    .padding(.horizontal, 4)
                    .accessibilityAddTraits(.isHeader)
                PhotosPicker(selection: $picked, matching: .images) {
                    ScreenshotCard(reading: reading)
                }
                .buttonStyle(.pressable)
                .disabled(reading)
                .accessibilityLabel(reading ? "Reading your screenshot" : "Use a screenshot, from your school’s site or anywhere else")
                VStack(spacing: 0) {
                    row("Google Calendar", "Pick which events are classes", "calendar") { step = .calendars(.google) }
                    row("Apple Calendar", "Already on this phone", "calendar") { step = .calendars(nil) }
                    row("Outlook", "For school accounts", "calendar") { step = .calendars(.outlook) }
                    row("Type them in", "One class at a time", "pencil") { step = .typeIn }
                }
                Text("Your screenshot and calendars are read on this phone and never uploaded. The names and times of the classes you save are shown to your Crews.")
                    .font(.figtree(.footnote))
                    .foregroundStyle(Theme.inkMute)
                    .padding(.horizontal, 4)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Theme.background)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close", action: onClose)
            }
        }
        .navigationDestination(item: $step) { step in
            switch step {
            case .calendars(let account):
                CalendarImportView(account: account, onDone: onClose).plainBack()
            case .typeIn:
                ClassEditorView(existing: nil, onSaved: onClose).plainBack()
            case .check(let result, let picture):
                ImportCheckView(result: result, picture: picture, onDone: onClose).plainBack()
            }
        }
        .onChange(of: picked) { _, item in
            guard let item else { return }
            Task { await read(item) }
        }
        .questions {
            $0.alert("No classes found", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("Type them in") { step = .typeIn }
                Button("OK", role: .cancel) {}
            } message: {
                Text(problem ?? "")
            }
        }
    }

    private func read(_ item: PhotosPickerItem) async {
        reading = true
        defer {
            reading = false
            picked = nil
        }
        guard let data = try? await item.loadTransferable(type: Data.self),
              let result = try? await ScreenshotReader.classes(in: data) else {
            fail("We couldn’t read that picture. Try another one.")
            return
        }
        // Counts only: what the timetable says stays out of the log.
        TrackingLog.write("timetable.screenshot", ["found": result.classes.count, "unplaced": result.unplaced.count])
        if result.classes.isEmpty && result.unplaced.isEmpty && result.leftOut.isEmpty {
            fail("Try a screenshot where the days and times are easy to read, or type your classes in.")
        } else {
            step = .check(result, await Task.detached { ScreenshotPicture.image(from: data) }.value)
        }
    }

    private func fail(_ text: String) {
        problem = text
        Haptics.warning()
    }

    private func row(_ title: String, _ detail: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Image(systemName: symbol)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .frame(width: 48, height: 48)
                    .background(Theme.raised, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(.figtree(size: 18, .semibold, relativeTo: .headline)).foregroundStyle(Theme.ink)
                    Text(detail).font(.figtree(size: 14, .medium, relativeTo: .footnote)).foregroundStyle(Theme.inkMute)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.inkMute)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 4)
            .frame(minHeight: 70)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
    }
}

/// The big apricot card with a little timetable on it.
private struct ScreenshotCard: View {
    var reading: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                Text(reading ? "Reading it…" : "Use a screenshot")
                    .titleFont(size: 28, relativeTo: .title)
                if reading {
                    ProgressView().tint(Theme.onAccent)
                } else {
                    Text("From your school’s site or anywhere else")
                        .font(.figtree(size: 16, relativeTo: .callout))
                }
            }
            .multilineTextAlignment(.leading)
            .foregroundStyle(Theme.onAccent)
            .frame(maxWidth: .infinity, alignment: .leading)
            if !typeSize.isAccessibilitySize {
                MiniTimetable()
                    .rotationEffect(.degrees(6))
                    .accessibilityHidden(true)
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity, minHeight: 214)
        .background(Theme.accent, in: RoundedRectangle(cornerRadius: 34, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
    }
}

/// The drawing on the card: a paper week with a few coloured blocks (sizes from `PickTime.html`). Paper is
/// the same in light and dark.
private struct MiniTimetable: View {
    private struct Block: Hashable {
        var top: CGFloat
        var hex: UInt32
    }

    private static let blue: UInt32 = 0xB9C8CE, apricot: UInt32 = 0xF2A27A, green: UInt32 = 0xC5CDA6, gold: UInt32 = 0xE3B567
    private static let columns: [[Block]] = [
        [Block(top: 8, hex: blue), Block(top: 50, hex: apricot), Block(top: 100, hex: green)],
        [Block(top: 50, hex: apricot), Block(top: 84, hex: gold)],
        [Block(top: 8, hex: blue), Block(top: 50, hex: apricot), Block(top: 100, hex: green)],
        [Block(top: 8, hex: blue), Block(top: 84, hex: gold)],
        [Block(top: 8, hex: blue), Block(top: 100, hex: green)],
    ]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Self.columns.indices, id: \.self) { i in
                ZStack(alignment: .top) {
                    RoundedRectangle(cornerRadius: 4).fill(Color(uiColor: UIColor(hex: 0xE5D9C6)))
                    ForEach(Self.columns[i], id: \.self) { block in
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color(uiColor: UIColor(hex: block.hex)))
                            .frame(height: 24)
                            .offset(y: block.top)
                    }
                }
            }
        }
        .padding(12)
        .frame(width: 128, height: 168)
        .background(Theme.Bet.paper, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

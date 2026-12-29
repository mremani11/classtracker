import SwiftUI
import ClassDomain
import ClassSync

/// "Were you there?" for one class, opened from its notification: the same card as on Me, also once it's answered or
/// too late. A class that isn't in my week (a test class) shows its details instead.
struct ClassQuestionView: View {
    var occurrenceID: String
    /// Instead of my own class (tests).
    var example: CalendarClass?

    @Environment(\.dismiss) private var dismiss
    @State private var cancelling: Cancelling?
    @State private var viewing: PhotoViewerRequest?
    /// The app may have only just started: my classes come a moment later.
    @State private var waited = false

    private struct Cancelling: Identifiable {
        var request: CancellationRequest
        var id: String { request.sessionID }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let item = example ?? Self.find(occurrenceID, now: .now), isKnown(item) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            Text("\(item.label) · \(item.start.formatted(.dateTime.weekday(.wide).day().month(.wide))), \(CrewCopy.time(item.start)) – \(CrewCopy.time(item.end))")
                                .font(.figtree(.callout))
                                .foregroundStyle(Theme.inkMute)
                                .padding(.horizontal, 4)
                            ClassCard(item: item, now: .now, close: { dismiss() },
                                      openPhotos: { viewing = PhotoViewerRequest(classes: [item]) },
                                      tellCrews: { cancelling = Cancelling(request: $0) })
                        }
                        .padding(16)
                    }
                } else if !waited, AppDataModel.shared.session(id: occurrenceID) == nil {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    SessionDetailView(sessionID: occurrenceID)
                }
            }
            .background(Theme.background)
            .navigationTitle("Class")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .background {
            Color.clear.sheet(item: $cancelling) { PostCancellationView(request: $0.request) }
        }
        .showsFeedback()
        .fullScreenCover(item: $viewing) { PhotoViewer(request: $0) }
        .task {
            try? await Task.sleep(for: .seconds(3))
            waited = true
        }
    }

    /// Its result is in, or it isn't going to be: not something that changes a moment later.
    private func isKnown(_ item: CalendarClass) -> Bool {
        item.mark == .unsure || waited || example != nil || AppDataModel.shared.session(id: item.id) != nil
    }

    /// My class with this id as my calendar has it now.
    private static func find(_ id: String, now: Date) -> CalendarClass? {
        guard let day = ClassOccurrence.day(ofID: id), let next = Calendar.current.date(byAdding: .day, value: 1, to: day) else { return nil }
        return MeCalendar.classes(in: DateInterval(start: day, end: next), now: now).first { $0.id == id }
    }
}

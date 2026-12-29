import SwiftUI

/// Debug settings: how many made-up Crews, and which state of Home and Me to show, so every designed
/// state can be looked at on any day.
struct FakeDataOptionsSection: View {
    @AppStorage(DataFlags.fakeCrewCountKey) private var crewCount = 2
    @AppStorage(FakePreview.homeKey) private var homeState = FakePreview.Home.automatic.rawValue
    @AppStorage(FakePreview.unsureKey) private var unsureClass = false
    @AppStorage(FakePreview.unansweredKey) private var unanswered = false
    @AppStorage(FakePreview.oldClassKey) private var oldClass = false
    @AppStorage(FakePreview.whitePhotosKey) private var whitePhotos = false
    @AppStorage(FakePreview.semesterOverKey) private var semesterOver = false
    @AppStorage(FakePreview.friendAwayKey) private var friendAway = false

    var body: some View {
        Section {
            Picker("Fake Crews", selection: $crewCount) {
                Text("2").tag(2)
                Text("10").tag(10)
            }
            .onChange(of: crewCount) { _, _ in AppDataModel.shared.reload() }
            Picker("Top of Home", selection: $homeState) {
                ForEach(FakePreview.Home.allCases) { Text($0.title).tag($0.rawValue) }
            }
            .onChange(of: homeState) { _, _ in AppDataModel.shared.reload() }
            Toggle("Ask “Were you there?”", isOn: $unsureClass)
                .onChange(of: unsureClass) { _, _ in AppDataModel.shared.reload() }
            Toggle("My older misses had no photo or answer", isOn: $unanswered)
                .onChange(of: unanswered) { _, _ in AppDataModel.shared.reload() }
            Toggle("A class from before my timetable", isOn: $oldClass)
                .onChange(of: oldClass) { _, _ in AppDataModel.shared.reload() }
            Toggle("The semester is over (yearbook on Me)", isOn: $semesterOver)
                .onChange(of: semesterOver) { _, _ in AppDataModel.shared.reload() }
            Toggle("Casey’s app hasn’t run for 35 days", isOn: $friendAway)
                .onChange(of: friendAway) { _, _ in SocialModel.shared.restartFakeCrews() }
            Toggle("Only bright white photos", isOn: $whitePhotos)
                .onChange(of: whitePhotos) { _, _ in AppDataModel.shared.reload() }
            Button("Make all photos new again") { SeenPhotosStore.shared.forgetAll() }
        } header: {
            Text("Look at every state (fake data only)")
        }
        .cardRows()
        Section {
            Button("Jo posts right now, in both Crews") { Task { await FakeMoments.photoInBothCrews() } }
            Button("Sam adds a note and changes a class") { Task { await FakeMoments.noteAndChange() } }
            Button("Jordan says a class was cancelled") { Task { await FakeMoments.undoubtedCancellation() } }
            Button("The second Crew can’t be reached (again: it can)") { FakeMoments.secondCrewUnreachable() }
            Button("Everyone else leaves the second Crew") { Task { await FakeMoments.aloneInSecondCrew() } }
            Button("Start the fake Crews over") { SocialModel.shared.restartFakeCrews() }
        } header: {
            Text("Make something happen (fake data only)")
        }
        .cardRows()
    }
}

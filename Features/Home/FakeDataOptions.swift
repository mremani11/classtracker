import SwiftUI

/// Debug settings: how many made-up Crews, and which state of Home and Me to show, so every designed
/// state can be looked at on any day.
struct FakeDataOptionsSection: View {
    @AppStorage(DataFlags.fakeCrewCountKey) private var crewCount = 2
    @AppStorage(FakePreview.homeKey) private var homeState = FakePreview.Home.automatic.rawValue
    @AppStorage(FakePreview.unsureKey) private var unsureClass = false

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
            Button("Make all photos new again") { SeenPhotosStore.shared.forgetAll() }
        } header: {
            Text("Look at every state (fake data only)")
        }
        .cardRows()
    }
}

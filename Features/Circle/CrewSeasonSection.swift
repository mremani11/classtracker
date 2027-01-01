import SwiftUI
import SwiftData
import ClassDomain

/// "Season" on the Crew's page: its name, or that a change waits for my OK. Without a Crew it's the one saved on this
/// phone. Opens `SeasonEditorView`.
struct CrewSeasonSection: View {
    private var social: SocialModel { SocialModel.shared }

    var body: some View {
        if isShown {
            Section {
                NavigationLink { SeasonEditorView().plainBack() } label: { LabeledContent("Season", value: value) }
                    .accessibilityIdentifier("settings.season")
            }
            .cardRows()
        }
    }

    /// The Crew's season, else the one saved on this phone.
    private var name: String? {
        let model = AppDataModel.shared
        return model.seasonIsGroupSetting ? social.settings(at: .now)?.season?.name : model.savedSeason?.name
    }

    private var value: String {
        if SeasonChange.waitsForMe(social.snapshot, now: .now) { return "Waiting for your OK" }
        // Still loading: "Not set" could be a lie.
        guard social.hasNoCrew || social.snapshot?.loaded.contains(.bet) == true else { return "" }
        return name ?? "Not set"
    }

    /// A season is a stretch of classes: nothing to set before there are any.
    private var isShown: Bool {
        Unlocks.season(classCount: classCount, hasSeason: name != nil, hasResults: !AppDataModel.shared.mySessions.isEmpty,
                       hasChange: SeasonChange.isOpenOrComing(social.snapshot, now: .now))
    }

    /// Nil: the timetable can't be opened.
    private var classCount: Int? {
        let classes = try? TimetableStore.container?.mainContext.fetch(FetchDescriptor<TimetableClass>())
        return classes?.filter { $0.archivedAt == nil }.count
    }
}

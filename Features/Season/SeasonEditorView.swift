import SwiftUI
import ClassDomain

/// Set, change or remove the scoring season: a name and a date range. Reachable from Home
/// ("Set a season" / "Edit season"), the Agreement screen and the Settings tab.
///
/// One source of truth: in a circle the season is a circle setting, so Save sends a proposal
/// (everyone accepts, it applies from the next Monday). With no circle it is saved on this phone
/// (`SeasonStore`).
struct SeasonEditorView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var firstDay = Date.now
    @State private var lastDay = Calendar.current.date(byAdding: .month, value: 4, to: .now) ?? .now
    @State private var existing: Season?
    @State private var didLoad = false
    @State private var error: String?
    @State private var sending = false

    private var calendar: Calendar { .current }
    private var social: SocialModel { SocialModel.shared }
    /// In a circle: proposals, not local saves.
    private var proposes: Bool { social.inGroup }

    private var draft: Season? {
        SeasonStore.season(id: existing?.id ?? UUID().uuidString, name: name,
                           firstDay: firstDay, lastDay: lastDay, calendar: calendar)
    }

    var body: some View {
        Form {
            Section {
                TextField("Name (e.g. Second semester)", text: $name)
                DatePicker("First day", selection: $firstDay, displayedComponents: .date)
                DatePicker("Last day", selection: $lastDay, displayedComponents: .date)
            } footer: {
                Text("The season has its own leaderboard and title. Only classes between the first and last day (both included) count. Weekly and monthly winners are separate.")
            }
            .cardRows()

            if draft == nil {
                Section { Text("The last day must be after the first day.").foregroundStyle(Theme.accentLine) }
                .cardRows()
            }

            if existing != nil {
                Section {
                    Button(proposes ? "Propose no season" : "Remove season", role: .destructive) { remove() }
                }
                .cardRows()
            }

            Section {
                if proposes {
                    Label("This is a circle setting. Saving sends a proposal: it applies only when everyone in \(social.circleName ?? "your circle") accepts, from the Monday after.",
                          systemImage: "person.3.fill")
                        .font(.figtree(.footnote))
                        .foregroundStyle(Theme.inkMute)
                } else {
                    Text("No circle yet, so the season is saved on this phone only. Once you're in a circle, the season becomes a circle setting everyone agrees on, like the Agreement.")
                        .font(.figtree(.footnote))
                        .foregroundStyle(Theme.inkMute)
                }
                InlineError(message: error)
            }
            .cardRows()
        }
        .themedList()
        .navigationTitle(proposes ? "Propose a season" : (existing == nil ? "Set a season" : "Edit season"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(proposes ? "Propose" : "Save") { save() }.disabled(draft == nil || sending)
            }
        }
        .onAppear(perform: load)
    }

    private func load() {
        guard !didLoad else { return }
        didLoad = true
        let current = proposes ? social.settings(at: .now)?.season : SeasonStore.shared.get()
        guard let current else { return }
        existing = current
        name = current.name
        firstDay = current.start
        lastDay = SeasonStore.lastDay(of: current, calendar: calendar)
    }

    private func save() {
        guard let season = draft else { return }
        if proposes {
            propose(season)
            return
        }
        guard SeasonStore.shared.set(season) else { return }
        TrackingLog.write("season.set", ["name": season.name])
        AppDataModel.shared.reload()
        dismiss()
    }

    private func remove() {
        if proposes {
            propose(nil)
            return
        }
        SeasonStore.shared.clear()
        AppDataModel.shared.reload()
        dismiss()
    }

    private func propose(_ season: Season?) {
        sending = true
        Task {
            let message = await social.proposeSeason(season)
            sending = false
            if let message {
                error = message
                Haptics.warning()
            } else {
                TrackingLog.write("season.proposed", ["name": season?.name ?? "none"])
                Haptics.success()
                dismiss()
            }
        }
    }
}

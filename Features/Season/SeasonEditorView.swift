import SwiftUI
import ClassDomain
import ClassSync

/// Set, change or remove the scoring season: a name and a date range. This page, from "Your Crews", is its only place:
/// what runs now, what comes on Monday, a change that waits for an answer, and the form for a new one. The Board
/// (a change that waits for my OK) and Home ("New season") open it too.
///
/// One source of truth: in a circle the season is a circle setting, so Save sends a proposal
/// (everyone accepts, it applies from the next Monday). With no circle it is saved on this phone
/// (`SeasonStore`).
struct SeasonEditorView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var form = SeasonForm()
    @State private var error: String?
    @State private var sending = false

    private var calendar: Calendar { .current }
    private var social: SocialModel { SocialModel.shared }
    private var existing: Season? { form.existing }
    /// In a circle: proposals, not local saves. Also while it's still loading: that isn't "no Crew".
    private var proposes: Bool { !social.hasNoCrew }

    private var draft: Season? {
        SeasonStore.season(id: existing?.id ?? UUID().uuidString, name: form.fields.name,
                           firstDay: form.fields.firstDay, lastDay: form.fields.lastDay, calendar: calendar)
    }

    var body: some View {
        Form {
            if proposes { crewSections(now: .now) }

            Section {
                TextField("Name (e.g. Second semester)", text: $form.fields.name)
                DatePicker("First day", selection: $form.fields.firstDay, displayedComponents: .date)
                DatePicker("Last day", selection: $form.fields.lastDay, displayedComponents: .date)
            } header: {
                Text(proposes ? "Propose a season" : "Season")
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
                        .disabled(sending || !isLoaded)
                }
                .cardRows()
            }

            Section {
                if proposes {
                    Label("This is a Crew setting. Saving sends a proposal: it applies only when everyone in \(social.circleName ?? "your Crew") accepts, from the Monday after.",
                          systemImage: "person.3.fill")
                        .font(.figtree(.footnote))
                        .foregroundStyle(Theme.inkMute)
                } else {
                    Text("No Crew yet, so the season is saved on this phone only. Once you're in a Crew, the season becomes a Crew setting everyone agrees on, like the bet.")
                        .font(.figtree(.footnote))
                        .foregroundStyle(Theme.inkMute)
                }
                InlineError(message: error)
            }
            .cardRows()
        }
        .themedList()
        .navigationTitle("Season")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(proposes ? "Propose" : "Save") { save() }.disabled(draft == nil || sending || !isLoaded)
            }
        }
        // It can be opened before the Crew's settings are here, and the Crew can be changed on the page.
        .onChange(of: Shown(crewID: proposes ? social.selectedCrewID : nil, isLoaded: isLoaded), initial: true) { old, new in
            if old.crewID != new.crewID {
                form.show(nil)
                error = nil
            }
            if new.isLoaded { form.show(proposes ? social.settings(at: .now)?.season : SeasonStore.shared.get()) }
        }
    }

    private struct Shown: Equatable {
        var crewID: String?
        var isLoaded: Bool
    }

    /// What this phone knows of the Crew includes its settings: until then "no season" could be a lie.
    private var isLoaded: Bool {
        guard proposes else { return true }
        return social.snapshot.map { $0.group.id == social.selectedCrewID && $0.loaded.contains(.bet) } ?? false
    }

    // MARK: The Crew's

    /// The Crew, its season, and the changes to it.
    @ViewBuilder
    private func crewSections(now: Date) -> some View {
        let settings = isLoaded ? social.settings(at: now) : nil
        Section {
            if social.crewChoices.count > 1 {
                Picker("Crew", selection: Binding(get: { social.selectedCrewID ?? "" }, set: { social.selectCrew($0) })) {
                    ForEach(social.crewChoices) { Text($0.groupName).tag($0.groupID) }
                }
            }
            if let settings {
                VStack(alignment: .leading, spacing: 4) {
                    Text(settings.season?.name ?? "No season").font(.figtree(.headline)).foregroundStyle(Theme.ink)
                    Text(settings.season.map { AgreementCopy.seasonText($0) } ?? "Set one to start the weeks at 1 with a new semester.")
                        .font(.figtree(.subheadline))
                        .foregroundStyle(Theme.inkMute)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("season.now")
                ForEach(settings.upcoming.filter { $0.subject == .season }) { proposal in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("From \(proposal.effectiveFrom.map(AgreementCopy.day) ?? "Monday")").font(.figtree(.headline)).foregroundStyle(Theme.ink)
                        Text(ProposalCard.seasonText(proposal)).font(.figtree(.subheadline)).foregroundStyle(Theme.inkMute)
                    }
                    .accessibilityElement(children: .combine)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        } header: {
            Text("Now")
        }
        .cardRows()
        let open = settings?.open.filter { $0.subject == .season } ?? []
        if !open.isEmpty {
            Section("Waiting for an answer") {
                ForEach(open) { ProposalCard(proposal: $0, now: now, isOnDesk: false) }
            }
            .cardRows()
        }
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
                Feedback.shared.done("Proposed to your crew")
                dismiss()
            }
        }
    }
}

/// What is in the form. A season that comes in later (its Crew was still loading, or another Crew was picked) fills it
/// in only while nothing was typed.
struct SeasonForm: Equatable {
    struct Fields: Equatable {
        var name = ""
        var firstDay = Date.now
        var lastDay = Calendar.current.date(byAdding: .month, value: 4, to: .now) ?? .now
    }

    var fields: Fields
    /// The season that runs now.
    private(set) var existing: Season?
    private var filledIn: Fields

    init() {
        let empty = Fields()
        fields = empty
        filledIn = empty
    }

    mutating func show(_ season: Season?, calendar: Calendar = .current) {
        existing = season
        guard fields == filledIn else { return }   // typed: it stays
        fields = season.map {
            Fields(name: $0.name, firstDay: $0.start, lastDay: SeasonStore.lastDay(of: $0, calendar: calendar))
        } ?? Fields()
        filledIn = fields
    }
}

/// A change to the Crew's season that isn't running yet.
@MainActor
enum SeasonChange {
    /// Someone suggested one and I haven't answered.
    static func waitsForMe(_ snapshot: GroupSnapshot?, now: Date) -> Bool {
        guard let snapshot, snapshot.loaded.contains(.bet) else { return false }
        return snapshot.isWaiting(.season, for: CrewScreens.myID, at: now)
    }

    static func isOpenOrComing(_ snapshot: GroupSnapshot?, now: Date) -> Bool {
        guard let snapshot, snapshot.loaded.contains(.bet) else { return false }
        let settings = snapshot.settings(at: now)
        return (settings.open + settings.upcoming).contains { $0.subject == .season }
    }
}

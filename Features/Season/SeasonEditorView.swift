import SwiftUI
import ClassDomain

/// Set, change or remove the scoring season: a name and a date range. Reachable from Home
/// ("Set a season" / "Edit season") and from the Settings tab. Saved locally (`SeasonStore`).
struct SeasonEditorView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var firstDay = Date.now
    @State private var lastDay = Calendar.current.date(byAdding: .month, value: 4, to: .now) ?? .now
    @State private var existing: Season?
    @State private var didLoad = false

    private var calendar: Calendar { .current }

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

            if draft == nil {
                Section { Text("The last day must be after the first day.").foregroundStyle(.orange) }
            }

            if existing != nil {
                Section {
                    Button("Remove season", role: .destructive) {
                        SeasonStore.shared.clear()
                        AppDataModel.shared.reload()
                        dismiss()
                    }
                }
            }

            Section {
                Text("For now the season is saved on this phone only. Later it becomes a circle setting everyone agrees on, like the Agreement.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle(existing == nil ? "Set a season" : "Edit season")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { save() }.disabled(draft == nil)
            }
        }
        .onAppear(perform: load)
    }

    private func load() {
        guard !didLoad else { return }
        didLoad = true
        guard let saved = SeasonStore.shared.get() else { return }
        existing = saved
        name = saved.name
        firstDay = saved.start
        lastDay = SeasonStore.lastDay(of: saved, calendar: calendar)
    }

    private func save() {
        guard let season = draft, SeasonStore.shared.set(season) else { return }
        TrackingLog.write("season.set", ["name": season.name])
        AppDataModel.shared.reload()
        dismiss()
    }
}

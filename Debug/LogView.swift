import SwiftUI

/// One parsed line of the JSON-lines tracking log.
struct LogLine: Identifiable {
    let id: Int
    let event: String
    let time: String
    let fields: String

    /// Parses the log text; newest line first. Unparseable lines are shown raw.
    static func parse(_ text: String, limit: Int = 2_000) -> [LogLine] {
        let rawLines = text.split(separator: "\n", omittingEmptySubsequences: true)
        var result: [LogLine] = []
        result.reserveCapacity(min(rawLines.count, limit))
        for (index, raw) in rawLines.enumerated().reversed() {
            if result.count >= limit { break }
            let object = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [String: Any]
            guard let object else {
                result.append(LogLine(id: index, event: "unparsed", time: "", fields: String(raw)))
                continue
            }
            let event = object["event"] as? String ?? "?"
            let time = object["t"] as? String ?? ""
            let fields = object
                .filter { $0.key != "event" && $0.key != "t" }
                .sorted { $0.key < $1.key }
                .map { "\($0.key)=\(describe($0.value))" }
                .joined(separator: "  ")
            result.append(LogLine(id: index, event: event, time: time, fields: fields))
        }
        return result
    }

    private static func describe(_ value: Any) -> String {
        if let array = value as? [Any] { return "[" + array.map { describe($0) }.joined(separator: ",") + "]" }
        return "\(value)"
    }
}

/// Lists the diagnostics log newest first, shares the file, clears it.
struct LogView: View {
    @State private var lines: [LogLine] = []
    @State private var confirmClear = false

    var body: some View {
        List {
            if lines.isEmpty {
                Text("The log is empty.").foregroundStyle(Theme.inkMute)
                    .cardRows()
            }
            ForEach(lines) { line in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(line.event).font(.figtree(.subheadline, .bold))
                        Spacer()
                        Text(Self.shortTime(line.time)).font(.figtree(.caption)).foregroundStyle(Theme.inkMute)
                    }
                    if !line.fields.isEmpty {
                        Text(line.fields).font(.caption.monospaced()).foregroundStyle(Theme.inkMute)
                    }
                }
            }
            .cardRows()
        }
        .themedList()
        .navigationTitle("Tracking log (\(lines.count))")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                ShareLink(item: TrackingLog.exportURL()) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                Button(role: .destructive) { confirmClear = true } label: {
                    Label("Clear", systemImage: "trash")
                }
            }
        }
        // Not a confirmation dialog: on iOS 26 that's a bubble without its Cancel button.
        .questions {
            $0.alert("Clear the whole log?", isPresented: $confirmClear) {
                Button("Keep it", role: .cancel) {}
                Button("Clear log", role: .destructive) {
                    TrackingLog.clear()
                    TrackingLog.write("log.cleared")
                    reload()
                }
            }
        }
        .refreshable { reload() }
        .onAppear { reload() }
    }

    private func reload() {
        lines = LogLine.parse(TrackingLog.readAll())
    }

    /// "2026-12-20T14:03:07Z" shown in local time, e.g. "Dec 20 15:03:07".
    static func shortTime(_ iso: String) -> String {
        guard let date = ISO8601DateFormatter().date(from: iso) else { return iso }
        let f = DateFormatter()
        f.dateFormat = "MMM d HH:mm:ss"
        return f.string(from: date)
    }
}

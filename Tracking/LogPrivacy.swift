import Foundation

/// What the diagnostics log may say about location: whether tracking ran and what a class ended as, never a
/// place. The log can be shared, so nothing in it may tell where somebody was. Pure.
enum LogPrivacy {
    /// Never written, whatever the event: coordinates, and what only makes sense next to them.
    static let placeKeys: Set<String> = ["lat", "lon", "latitude", "longitude", "dist", "acc", "radius"]

    /// Events made from location. Gone from the log when location is turned off, and once when updating from
    /// a version that wrote coordinates and the names of places in them.
    static func isFromLocation(_ event: String) -> Bool {
        ["reading", "reading.ignored", "visit", "presence", "arrival", "leave", "final", "push_reading", "regions", "health", "location.fail"].contains(event)
            || ["region.", "continuous.", "clmonitor."].contains { event.hasPrefix($0) }
    }

    /// What location adds to lines about something else: what the camera heard from it, that a place woke the app, and
    /// that it was tracking when it was closed.
    static func locationFields(in event: String) -> Set<String> {
        if event.hasPrefix("camera.") { return ["location"] }
        switch event {
        case "launch": return ["reason"]   // written by earlier versions
        case "will_terminate": return ["tracking"]
        default: return []
        }
    }

    static func cleaned(_ fields: [String: Any]) -> [String: Any] {
        fields.filter { !placeKeys.contains($0.key) }
    }

    /// `log` without what came from location: whole lines, or a field of one. A line that can't be read goes too: nobody can tell what
    /// is in it.
    static func withoutLocation(_ log: Data) -> Data {
        var out = Data()
        for line in log.split(separator: 0x0A) {
            guard let entry = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any],
                  let event = entry["event"] as? String, !isFromLocation(event),
                  placeKeys.isDisjoint(with: entry.keys) else { continue }
            let fields = locationFields(in: event)
            if fields.isDisjoint(with: entry.keys) {
                out.append(contentsOf: line)
            } else {
                guard let rest = try? JSONSerialization.data(withJSONObject: entry.filter { !fields.contains($0.key) },
                                                             options: [.sortedKeys]) else { continue }
                out.append(rest)
            }
            out.append(0x0A)
        }
        return out
    }
}

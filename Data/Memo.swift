import Foundation

/// Remembers what was worked out from the same input, so a redraw doesn't do it again. A value is good
/// for the same `key` in the same time zone, from the time it was made until `until` (scores also change
/// by the clock, and a week starts at another moment where I travel to).
@MainActor
final class Memo<Key: Equatable, Value> {
    private var entries: [String: (key: Key, zone: TimeZone, from: Date, until: Date, value: Value)] = [:]
    /// How many values were worked out (for tests).
    private(set) var made = 0

    func value(_ slot: String, key: Key, zone: TimeZone = .current, now: Date, until: () -> Date, make: () -> Value) -> Value {
        if let e = entries[slot], e.from <= now, now < e.until, e.zone == zone, e.key == key {
            // The newest copy of an equal key: comparing it with itself next time costs nothing.
            entries[slot]?.key = key
            return e.value
        }
        let value = make()
        made += 1
        if entries.count > 80 { entries = [:] }   // people and Crews looked at; far fewer in practice
        entries[slot] = (key, zone, now, until(), value)
        return value
    }
}

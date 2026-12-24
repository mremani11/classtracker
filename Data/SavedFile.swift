import Foundation

/// A JSON file that can't be made again (a weekly page, a yearbook), as it is on disk right now. "Can't be
/// read" is never taken for "isn't there": that would let the next save replace it.
///
/// Dates in it are seconds since 1970.
enum SavedFile<Value: Decodable> {
    case missing
    case value(Value)
    /// It's there but can't be opened now: iOS can start the app before the phone is first unlocked.
    case locked
    /// It opens but makes no sense to this build.
    case damaged

    static func look(at url: URL) -> SavedFile<Value> {
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        guard let data = try? Data(contentsOf: url) else { return .locked }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let value = try? decoder.decode(Value.self, from: data) else { return .damaged }
        return .value(value)
    }

    var value: Value? {
        if case .value(let value) = self { return value }
        return nil
    }
}

enum SavedFiles {
    /// Copies a damaged file, and the picture that goes with it, to new names next to it:
    /// `2026-12-14-<id>.unreadable` and `.unreadable.jpg`. False: that didn't work, so leave the file alone.
    static func setAside(_ url: URL, picture: URL? = nil) -> Bool {
        let copy = url.deletingPathExtension().path + "-\(UUID().uuidString).unreadable"
        do {
            try FileManager.default.copyItem(atPath: url.path, toPath: copy)
            if let picture, FileManager.default.fileExists(atPath: picture.path) {
                try FileManager.default.copyItem(atPath: picture.path, toPath: copy + ".jpg")
            }
        } catch {
            TrackingLog.write("saved_file.set_aside_failed", ["file": url.lastPathComponent, "err": "\(error)"])
            return false
        }
        TrackingLog.write("saved_file.set_aside", ["file": url.lastPathComponent])
        return true
    }

    static func write(_ value: some Encodable, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(value).write(to: url, options: .atomic)
    }

    /// A Crew's id as a folder name.
    static func folderName(_ crewID: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        return crewID.addingPercentEncoding(withAllowedCharacters: allowed) ?? "crew"
    }
}

import Foundation
import Observation
import ClassDomain

/// Finished yearbooks, kept on this phone for good (only here: nothing is synced), so a book stays when
/// people leave the Crew, or I do. `YearbookCenter` makes them.
///
///     Application Support/Yearbooks/live/<Crew id>/2026-09-07.json   `Yearbook`, named by its semester
///
/// Like the weekly pages, one that can't be read is never replaced (`SavedFile`). My photos aren't in it: it
/// points at the ones in `PhotoStore`. Fake data's yearbook isn't saved at all.
@MainActor
@Observable
final class YearbookStore {
    static let shared = YearbookStore()

    /// Bumped on every write, so views that show books redraw.
    private(set) var revision = 0
    @ObservationIgnored private let directory: URL
    /// What's on disk, once all of it could be read.
    @ObservationIgnored private var known: [Yearbook]?

    init(directory: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Yearbooks/live", isDirectory: true)) {
        self.directory = directory
    }

    /// Every saved book, of every Crew, in no order (`Yearbooks.shelf`).
    var books: [Yearbook] {
        _ = revision
        if let known { return known }
        var found: [Yearbook] = [], isComplete = true
        for folder in contents(of: directory) {
            for file in contents(of: folder) where file.pathExtension == "json" {
                switch SavedFile<Yearbook>.look(at: file) {
                case .value(let book): found.append(book)
                case .locked: isComplete = false
                case .missing, .damaged: break
                }
            }
        }
        if isComplete { known = found }
        return found
    }

    private func contents(of folder: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
    }

    /// Saves a book, replacing the one of the same Crew and semester (`Yearbooks.keep` decides that before).
    /// False: that one is there and can't be read, or writing failed.
    @discardableResult
    func save(_ book: Yearbook) -> Bool {
        let folder = directory.appendingPathComponent(SavedFiles.folderName(book.crewID), isDirectory: true)
        let url = folder.appendingPathComponent(book.semesterID + ".json")
        switch SavedFile<Yearbook>.look(at: url) {
        case .missing: break
        case .value(let saved): if saved == book { return true }
        case .locked: return false
        case .damaged: guard SavedFiles.setAside(url) else { return false }
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try SavedFiles.write(book, to: url)
        } catch {
            TrackingLog.write("yearbook.save_failed", ["semester": book.semesterID, "err": "\(error)"])
            return false
        }
        known = nil
        revision += 1
        TrackingLog.write("yearbook.saved", ["semester": book.semesterID, "people": book.people.count])
        return true
    }
}

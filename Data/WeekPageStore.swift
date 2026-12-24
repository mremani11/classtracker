import Foundation
import Observation
import ClassDomain

/// The weekly pages of my Crews, kept on this phone for good (only here: nothing is synced). The
/// feed they were made from is wiped every week, so `RecapCenter` saves each page as its week ends and
/// the yearbook (stage 10) is built from these.
///
/// On disk, in Application Support (not the App Group, which a re-signed build can lose):
///
///     WeekPages/<live or fake>/<Crew id>/2026-12-14.json   the page (`WeekPage`)
///     WeekPages/<live or fake>/<Crew id>/2026-12-14.jpg    its photo of the week, when there is one
///
/// Dates in the JSON are seconds since 1970. Fake data has its own folder, so it never gets into the
/// real yearbook. A page that can't be read is never replaced: it's left alone while it can't be opened, and a
/// damaged one is copied to `…-<id>.unreadable` before a new one takes its name. Changing where or how these
/// are stored loses people's pages: only add to it.
@MainActor
@Observable
final class WeekPageStore {
    static let shared = WeekPageStore()

    /// Bumped on every write, so views that list pages redraw.
    private(set) var revision = 0
    @ObservationIgnored private let directory: URL

    init(directory: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("WeekPages", isDirectory: true)) {
        self.directory = directory
    }

    // MARK: Reading

    /// A Crew's saved pages, oldest week first. A file that can't be read is skipped, never deleted.
    func pages(crewID: String, fake: Bool = false) -> [WeekPage] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder(crewID, fake: fake), includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { SavedFile<WeekPage>.look(at: $0).value }
            .sorted { $0.weekID < $1.weekID }
    }

    func page(crewID: String, weekID: String, fake: Bool = false) -> WeekPage? {
        SavedFile<WeekPage>.look(at: pageURL(crewID, weekID, fake: fake)).value
    }

    /// The photo of the week as saved with this page: a JPEG.
    func photoData(for page: WeekPage, fake: Bool = false) -> Data? {
        guard let photo = page.photo,
              self.page(crewID: page.crewID, weekID: page.weekID, fake: fake)?.photo?.photoID == photo.photoID else { return nil }
        return try? Data(contentsOf: photoURL(page.crewID, page.weekID, fake: fake))
    }

    /// True when the page has a photo of the week whose picture isn't on this phone yet.
    func needsPhoto(_ page: WeekPage, fake: Bool = false) -> Bool {
        page.photo != nil && !hasPicture(page, saved: self.page(crewID: page.crewID, weekID: page.weekID, fake: fake), fake: fake)
    }

    /// Only looks whether the file is there: this is asked with every snapshot.
    private func hasPicture(_ page: WeekPage, saved: WeekPage?, fake: Bool) -> Bool {
        guard let photo = page.photo, saved?.photo?.photoID == photo.photoID else { return false }
        return FileManager.default.fileExists(atPath: photoURL(page.crewID, page.weekID, fake: fake).path)
    }

    // MARK: Writing

    /// Saves a page, replacing the same week's. `photo`: the picture of its photo of the week, when just
    /// loaded. Without it the page keeps the photo whose picture is already here, even if another photo
    /// won since: the old one only goes when the new picture is saved, so there's always one to show.
    ///
    /// Whether a page may be replaced at all is decided before (`WeekPages.mayReplace`).
    ///
    /// False: nothing was saved, because the week's page is there and can't be read, or writing failed.
    @discardableResult
    func save(_ page: WeekPage, photo: Data? = nil, fake: Bool = false) -> Bool {
        var page = page
        let url = pageURL(page.crewID, page.weekID, fake: fake)
        let existing: WeekPage?
        switch SavedFile<WeekPage>.look(at: url) {
        case .missing:
            existing = nil
        case .value(let saved):
            existing = saved
        case .locked:
            TrackingLog.write("recap.page_unread", ["week": page.weekID])
            return false
        case .damaged:
            guard SavedFiles.setAside(url, picture: photoURL(page.crewID, page.weekID, fake: fake)) else { return false }
            existing = nil
        }
        if photo == nil, let existing, existing.photo?.photoID != page.photo?.photoID,
           hasPicture(existing, saved: existing, fake: fake) {
            page.photo = existing.photo
        }
        guard existing != page || photo != nil else { return true }
        do {
            try FileManager.default.createDirectory(at: folder(page.crewID, fake: fake), withIntermediateDirectories: true)
            if let photo { try photo.write(to: photoURL(page.crewID, page.weekID, fake: fake), options: .atomic) }
            try SavedFiles.write(page, to: url)
            revision += 1
            TrackingLog.write("recap.page_saved", ["week": page.weekID, "photo": photo?.count ?? 0])
            return true
        } catch {
            TrackingLog.write("recap.page_save_failed", ["week": page.weekID, "err": "\(error)"])
            return false
        }
    }

    // MARK: Files

    private func folder(_ crewID: String, fake: Bool) -> URL {
        directory.appendingPathComponent(fake ? "fake" : "live", isDirectory: true)
            .appendingPathComponent(SavedFiles.folderName(crewID), isDirectory: true)
    }

    private func pageURL(_ crewID: String, _ weekID: String, fake: Bool) -> URL {
        folder(crewID, fake: fake).appendingPathComponent(weekID + ".json")
    }

    private func photoURL(_ crewID: String, _ weekID: String, fake: Bool) -> URL {
        folder(crewID, fake: fake).appendingPathComponent(weekID + ".jpg")
    }
}

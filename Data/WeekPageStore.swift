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
/// real yearbook. Changing where or how these are stored loses people's pages: only add to it.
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
            .compactMap(Self.read)
            .sorted { $0.weekID < $1.weekID }
    }

    func page(crewID: String, weekID: String, fake: Bool = false) -> WeekPage? {
        Self.read(pageURL(crewID, weekID, fake: fake))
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
    func save(_ page: WeekPage, photo: Data? = nil, fake: Bool = false) {
        var page = page
        let existing = self.page(crewID: page.crewID, weekID: page.weekID, fake: fake)
        if photo == nil, let existing, existing.photo?.photoID != page.photo?.photoID,
           hasPicture(existing, saved: existing, fake: fake) {
            page.photo = existing.photo
        }
        guard existing != page || photo != nil else { return }
        do {
            try FileManager.default.createDirectory(at: folder(page.crewID, fake: fake), withIntermediateDirectories: true)
            if let photo { try photo.write(to: photoURL(page.crewID, page.weekID, fake: fake), options: .atomic) }
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .secondsSince1970
            encoder.outputFormatting = [.sortedKeys]
            try encoder.encode(page).write(to: pageURL(page.crewID, page.weekID, fake: fake), options: .atomic)
            revision += 1
            TrackingLog.write("recap.page_saved", ["week": page.weekID, "photo": photo?.count ?? 0])
        } catch {
            TrackingLog.write("recap.page_save_failed", ["week": page.weekID, "err": "\(error)"])
        }
    }

    private static func read(_ url: URL) -> WeekPage? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try? decoder.decode(WeekPage.self, from: data)
    }

    // MARK: Files

    private func folder(_ crewID: String, fake: Bool) -> URL {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        let name = crewID.addingPercentEncoding(withAllowedCharacters: allowed) ?? "crew"
        return directory.appendingPathComponent(fake ? "fake" : "live", isDirectory: true)
            .appendingPathComponent(name, isDirectory: true)
    }

    private func pageURL(_ crewID: String, _ weekID: String, fake: Bool) -> URL {
        folder(crewID, fake: fake).appendingPathComponent(weekID + ".json")
    }

    private func photoURL(_ crewID: String, _ weekID: String, fake: Bool) -> URL {
        folder(crewID, fake: fake).appendingPathComponent(weekID + ".jpg")
    }
}

import Foundation
import UIKit
import UserNotifications
import ClassDomain
import ClassSync

/// One in-app camera photo. Every photo stays in the private archive forever.
struct PhotoRecord: Codable, Hashable, Identifiable {
    var id: String
    /// The class session it was taken in (`ClassOccurrence.id`, same key as `VisitRecord`).
    var occurrenceID: String
    /// `ClassMeeting.id`.
    var classID: String
    var className: String
    var takenAt: Date
    var pinned: Bool = false
    var pinnedAt: Date?
    var archiveBytes: Int
    var shareBytes: Int
    /// Set once the share variant was posted to a Crew (`SyncService.publishPhoto`'s id; with
    /// several Crews, the first post's). Only shared photos can show on a Crew profile when pinned.
    var sharedPhotoID: String?
    /// Crew (group id) → the photo's id in that Crew, for every Crew it was posted to (empty: none
    /// yet). Nil only on photos taken before several Crews: those belong to the one circle of the
    /// time (`CircleStore.legacyGroupID`), see `CrewPhotoSharing`.
    var sharedCrewPhotoIDs: [String: String]?
    /// The optional selfie taken with the photo (stage 5): its JPEG's size, kept next to the photo
    /// as `<id>-selfie.jpg`. Nil = no selfie (and on every photo taken before stage 5).
    var selfieBytes: Int?

    /// What `SyncService.publishPhoto` takes, for the friends week.
    var syncMetadata: PhotoMetadata { PhotoMetadata(sessionID: occurrenceID, classID: classID, takenAt: takenAt) }
}

/// Everything persisted besides the JPEG files.
struct PhotoLibrary: Codable {
    var photos: [PhotoRecord] = []
    var pinEvents: [PinEvent] = []
}

/// The photo archive: JPEG files plus one small JSON index in app storage
/// (`AppGroup.containerURL/Photos/`, which falls back to app-local storage under SideStore).
///
/// Why JSON and not SwiftData: the index is a few hundred small rows, always read whole, written
/// rarely; it follows the same pattern as `VisitStore`, needs no model container shared with the
/// data layer being built in parallel, and has no schema migration to get wrong without a debugger.
/// It can move into SwiftData later without changing this API.
@MainActor
final class PhotoStore: ObservableObject {
    static let shared = PhotoStore()

    enum Variant { case archive, share }

    enum StoreError: Error { case writeFailed }

    @Published private(set) var library: PhotoLibrary
    let directory: URL
    private var indexURL: URL { directory.appendingPathComponent("photos.json") }
    private let write: (Data, URL) throws -> Void
    /// The list is on disk but couldn't be read (`recoverIndex`). Until it was, nothing may replace it.
    private var isIndexUnread = false
    /// When a list that made no sense was last set aside.
    private var indexSetAside: Date?
    /// Photos that are only in memory: writing the list failed.
    private var unsaved: Set<String> = []

    /// `write`: replaceable for tests.
    init(directory: URL = AppGroup.containerURL.appendingPathComponent("Photos", isDirectory: true),
         write: @escaping (Data, URL) throws -> Void = { try $0.write(to: $1, options: .atomic) }) {
        self.directory = directory
        self.write = write
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let index = directory.appendingPathComponent("photos.json")
        if let data = try? Data(contentsOf: index),
           let decoded = try? JSONDecoder().decode(PhotoLibrary.self, from: data) {
            library = decoded
        } else {
            library = PhotoLibrary()
            isIndexUnread = FileManager.default.fileExists(atPath: index.path)
            if isIndexUnread { TrackingLog.write("photo.index_unread") }
        }
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        indexSetAside = files.filter { $0.lastPathComponent.hasPrefix(Self.setAsidePrefix) }
            .compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }.max()
    }

    /// Tries again to read a list that couldn't be read when the app started: iOS can start the app in the
    /// background after a restart, before the phone is first unlocked, and files can't be opened then.
    /// Without this the next photo would replace the whole list with just itself.
    ///
    /// A list that opens but makes no sense is kept next to the new one (`photos-unreadable-….json`).
    /// Runs before every change and when the app comes to the front; free when all is well.
    func recoverIndex() {
        guard isIndexUnread else { return }
        guard FileManager.default.fileExists(atPath: indexURL.path) else {
            isIndexUnread = false   // gone meanwhile: nothing left to protect
            return
        }
        guard let data = try? Data(contentsOf: indexURL) else { return }
        if let decoded = try? JSONDecoder().decode(PhotoLibrary.self, from: data) {
            // Photos taken since are only in memory: their save was refused.
            let known = Set(decoded.photos.map(\.id))
            let since = library.photos.filter { !known.contains($0.id) }
            library = decoded
            library.photos += since
        } else {
            let copy = directory.appendingPathComponent("\(Self.setAsidePrefix)\(UUID().uuidString).json")
            guard (try? data.write(to: copy, options: .atomic)) != nil else { return }
            indexSetAside = .now
            TrackingLog.write("photo.index_set_aside", ["file": copy.lastPathComponent, "bytes": data.count])
        }
        isIndexUnread = false
    }

    // MARK: Reading

    /// False: there are photos, and the list of them can't be read yet.
    var canReadList: Bool { !isIndexUnread }

    /// Photos from before then may be missing from the list (`LostResults`). Nil: none are.
    func listLostUntil(now: Date) -> Date? { isIndexUnread ? now : indexSetAside }

    private static let setAsidePrefix = "photos-unreadable-"

    /// The private archive, newest first.
    var photos: [PhotoRecord] { library.photos.sorted { $0.takenAt > $1.takenAt } }

    /// What the profile shows: pinned photos only, most recently pinned first.
    var pinnedPhotos: [PhotoRecord] {
        library.photos.filter(\.pinned).sorted { ($0.pinnedAt ?? $0.takenAt) > ($1.pinnedAt ?? $1.takenAt) }
    }

    func record(id: String) -> PhotoRecord? { library.photos.first { $0.id == id } }

    /// Photos taken during one class session (e.g. evidence on the session detail screen).
    func photos(forOccurrence occurrenceID: String) -> [PhotoRecord] {
        library.photos.filter { $0.occurrenceID == occurrenceID }.sorted { $0.takenAt < $1.takenAt }
    }

    /// The classes with a photo that is really on disk: after "Couldn't save the photo" there is still one to take.
    var savedOccurrenceIDs: Set<String> {
        Set(library.photos.filter { !unsaved.contains($0.id) }.map(\.occurrenceID))
    }

    func hasPhoto(occurrenceID: String) -> Bool { library.photos.contains { $0.occurrenceID == occurrenceID } }

    func fileURL(for record: PhotoRecord, variant: Variant) -> URL {
        directory.appendingPathComponent(variant == .archive ? "\(record.id).jpg" : "\(record.id)-share.jpg")
    }

    func data(for record: PhotoRecord, variant: Variant) -> Data? {
        try? Data(contentsOf: fileURL(for: record, variant: variant))
    }

    /// Where a photo's selfie is kept (stage 5). The file exists only when `selfieBytes` is set.
    func selfieURL(for record: PhotoRecord) -> URL {
        directory.appendingPathComponent("\(record.id)-selfie.jpg")
    }

    /// The selfie's JPEG (what `SyncService.publishPhoto(_:selfie:metadata:)` sends), or nil.
    func selfieData(for record: PhotoRecord) -> Data? {
        guard record.selfieBytes != nil else { return nil }
        return try? Data(contentsOf: selfieURL(for: record))
    }

    func image(for record: PhotoRecord) -> UIImage? {
        data(for: record, variant: .archive).flatMap(UIImage.init(data:))
    }

    // MARK: Writing

    /// Saves both JPEGs and the metadata. Called by the camera after the gate let it capture.
    /// `selfie`: the optional small front-camera JPEG (stage 5), at most `PhotoBudget.maxSelfieBytes`
    /// (an empty or larger one is not kept); it is stored and shared next to the photo.
    @discardableResult
    func add(_ photo: ProcessedPhoto, occurrence: ClassOccurrence, takenAt: Date = .now,
             selfie: Data? = nil) throws -> PhotoRecord {
        recoverIndex()
        let keptSelfie = selfie.flatMap { $0.isEmpty || $0.count > PhotoBudget.maxSelfieBytes ? nil : $0 }
        let record = PhotoRecord(id: UUID().uuidString, occurrenceID: occurrence.id, classID: occurrence.meeting.id,
                                 className: occurrence.meeting.className, takenAt: takenAt,
                                 archiveBytes: photo.archive.count, shareBytes: photo.share.count,
                                 sharedCrewPhotoIDs: [:], selfieBytes: keptSelfie?.count)
        do {
            try write(photo.archive, fileURL(for: record, variant: .archive))
            try write(photo.share, fileURL(for: record, variant: .share))
            if let keptSelfie { try write(keptSelfie, selfieURL(for: record)) }
        } catch {
            // Nothing refers to the files that did get written (the id is new), and space may be short.
            for url in [fileURL(for: record, variant: .archive), fileURL(for: record, variant: .share), selfieURL(for: record)] {
                try? FileManager.default.removeItem(at: url)
            }
            TrackingLog.write("photo.save_failed", ["err": "\(error)"])
            throw StoreError.writeFailed
        }
        library.photos.append(record)
        do {
            try save()
        } catch {
            unsaved.insert(record.id)
            throw error
        }
        ClassReminders.clear(occurrenceID: occurrence.id)
        TrackingLog.write("photo.saved", ["class": occurrence.meeting.className, "occurrence": occurrence.id,
                                          "archiveBytes": photo.archive.count, "shareBytes": photo.share.count])
        return record
    }

    /// Adds the selfie to a photo that was saved without one (stage 5: one camera after the other, the
    /// photo is saved before the selfie is taken) and writes the list again. A selfie it already has is
    /// kept; nil, an empty or a too large one (`PhotoBudget.maxSelfieBytes`) only writes the list.
    @discardableResult
    func addSelfie(_ selfie: Data?, to id: String) throws -> PhotoRecord {
        recoverIndex()
        guard let index = library.photos.firstIndex(where: { $0.id == id }) else { throw StoreError.writeFailed }
        do {
            if library.photos[index].selfieBytes == nil, let selfie, !selfie.isEmpty,
               selfie.count <= PhotoBudget.maxSelfieBytes {
                try selfie.write(to: selfieURL(for: library.photos[index]), options: .atomic)
                library.photos[index].selfieBytes = selfie.count
            }
            try save()
        } catch {
            TrackingLog.write("photo.save_failed", ["err": "\(error)", "what": "selfie"])
            throw StoreError.writeFailed
        }
        return library.photos[index]
    }

    /// Remembers a photo's id in a Crew once it was posted there.
    func markShared(_ id: String, photoID: String, groupID: String) {
        recoverIndex()
        guard let index = library.photos.firstIndex(where: { $0.id == id }) else { return }
        if library.photos[index].sharedPhotoID == nil { library.photos[index].sharedPhotoID = photoID }
        var crews = library.photos[index].sharedCrewPhotoIDs ?? [:]
        crews[groupID] = photoID
        library.photos[index].sharedCrewPhotoIDs = crews
        try? save()
    }

    /// I deleted the photo from that Crew, or its server refused it for good: it no longer counts as posted
    /// there, so my summary in that Crew stops pointing at it. The photo itself stays in the archive.
    func markNotShared(photoID: String, groupID: String) {
        recoverIndex()
        guard let index = library.photos.firstIndex(where: { r in
            // From before several Crews: only its id is known, and it was posted once.
            r.sharedCrewPhotoIDs.map { $0[groupID] == photoID } ?? (r.sharedPhotoID == photoID)
        }) else { return }
        var crews = library.photos[index].sharedCrewPhotoIDs ?? [:]
        crews[groupID] = nil
        library.photos[index].sharedCrewPhotoIDs = crews
        if library.photos[index].sharedPhotoID == photoID {
            library.photos[index].sharedPhotoID = crews.keys.sorted().first.flatMap { crews[$0] }
        }
        try? save()
    }

    func record(sharedPhotoID: String) -> PhotoRecord? {
        library.photos.first { r in
            r.sharedPhotoID == sharedPhotoID || (r.sharedCrewPhotoIDs?.values.contains(sharedPhotoID) ?? false)
        }
    }

    // MARK: Pins (3 new per Mon–Sun week, see PinPolicy)

    func remainingPins(now: Date = .now, calendar: Calendar = .current) -> Int {
        PinPolicy.remaining(library.pinEvents, at: now, calendar: calendar)
    }

    func pinDecision(for id: String, now: Date = .now, calendar: Calendar = .current) -> PinPolicy.Decision {
        PinPolicy.canPin(photoID: id, isPinned: record(id: id)?.pinned ?? false,
                         events: library.pinEvents, at: now, calendar: calendar)
    }

    /// Pins if the weekly cap allows; returns the decision either way.
    @discardableResult
    func pin(_ id: String, now: Date = .now, calendar: Calendar = .current) -> PinPolicy.Decision {
        recoverIndex()
        let decision = pinDecision(for: id, now: now, calendar: calendar)
        guard case .allowed = decision, let index = library.photos.firstIndex(where: { $0.id == id }) else { return decision }
        library.photos[index].pinned = true
        library.photos[index].pinnedAt = now
        library.pinEvents.append(PinEvent(photoID: id, at: now))
        try? save()
        TrackingLog.write("photo.pin", ["photo": id, "remaining": remainingPins(now: now, calendar: calendar)])
        return decision
    }

    /// Unpinning never gives the week's slot back.
    func unpin(_ id: String) {
        recoverIndex()
        guard let index = library.photos.firstIndex(where: { $0.id == id }), library.photos[index].pinned else { return }
        library.photos[index].pinned = false
        library.photos[index].pinnedAt = nil
        try? save()
        TrackingLog.write("photo.unpin", ["photo": id])
    }

    private func save() throws {
        guard !isIndexUnread else { throw StoreError.writeFailed }
        let data = try JSONEncoder().encode(library)
        try data.write(to: indexURL, options: .atomic)
        unsaved = []
    }
}

import UIKit
import ClassDomain

/// One class photo on its way into the archive. It holds the pictures until they are in, so a save that
/// failed can be tried again with the same ones (after the class there is no taking a new one).
///
/// With one camera at a time the photo is saved right after the first shot, and the selfie is added to
/// that record later, or never: the class counts from the first shot, whatever happens next.
@MainActor
final class ClassPhotoSave {
    enum Failure: Error, Equatable {
        /// It can't be made small enough to keep; trying again won't help.
        case tooBig
        /// The photo isn't saved.
        case photo
        /// The photo is saved and counts, its selfie isn't.
        case selfie
    }

    struct Saved {
        var record: PhotoRecord
        /// As they are kept.
        var photo: UIImage?
        var selfie: UIImage?
    }

    let main: UIImage
    /// The selfie is still to be taken (or skipped).
    private(set) var waitsForSelfie: Bool
    private(set) var record: PhotoRecord?

    private var selfie: UIImage?
    private let occurrence: ClassOccurrence
    private let takenAt: Date
    private let store: PhotoStore
    private let process: (UIImage) -> ProcessedPhoto?
    private let onSaved: (PhotoRecord) -> Void
    private var processed: ProcessedPhoto?
    private var selfieJPEG: Data?
    private var last: Task<Saved, Error>?
    /// Saves that haven't finished.
    private var running = 0

    /// `onSaved` runs once, when the photo is in, also when the camera was closed meanwhile.
    init(main: UIImage, waitsForSelfie: Bool, occurrence: ClassOccurrence, takenAt: Date, store: PhotoStore = .shared,
         process: @escaping (UIImage) -> ProcessedPhoto? = PhotoProcessing.process,
         onSaved: @escaping (PhotoRecord) -> Void) {
        self.main = main
        self.waitsForSelfie = waitsForSelfie
        self.occurrence = occurrence
        self.takenAt = takenAt
        self.store = store
        self.process = process
        self.onSaved = onSaved
    }

    /// The selfie, or nil: there won't be one (skipped, failed, or given up on). Then `save()`.
    func complete(selfie: UIImage?) {
        self.selfie = selfie
        selfieJPEG = nil
        waitsForSelfie = false
    }

    /// Compresses and saves what isn't saved yet. Call it again after a failure, or once there is a
    /// selfie: one save runs at a time, and nothing is saved twice.
    func save() async throws -> Saved {
        running += 1
        CheckInStatus.beingSaved.insert(occurrence.id)
        defer {
            running -= 1
            if running == 0 { CheckInStatus.beingSaved.remove(occurrence.id) }
        }
        let before = last
        let task = Task { () async throws -> Saved in
            _ = await before?.result
            return try await self.work()
        }
        last = task
        return try await task.value
    }

    private func work() async throws -> Saved {
        if processed == nil {
            let process = self.process, main = self.main
            processed = await Task.detached(priority: .userInitiated) { process(main) }.value
        }
        guard let processed else { throw Failure.tooBig }
        if let selfie, selfieJPEG == nil {
            // Nil when it can't be made small enough: then the photo goes without.
            selfieJPEG = await Task.detached(priority: .userInitiated) { PhotoProcessing.selfie(selfie) }.value
        }
        let saved = try write(processed)
        return Saved(record: saved, photo: UIImage(data: processed.archive),
                     selfie: saved.selfieBytes == nil ? nil : selfieJPEG.flatMap(UIImage.init(data:)))
    }

    private func write(_ processed: ProcessedPhoto) throws -> PhotoRecord {
        if let record {
            guard selfieJPEG != nil, record.selfieBytes == nil else { return record }
            do {
                let updated = try store.addSelfie(selfieJPEG, to: record.id)
                self.record = updated
                return updated
            } catch {
                TrackingLog.write("camera.save_failed", ["what": "selfie", "err": "\(error)"])
                throw Failure.selfie
            }
        }
        do {
            let added: PhotoRecord
            if let listed = store.photos(forOccurrence: occurrence.id).first(where: { $0.takenAt == takenAt }) {
                // Last time only the list couldn't be written: adding it again would keep it twice.
                added = try store.addSelfie(selfieJPEG, to: listed.id)
                ClassReminders.clear(occurrenceID: occurrence.id)
            } else {
                added = try store.add(processed, occurrence: occurrence, takenAt: takenAt, selfie: selfieJPEG)
            }
            record = added
            onSaved(added)
            return added
        } catch {
            TrackingLog.write("camera.save_failed", ["what": "photo", "err": "\(error)"])
            throw Failure.photo
        }
    }
}

import Foundation

/// Friends' shared photos (JPEGs of up to 110 KB from `groups/{groupId}/photos`), kept in memory and on
/// disk so each photo is downloaded once per install, not on every scroll or relaunch.
///
/// Photo ids are `{uid}_{uuid}`, unique across circles, so one cache serves every circle. The disk
/// copy lives in Caches (iOS may purge it when space runs low; the photo is then fetched again).
/// Pure Foundation, unit-tested with a temporary directory.
final class SharedPhotoCache: @unchecked Sendable {
    static let shared = SharedPhotoCache(directory: SharedPhotoCache.defaultDirectory)

    static var defaultDirectory: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SharedPhotos", isDirectory: true)
    }

    private let directory: URL
    private let memory = NSCache<NSString, NSData>()
    private let lock = NSLock()

    init(directory: URL, memoryLimitBytes: Int = 20_000_000) {
        self.directory = directory
        memory.totalCostLimit = memoryLimitBytes
    }

    /// The cached bytes, from memory or disk; nil when not cached (or the id is unusable).
    func data(for photoID: String) -> Data? {
        guard let url = fileURL(photoID) else { return nil }
        if let hit = memory.object(forKey: photoID as NSString) { return hit as Data }
        guard let data = lock.withLock({ try? Data(contentsOf: url) }), !data.isEmpty else { return nil }
        memory.setObject(data as NSData, forKey: photoID as NSString, cost: data.count)
        return data
    }

    func store(_ data: Data, for photoID: String) {
        guard !data.isEmpty, let url = fileURL(photoID) else { return }
        memory.setObject(data as NSData, forKey: photoID as NSString, cost: data.count)
        lock.withLock {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    /// The photo was deleted.
    func remove(_ photoID: String) {
        guard let url = fileURL(photoID) else { return }
        lock.withLock {
            memory.removeObject(forKey: photoID as NSString)
            try? FileManager.default.removeItem(at: url)
        }
    }

    func removeAll() {
        memory.removeAllObjects()
        lock.withLock { try? FileManager.default.removeItem(at: directory) }
    }

    /// One flat file per photo. Ids with path characters are refused rather than escaped.
    func fileURL(_ photoID: String) -> URL? {
        guard FirestoreLayout.isValidDocID(photoID), !photoID.contains("\\"), !photoID.contains(":"),
              photoID.utf8.count <= 200 else { return nil }
        return directory.appendingPathComponent(photoID + ".jpg", isDirectory: false)
    }
}

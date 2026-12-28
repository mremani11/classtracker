import Foundation
import ClassDomain
import ClassSync

/// Which song search the app uses. Always ask `current`.
enum SongSearch {
    /// Made-up songs with fake data and in the UI tests, else Apple's.
    static var current: any SongSearching {
        #if DEBUG
        if UITestHooks.isActive { return fake }
        #endif
        return DataFlags.useFakeData ? fake : apple
    }

    private static let fake = FakeSongSearch()
    private static let apple = AppleSongSearch(region: { Locale.current.region?.identifier },
                                               fetch: fetch(with: URLSession(configuration: configuration())))

    /// Loads through `session` and stops as soon as an answer is longer than allowed, whatever length it claims.
    static func fetch(with session: URLSession) -> AppleSongSearch.Fetch {
        { url, maxBytes in
            do {
                let (bytes, response) = try await session.bytes(from: url)
                var data = Data()
                if response.expectedContentLength > Int64(maxBytes) {
                    bytes.task.cancel()
                    throw SongSearchError.unavailable
                }
                for try await byte in bytes {
                    guard data.count < maxBytes else {
                        bytes.task.cancel()
                        throw SongSearchError.unavailable
                    }
                    data.append(byte)
                }
                return (data: data, status: (response as? HTTPURLResponse)?.statusCode ?? 0)
            } catch let error as URLError where error.code == .cancelled {
                throw CancellationError()   // typing went on
            }
        }
    }

    /// Nothing is kept or sent along: no cookies, no cache, and not the app's name or the phone's languages,
    /// which iOS would put in the request by itself.
    static func configuration() -> URLSessionConfiguration {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.urlCache = nil
        c.timeoutIntervalForRequest = 10
        c.httpAdditionalHeaders = ["User-Agent": "SongSearch", "Accept-Language": "en"]
        return c
    }
}

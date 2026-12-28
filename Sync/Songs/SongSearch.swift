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
    private static let apple = AppleSongSearch(region: { Locale.current.region?.identifier }, fetch: { url in
        let (data, response) = try await session.data(from: url)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    })

    /// Nothing is kept or sent along: no cookies, no cache, and not the app's name or the phone's languages,
    /// which iOS would put in the request by itself.
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.urlCache = nil
        c.timeoutIntervalForRequest = 10
        c.httpAdditionalHeaders = ["User-Agent": "SongSearch", "Accept-Language": "en"]
        return URLSession(configuration: c)
    }()
}

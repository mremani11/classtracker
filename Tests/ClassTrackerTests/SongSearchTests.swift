import XCTest
import ClassDomain
import ClassSync
@testable import ClassTracker

/// The network side of the song search, on a real `URLSession` that never leaves the phone.
final class SongSearchTests: XCTestCase {
    /// Answers by what the address contains.
    private final class Server: URLProtocol {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}

        override func startLoading() {
            guard let client, let url = request.url else { return }
            let text = url.absoluteString
            if text.contains("never") { return }
            if text.contains("cancelled") { return client.urlProtocol(self, didFailWithError: URLError(.cancelled)) }
            if text.contains("offline") { return client.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)) }
            let isLong = text.contains("long"), saysSo = text.contains("honest")
            let headers = saysSo ? ["Content-Length": "\(SongSearchTests.limit + 1)"] : [:]
            guard let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers) else { return }
            client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .allowed)
            // A long one never ends: only stopping early gets an answer.
            client.urlProtocol(self, didLoad: Data(repeating: 7, count: SongSearchTests.limit + (isLong ? 1 : 0)))
            if !isLong { client.urlProtocolDidFinishLoading(self) }
        }
    }

    private static let limit = 100_000

    private func session() -> URLSession {
        let c = SongSearch.configuration()
        c.protocolClasses = [Server.self]
        return URLSession(configuration: c)
    }

    private func error(_ action: () async throws -> Void) async -> Error? {
        do {
            try await action()
            return nil
        } catch { return error }
    }

    func testNothingIsKeptOrSentAlong() {
        let c = SongSearch.configuration()
        XCTAssertNil(c.httpCookieStorage)
        XCTAssertFalse(c.httpShouldSetCookies)
        XCTAssertNil(c.urlCache)
        XCTAssertEqual(c.httpAdditionalHeaders as? [String: String], ["User-Agent": "SongSearch", "Accept-Language": "en"],
                       "not the app's name or the phone's languages")
    }

    func testAnAnswerThatIsTooLongIsStoppedWhileLoading() async throws {
        let fetch = SongSearch.fetch(with: session())
        let fits = try await fetch(try XCTUnwrap(URL(string: "https://is1-ssl.mzstatic.com/fits")), Self.limit)
        XCTAssertEqual(fits.data.count, Self.limit)
        XCTAssertEqual(fits.status, 200)
        for path in ["long", "long-and-honest"] {
            let url = try XCTUnwrap(URL(string: "https://is1-ssl.mzstatic.com/\(path)"))
            let stopped = await error { _ = try await fetch(url, Self.limit) }
            XCTAssertEqual(stopped as? SongSearchError, .unavailable, path)
        }
    }

    func testACancelledSearchIsNotOffline() async throws {
        let search = AppleSongSearch(region: { "CA" }, fetch: SongSearch.fetch(with: session()))
        let cancelled = await error { _ = try await search.search("cancelled") }
        XCTAssertTrue(cancelled is CancellationError, "\(String(describing: cancelled))")
        let offline = await error { _ = try await search.search("offline") }
        XCTAssertEqual(offline as? SongSearchError, .offline)

        // As when typing goes on.
        let typing = Task { try await search.search("never") }
        try await Task.sleep(nanoseconds: 200_000_000)
        typing.cancel()
        let stopped = await error { _ = try await typing.value }
        XCTAssertTrue(stopped is CancellationError, "\(String(describing: stopped))")
    }
}

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import NotionKit
import XCTest
@testable import NoteStore

/// 画像の保存（仕様4.8：開いた画像だけを端末に保存。URLは約1時間で切れる）。
final class ImageLoaderTests: XCTestCase {
    private var directory: URL!
    private var cache: ImageCache!
    private var web: FakeWeb!
    private var loader: ImageLoader!
    private let now = Date(timeIntervalSince1970: 1_766_000_000)

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        cache = ImageCache(directory: directory)
        web = FakeWeb()
        let client = NotionClient(
            tokenProvider: StaticTokenProvider("ntn_test"),
            transport: web,
            rateLimiter: RateLimiter(minimumInterval: .zero),
            sleep: { _ in }
        )
        let now = self.now
        loader = ImageLoader(cache: cache, client: client, transport: web, now: { now })
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func imageBlock(id: String = "img1", type: String, url: String, expiry: Date? = nil) throws -> Block {
        var file: [String: Any] = ["url": url]
        if let expiry {
            file["expiry_time"] = ISO8601DateFormatter().string(from: expiry)
        }
        let json: [String: Any] = [
            "object": "block", "id": id, "type": "image", "has_children": false,
            "created_time": "2026-12-01T00:00:00.000Z",
            "last_edited_time": "2026-12-18T09:30:00.000Z",
            "in_trash": false,
            "image": ["type": type, type: file, "caption": [Any]()] as [String: Any],
        ]
        return try Block.decode(json: JSONSerialization.data(withJSONObject: json))
    }

    func testDownloadsOnceAndThenReadsFromDevice() async throws {
        let block = try imageBlock(type: "external", url: "https://example.com/a.png")
        web.files["https://example.com/a.png"] = Data("PNG-A".utf8)

        let first = try await loader.load(pageID: "p1", block: block)
        XCTAssertEqual(try Data(contentsOf: first), Data("PNG-A".utf8))

        web.files = [:]
        let second = try await loader.load(pageID: "p1", block: block)
        XCTAssertEqual(second, first, "2回目は端末から読む")
        XCTAssertEqual(web.requests.count, 1)
        let cached = await loader.cachedFile(pageID: "p1", block: block)
        XCTAssertEqual(cached, first)
    }

    func testFreshURLIsUsedDirectly() async throws {
        let block = try imageBlock(type: "file", url: "https://files.example/fresh.jpg", expiry: now.addingTimeInterval(3_000))
        web.files["https://files.example/fresh.jpg"] = Data("JPG".utf8)

        _ = try await loader.load(pageID: "p1", block: block)

        XCTAssertEqual(web.requests, ["GET https://files.example/fresh.jpg"], "期限内ならブロックを取り直さない")
    }

    func testExpiredURLRefetchesBlockForNewURL() async throws {
        let block = try imageBlock(type: "file", url: "https://files.example/old.jpg", expiry: now.addingTimeInterval(-60))
        web.blocks["img1"] = "https://files.example/new.jpg"
        web.files["https://files.example/new.jpg"] = Data("NEW".utf8)

        let file = try await loader.load(pageID: "p1", block: block)

        XCTAssertEqual(try Data(contentsOf: file), Data("NEW".utf8))
        XCTAssertEqual(web.requests, ["GET https://api.notion.com/v1/blocks/img1", "GET https://files.example/new.jpg"])
        XCTAssertFalse(web.imageRequestsHadAuthorization, "画像の取得にはトークンを付けない")
    }

    func testFailedDownloadRefetchesBlock() async throws {
        // 期限内のはずでも、403なら新しいURLで試す
        let block = try imageBlock(type: "file", url: "https://files.example/old.jpg", expiry: now.addingTimeInterval(3_000))
        web.blocks["img1"] = "https://files.example/new.jpg"
        web.files["https://files.example/new.jpg"] = Data("NEW".utf8)

        let file = try await loader.load(pageID: "p1", block: block)

        XCTAssertEqual(try Data(contentsOf: file), Data("NEW".utf8))
    }

    func testOfflineFailsWithoutCrashing() async throws {
        let block = try imageBlock(type: "file", url: "https://files.example/old.jpg", expiry: now.addingTimeInterval(-60))
        web.offline = true

        do {
            _ = try await loader.load(pageID: "p1", block: block)
            XCTFail("オフラインでは読めない")
        } catch let error as ImageLoader.LoadError {
            XCTAssertEqual(error, .downloadFailed)
        }
    }

    func testReplacedImageRemovesOldVersionAndPruneRemovesPages() async throws {
        try await cache.save(Data("v1".utf8), pageID: "p1", blockID: "img1", version: Date(timeIntervalSince1970: 1))
        try await cache.save(Data("v2".utf8), pageID: "p1", blockID: "img1", version: Date(timeIntervalSince1970: 2))
        try await cache.save(Data("x".utf8), pageID: "p2", blockID: "img9", version: Date(timeIntervalSince1970: 1))

        let old = await cache.cached(pageID: "p1", blockID: "img1", version: Date(timeIntervalSince1970: 1))
        XCTAssertNil(old, "差し替えられた古い画像は消す")
        let size = await cache.totalSize()
        XCTAssertEqual(size, 3)

        await cache.prune(keepingPages: ["p1"])
        let removed = await cache.cached(pageID: "p2", blockID: "img9", version: Date(timeIntervalSince1970: 1))
        XCTAssertNil(removed)
        let kept = await cache.cached(pageID: "p1", blockID: "img1", version: Date(timeIntervalSince1970: 2))
        XCTAssertNotNil(kept)

        await cache.removeAll()
        let total = await cache.totalSize()
        XCTAssertEqual(total, 0)
    }
}

/// 画像のURLとNotionのブロック取得に答える、テスト用の通信。
final class FakeWeb: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var _files: [String: Data] = [:]
    private var _blocks: [String: String] = [:]
    private var _requests: [String] = []
    private var _offline = false
    private var _imageAuth = false

    var files: [String: Data] {
        get { lock.withLock { _files } }
        set { lock.withLock { _files = newValue } }
    }

    /// ブロックID → 取り直したときに返す画像のURL
    var blocks: [String: String] {
        get { lock.withLock { _blocks } }
        set { lock.withLock { _blocks = newValue } }
    }

    var offline: Bool {
        get { lock.withLock { _offline } }
        set { lock.withLock { _offline = newValue } }
    }

    var requests: [String] { lock.withLock { _requests } }
    var imageRequestsHadAuthorization: Bool { lock.withLock { _imageAuth } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = request.url!
        let state: (offline: Bool, files: [String: Data], blocks: [String: String]) = lock.withLock {
            _requests.append("\(request.httpMethod ?? "GET") \(url.absoluteString)")
            return (_offline, _files, _blocks)
        }
        if state.offline { throw URLError(.notConnectedToInternet) }

        if url.host == "api.notion.com", url.path.hasPrefix("/v1/blocks/") {
            let id = String(url.path.dropFirst("/v1/blocks/".count))
            guard let imageURL = state.blocks[id] else {
                let error: [String: Any] = ["object": "error", "status": 404, "code": "object_not_found", "message": id]
                return (try JSONSerialization.data(withJSONObject: error), response(url, 404))
            }
            let json: [String: Any] = [
                "object": "block", "id": id, "type": "image", "has_children": false,
                "created_time": "2026-12-01T00:00:00.000Z",
                "last_edited_time": "2026-12-18T09:30:00.000Z",
                "in_trash": false,
                "image": ["type": "file", "file": ["url": imageURL, "expiry_time": "2099-01-01T00:00:00.000Z"]] as [String: Any],
            ]
            return (try JSONSerialization.data(withJSONObject: json), response(url, 200))
        }

        if request.value(forHTTPHeaderField: "Authorization") != nil {
            lock.withLock { _imageAuth = true }
        }
        guard let data = state.files[url.absoluteString] else {
            return (Data("AccessDenied".utf8), response(url, 403))
        }
        return (data, response(url, 200))
    }

    private func response(_ url: URL, _ status: Int) -> HTTPURLResponse {
        HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
    }
}

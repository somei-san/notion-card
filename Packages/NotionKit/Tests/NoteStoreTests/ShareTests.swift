#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import NotionKit
import XCTest
@testable import NoteStore

/// 共有ボタンから受け取ったものを端末に残し、Notionへ送る（docs/editing.md 2.11）。
final class ShareTests: XCTestCase {
    private var directory: URL!
    private var container: ShareContainer!
    private var notion: FakeNotion!
    private var sender: ShareSender!

    private let page = SharedContent(
        pageTitle: "基本のカレーの作り方", url: URL(string: "https://recipe.example/curry"), selection: "弱火で30分"
    )

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        container = ShareContainer(directory: directory)
        notion = FakeNotion()
        notion.pages = [.init(id: "p1", title: "基本のカレー", lastEdited: "2026-12-18T10:00:00.000Z")]
        notion.setBody("p1", [.init(id: "b1", type: "paragraph", text: "玉ねぎ")])
        sender = makeSender(notion)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeSender(_ transport: HTTPTransport) -> ShareSender {
        ShareSender(
            client: NotionClient(
                tokenProvider: StaticTokenProvider("ntn_test"), transport: transport,
                rateLimiter: RateLimiter(minimumInterval: .zero), sleep: { _ in }
            ),
            container: container
        )
    }

    private func note(
        _ destination: SharedNote.Destination = .newNote, content: SharedContent? = nil, memo: String = "",
        images: [SharedNote.Image] = []
    ) -> SharedNote {
        SharedNote(
            dataSourceID: "ds-1", destination: destination, tagPropertyID: "tag", tags: ["料理"],
            content: content ?? page, memo: memo, images: images
        )
    }

    private var existing: SharedNote.Destination { .existing(pageID: "p1", title: "基本のカレー") }

    private func lines(_ pageID: String) -> [String] {
        notion.body(of: pageID).map { "\($0.type):\($0.text)" }
    }

    // MARK: - 受け取った中身

    func testContentFromSafari() {
        XCTAssertEqual(page.title, "基本のカレーの作り方")
        XCTAssertEqual(page.quote, "弱火で30分")
        // 選んでいなければ、題名を引用にしない
        let plain = SharedContent(pageTitle: "題名", url: URL(string: "https://a.example"), selection: "", text: "題名")
        XCTAssertNil(plain.quote)
    }

    func testContentFromOtherApps() {
        let titled = SharedContent(url: URL(string: "https://a.example/1"), text: "記事の題名")
        XCTAssertEqual(titled.title, "記事の題名")
        XCTAssertNil(titled.quote)

        let post = SharedContent(url: URL(string: "https://a.example/1"), text: "1行目\n2行目")
        XCTAssertNil(post.title)
        XCTAssertEqual(post.quote, "1行目\n2行目")

        let link = SharedContent(text: "https://a.example/1")
        XCTAssertEqual(link.url?.absoluteString, "https://a.example/1")
        XCTAssertNil(link.quote)

        // 開けないリンクは作らない
        XCTAssertNil(SharedContent(url: URL(string: "file:///a.txt")).url)
        XCTAssertTrue(SharedContent(text: " \n").isEmpty)
    }

    func testTitleFallsBackToTextThenDate() {
        XCTAssertEqual(note(content: SharedContent(), memo: "\n夕飯の写真\nおいしい").noteTitle, "夕飯の写真")
        XCTAssertEqual(note(content: SharedContent(text: "引用\n次")).noteTitle, "引用")
        XCTAssertTrue(note(content: SharedContent()).noteTitle.hasPrefix("写真 "))
    }

    // MARK: - 送る

    func testNewNote() async throws {
        try container.add(note(memo: "週末に作る\n\n肉は鶏"), files: [])
        let sent = try await sender.flush()
        XCTAssertEqual(sent, 1)
        let created = try XCTUnwrap(notion.pages.last)
        XCTAssertEqual(created.title, "基本のカレーの作り方")
        XCTAssertEqual(created.tags, ["料理"])
        XCTAssertEqual(lines(created.id), [
            "quote:弱火で30分", "paragraph:https://recipe.example/curry", "paragraph:週末に作る", "paragraph:肉は鶏",
        ])
        XCTAssertTrue(container.pending().isEmpty)
    }

    func testAppendsToTheEndOfExistingNote() async throws {
        try container.add(note(existing, memo: "作った"), files: [])
        try await sender.flush()
        XCTAssertEqual(notion.pages.count, 1)
        XCTAssertEqual(notion.pages[0].tags, [], "今あるノートのタグは変えない")
        XCTAssertEqual(lines("p1"), [
            "paragraph:玉ねぎ", "quote:弱火で30分", "paragraph:基本のカレーの作り方", "paragraph:作った",
        ])
        let children = notion.lastBody("PATCH /v1/blocks/p1/children")?["children"] as? [[String: Any]]
        let link = ((children?[1]["paragraph"] as? [String: Any])?["rich_text"] as? [[String: Any]])?.first?["text"] as? [String: Any]
        XCTAssertEqual((link?["link"] as? [String: Any])?["url"] as? String, "https://recipe.example/curry")
    }

    func testImagesAreUploadedAndAttachedInOrder() async throws {
        let files = try ["a", "b"].map { name in
            let url = directory.appendingPathComponent("src-\(name)")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data(name.utf8).write(to: url)
            return url
        }
        let images = [1, 2].map { SharedNote.Image(filename: "\($0).jpg", contentType: "image/jpeg") }
        try container.add(note(existing, content: SharedContent(), images: images), files: files)
        try await sender.flush()
        let children = try XCTUnwrap(notion.lastBody("PATCH /v1/blocks/p1/children")?["children"] as? [[String: Any]])
        let ids = children.compactMap { (($0["image"] as? [String: Any])?["file_upload"] as? [String: Any])?["id"] as? String }
        XCTAssertEqual(ids.count, 2)
        XCTAssertEqual(notion.requests.filter { $0.hasSuffix("/send") }, ids.map { "POST /v1/file_uploads/\($0)/send" })
    }

    func testMissingDestinationBecomesNewNote() async throws {
        notion.pages[0].inTrash = true
        try container.add(note(existing), files: [])
        try await sender.flush()
        XCTAssertEqual(notion.pages.last?.title, "基本のカレーの作り方")
        XCTAssertEqual(lines("p1"), ["paragraph:玉ねぎ"])
    }

    // MARK: - 送れなかったとき

    func testStaysWhenOffline() async throws {
        try container.add(note(), files: [])
        do {
            try await makeSender(OfflineTransport()).flush()
            XCTFail("投げるはず")
        } catch {}
        XCTAssertEqual(container.pending().count, 1)
        // つながったら送る
        try await sender.flush()
        XCTAssertEqual(notion.pages.count, 2)
        XCTAssertTrue(container.pending().isEmpty)
    }

    func testRefusedNoteKeepsReasonAndWaitsForRetry() async throws {
        try container.add(note(), files: [])
        notion.failNext = (403, "restricted_resource")
        let sent = try await sender.flush()
        XCTAssertEqual(sent, 0)
        XCTAssertNotNil(container.pending().first?.failure)
        notion.resetRequests()
        try await sender.flush()
        XCTAssertEqual(notion.requests, [])
        try await sender.flush(retriesFailures: true)
        XCTAssertEqual(notion.pages.count, 2)
    }

    /// Notionには届いたのに、返事を受け取る前に止められた。
    func testDoesNotSendTwiceWhenResponseIsLost() async throws {
        notion.now = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: "Z", with: ".000Z")
        for destination in [SharedNote.Destination.newNote, existing] {
            try container.add(note(destination, memo: "メモ"), files: [])
            let lossy = LossyTransport(base: notion, losing: destination == .newNote ? "/v1/pages" : "/v1/blocks/p1/children")
            do {
                try await makeSender(lossy).flush()
                XCTFail("投げるはず")
            } catch {}
            XCTAssertNotNil(container.pending().first?.attemptedAt)
            let pages = notion.pages.count
            let count = lines("p1").count
            try await sender.flush()
            XCTAssertEqual(notion.pages.count, pages)
            XCTAssertEqual(lines("p1").count, count)
            XCTAssertTrue(container.pending().isEmpty)
            // 次は、別の題名のページとして数えさせない
            notion.pages.removeAll { $0.id != "p1" }
        }
    }

    func testOnlyOneProcessSends() async throws {
        let item = note()
        try container.add(item, files: [])
        XCTAssertTrue(container.claim(item.id))
        XCTAssertFalse(container.claim(item.id))
        let sent = try await sender.flush()
        XCTAssertEqual(sent, 0)
        // 止められたまま残った番は、しばらくしたら取り直せる
        XCTAssertTrue(container.claim(item.id, now: Date().addingTimeInterval(ShareContainer.claimTimeout + 5)))
    }

    // MARK: - 共有の画面に出すもの

    func testContextRoundTripAndSearch() throws {
        let context = ShareContext(
            dataSourceID: "ds-1", tagPropertyID: "tag", tags: [.init(id: "o1", name: "料理", color: .orange)],
            notes: [.init(id: "p1", title: "基本のカレー", preview: "弱火"), .init(id: "p2", title: "Trip", preview: "海")],
            lockEnabled: true
        )
        try container.saveContext(context)
        XCTAssertEqual(container.context(), context)
        XCTAssertEqual(context.notes(matching: "カレー").map(\.id), ["p1"])
        XCTAssertEqual(context.notes(matching: "trip").map(\.id), ["p2"])
        XCTAssertEqual(context.notes(matching: " ").count, 2)
        try container.saveContext(nil)
        XCTAssertNil(container.context())
    }
}

private struct OfflineTransport: HTTPTransport {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) { throw URLError(.notConnectedToInternet) }
}

/// 決めたパスへの書き込みは届くが、返事が返ってこない。
private struct LossyTransport: HTTPTransport {
    let base: FakeNotion
    let losing: String

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let result = try await base.send(request)
        if request.httpMethod != "GET", request.url?.path == losing { throw URLError(.networkConnectionLost) }
        return result
    }
}

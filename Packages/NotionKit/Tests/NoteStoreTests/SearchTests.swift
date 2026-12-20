import NotionKit
import XCTest
@testable import NoteStore

final class SearchTests: XCTestCase {
    private var directory: URL!
    private var notion: FakeNotion!
    private var store: NoteStore!
    private var engine: SyncEngine!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        store = try NoteStore(url: directory.appendingPathComponent("notes.sqlite"))
        notion = FakeNotion()
        engine = SyncEngine(
            client: NotionClient(
                tokenProvider: StaticTokenProvider("ntn_test"),
                transport: notion,
                rateLimiter: RateLimiter(minimumInterval: .zero),
                sleep: { _ in }
            ),
            store: store
        )
        notion.pages = [
            .init(id: "p1", title: "鶏むね肉の低温調理", lastEdited: "2026-12-18T10:00:00.000Z"),
            .init(id: "p2", title: "買い物リスト", lastEdited: "2026-12-17T10:00:00.000Z"),
            .init(id: "p3", title: "Readable Code", lastEdited: "2026-12-16T10:00:00.000Z"),
        ]
        notion.setBody("p1", [.init(id: "a", type: "paragraph", text: "63℃で90分。氷水で冷やして冷蔵庫へ。")])
        notion.setBody("p2", [.init(id: "b", type: "to_do", text: "鶏むね肉 1kg"), .init(id: "c", type: "to_do", text: "卵")])
        notion.setBody("p3", [.init(id: "d", type: "paragraph", text: "100% 名前に情報を詰め込む")])
        try await engine.sync(dataSourceID: "ds-1")
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testFindsTitleAndBodyWithTrigram() async throws {
        let results = try await store.search(dataSourceID: "ds-1", query: "鶏むね肉")
        XCTAssertEqual(results.map(\.id), ["p1", "p2"], "タイトルでも本文でも、新しい順")
        XCTAssertNil(results[0].snippet, "タイトルだけに見つかったときは本文の行を出さない")
        XCTAssertEqual(results[1].snippet, "鶏むね肉 1kg")
    }

    func testShortTermsUseLike() async throws {
        let results = try await store.search(dataSourceID: "ds-1", query: "卵")
        XCTAssertEqual(results.map(\.id), ["p2"])
    }

    func testAllTermsMustMatchAndCaseIsIgnored() async throws {
        let both = try await store.search(dataSourceID: "ds-1", query: "readable　名前")
        XCTAssertEqual(both.map(\.id), ["p3"], "全角の空白でも区切る")
        let none = try await store.search(dataSourceID: "ds-1", query: "鶏むね肉 卵焼き")
        XCTAssertTrue(none.isEmpty)
    }

    func testLikeWildcardsAreLiteral() async throws {
        let results = try await store.search(dataSourceID: "ds-1", query: "%")
        XCTAssertEqual(results.map(\.id), ["p3"])
    }

    func testIndexFollowsEditsAndDeletes() async throws {
        notion.pages[0].lastEdited = "2026-12-19T10:00:00.000Z"
        notion.pages[0].title = "鶏ハム"
        notion.pages.remove(at: 1)
        try await engine.sync(dataSourceID: "ds-1")

        let old = try await store.search(dataSourceID: "ds-1", query: "鶏むね肉")
        XCTAssertTrue(old.isEmpty, "変わったタイトルと消えたページは出ない")
        let renamed = try await store.search(dataSourceID: "ds-1", query: "鶏ハム")
        XCTAssertEqual(renamed.map(\.id), ["p1"])
    }

    func testSnippetTrimsLongLines() {
        let body = String(repeating: "あ", count: 80) + "目印" + String(repeating: "い", count: 80)
        let snippet = SearchQuery.snippet(in: body, terms: ["目印"])
        XCTAssertNotNil(snippet)
        XCTAssertTrue(snippet!.contains("目印"))
        XCTAssertTrue(snippet!.hasPrefix("…") && snippet!.hasSuffix("…"))
    }

    /// トグルの中身やコールアウトも本文として探せる（M8）。
    func testFindsTextInsideToggleAndCallout() async throws {
        notion.pages.append(.init(id: "p4", title: "カレー", lastEdited: "2026-12-19T10:00:00.000Z"))
        notion.setBody("p4", [
            .init(id: "t", type: "toggle", text: "作り方", children: [
                .init(id: "t1", type: "to_do", text: "玉ねぎを飴色に炒める"),
            ]),
            .init(id: "c", type: "callout", text: "ルーは火を止めてから"),
        ])
        try await engine.sync(dataSourceID: "ds-1")

        let inToggle = try await store.search(dataSourceID: "ds-1", query: "飴色")
        XCTAssertEqual(inToggle.map(\.id), ["p4"])
        let inCallout = try await store.search(dataSourceID: "ds-1", query: "火を止めて")
        XCTAssertEqual(inCallout.map(\.id), ["p4"])

        let blocks = try await store.blocks(pageID: "p4")
        guard case .toggle = blocks[0].block.content else { return XCTFail("トグルのはず") }
        XCTAssertEqual(blocks[0].children.map(\.block.id), ["t1"], "トグルの中身も保存する")

        let notes = try await store.notes(dataSourceID: "ds-1")
        XCTAssertEqual(notes.first { $0.id == "p4" }?.preview, [.text("作り方"), .text("ルーは火を止めてから")])
    }
}

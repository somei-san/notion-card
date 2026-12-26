import NotionKit
import XCTest
@testable import NoteStore

final class NoteStoreTests: XCTestCase {
    private var directory: URL!
    private var notion: FakeNotion!
    private var store: NoteStore!
    private var engine: SyncEngine!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        store = try NoteStore(url: directory.appendingPathComponent("notes.sqlite"))
        notion = FakeNotion()
        let client = NotionClient(
            tokenProvider: StaticTokenProvider("ntn_test"),
            transport: notion,
            rateLimiter: RateLimiter(minimumInterval: .zero),
            sleep: { _ in }
        )
        engine = SyncEngine(client: client, store: store, now: { Date(timeIntervalSince1970: 1_797_724_800) })
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func seed() {
        notion.pages = [
            .init(id: "p1", title: "買い物リスト", lastEdited: "2026-12-18T10:00:00.000Z", tags: ["買い物"]),
            .init(id: "p2", title: "カレー", lastEdited: "2026-12-17T10:00:00.000Z", tags: ["料理"]),
        ]
        notion.setBody("p1", [
            .init(id: "b1", type: "heading_2", text: "野菜"),
            .init(id: "b2", type: "to_do", text: "にんじん", checked: true),
            .init(id: "b3", type: "to_do", text: "たまねぎ"),
            .init(id: "b4", type: "bulleted_list_item", text: "肉", children: [
                .init(id: "b5", type: "bulleted_list_item", text: "豚こま"),
            ]),
            .init(id: "b6", type: "child_page", text: "別のページ", children: [
                .init(id: "b7", type: "paragraph", text: "取らないはず"),
            ]),
        ])
        notion.setBody("p2", [.init(id: "c1", type: "paragraph", text: "スパイスから作る")])
    }

    func testInitialSyncStoresPagesAndBodies() async throws {
        seed()
        let progress = ProgressRecorder()

        try await engine.sync(dataSourceID: "ds-1", progress: progress.record)

        let notes = try await store.notes(dataSourceID: "ds-1")
        XCTAssertEqual(notes.map(\.title), ["買い物リスト", "カレー"], "最終更新の新しい順")
        XCTAssertEqual(notes[0].tags(propertyID: "tag").map(\.name), ["買い物"])
        XCTAssertTrue(notes.allSatisfy(\.isBodyStored))
        XCTAssertEqual(notes[0].preview, [
            .text("野菜"),
            .toDo("にんじん", checked: true),
            .toDo("たまねぎ", checked: false),
            .text("肉"),
        ])

        let blocks = try await store.blocks(pageID: "p1")
        XCTAssertEqual(blocks.map(\.id), ["b1", "b2", "b3", "b4", "b6"])
        XCTAssertEqual(blocks[3].children.map(\.id), ["b5"], "子ブロックも保存する")
        XCTAssertTrue(blocks[4].children.isEmpty, "子ページの中身は取らない")
        XCTAssertFalse(notion.requests.contains("GET /v1/blocks/b6/children"))

        let status = try await store.status(dataSourceID: "ds-1")
        XCTAssertEqual(status, SyncStatus(totalCount: 2, storedCount: 2, lastSyncedAt: Date(timeIntervalSince1970: 1_797_724_800)))
        XCTAssertTrue(status.isComplete)
        XCTAssertEqual(progress.values.map(\.storedCount), [0, 1, 2], "一覧のあと、1ページごとに進む")

        let snapshot = try await store.snapshot(dataSourceID: "ds-1")
        XCTAssertEqual(snapshot?.multiSelectProperties.first?.multiSelect?.options.map(\.name), ["料理", "買い物"])
    }

    func testSecondSyncRefetchesOnlyChangedPages() async throws {
        seed()
        try await engine.sync(dataSourceID: "ds-1")
        notion.resetRequests()

        notion.pages[1].lastEdited = "2026-12-19T09:00:00.000Z"
        notion.setBody("p2", [.init(id: "c1", type: "paragraph", text: "ルウで作る")])
        try await engine.sync(dataSourceID: "ds-1")

        let bodyRequests = notion.requests.filter { $0.hasPrefix("GET /v1/blocks/") }
        XCTAssertEqual(bodyRequests, ["GET /v1/blocks/p2/children"], "変わったページだけ本文を取る")
        let notes = try await store.notes(dataSourceID: "ds-1")
        XCTAssertEqual(notes.first?.title, "カレー", "更新されたので先頭に来る")
        XCTAssertEqual(notes.first?.preview, [.text("ルウで作る")])
    }

    /// Notionの `last_edited_time` は分単位なので、同じ1分の中の後の編集では変わらない（issue #56）。
    func testLaterEditInSameMinuteArrives() async throws {
        let clock = TestClock("2026-12-18T10:05:20Z")
        let engine = makeEngine(clock)
        notion.pages = [.init(id: "p1", title: "買い物", lastEdited: "2026-12-18T10:05:00.000Z")]
        notion.setBody("p1", [
            .init(id: "b1", type: "paragraph", text: "牛乳"),
            .init(id: "b2", type: "paragraph", text: "足した行"),
        ])
        try await engine.sync(dataSourceID: "ds-1")

        // 10:05:40 にNotionで消す。日時は 10:05 のまま
        notion.removeBlock("b2")
        clock.set("2026-12-18T10:06:30Z")
        try await engine.sync(dataSourceID: "ds-1")

        let blocks = try await store.blocks(pageID: "p1")
        XCTAssertEqual(blocks.map(\.id), ["b1"], "消した行が残らない")
        let notes = try await store.notes(dataSourceID: "ds-1")
        XCTAssertEqual(notes[0].preview, [.text("牛乳")], "カードの冒頭にも残らない")
    }

    /// 取り直しは、日時がもう変わりうる時間を過ぎてから取った1回で終わる。
    func testRecentPageIsRefetchedOnlyUntilItsMinuteHasPassed() async throws {
        let clock = TestClock("2026-12-18T10:05:20Z")
        let engine = makeEngine(clock)
        notion.pages = [
            .init(id: "p1", title: "さっき編集", lastEdited: "2026-12-18T10:05:00.000Z"),
            .init(id: "p2", title: "前に編集", lastEdited: "2026-12-17T10:00:00.000Z"),
        ]
        func bodyRequests(at time: String) async throws -> [String] {
            clock.set(time)
            notion.resetRequests()
            try await engine.sync(dataSourceID: "ds-1")
            return notion.requests.filter { $0.hasPrefix("GET /v1/blocks/") }
        }

        let first = try await bodyRequests(at: "2026-12-18T10:05:20Z")
        XCTAssertEqual(first, ["GET /v1/blocks/p1/children", "GET /v1/blocks/p2/children"])
        let status = try await store.status(dataSourceID: "ds-1")
        XCTAssertTrue(status.isComplete, "取り直す予定があっても、保存済みとして数える")
        let second = try await bodyRequests(at: "2026-12-18T10:06:10Z")
        XCTAssertEqual(second, ["GET /v1/blocks/p1/children"], "まだ変わりうるので、もう一度取る")
        let third = try await bodyRequests(at: "2026-12-18T10:30:00Z")
        XCTAssertEqual(third, ["GET /v1/blocks/p1/children"])
        let fourth = try await bodyRequests(at: "2026-12-18T10:31:00Z")
        XCTAssertEqual(fourth, [], "変わっていなければ、もう取らない")
    }

    /// 直す前の版の保存データも消さずに使い、届いていない編集がありうるページだけ取り直す。
    func testOldStoreRefetchesPagesEditedSinceFirstRelease() async throws {
        seed()
        notion.pages[1].lastEdited = "2026-12-19T09:00:00.000Z"
        try await engine.sync(dataSourceID: "ds-1")
        let url = directory.appendingPathComponent("notes.sqlite")
        do {
            let db = try SQLiteConnection(path: url.path)
            try db.execute("ALTER TABLE pages DROP COLUMN body_unsettled")
        }

        let reopened = try NoteStore(url: url)
        let needing = try await reopened.pagesNeedingBody(dataSourceID: "ds-1")
        XCTAssertEqual(needing.map(\.id), ["p2"], "アプリができる前に編集したページは取り直さない")
        let blocks = try await reopened.blocks(pageID: "p1")
        XCTAssertFalse(blocks.isEmpty)
    }

    private func makeEngine(_ clock: TestClock) -> SyncEngine {
        let client = NotionClient(
            tokenProvider: StaticTokenProvider("ntn_test"),
            transport: notion,
            rateLimiter: RateLimiter(minimumInterval: .zero),
            sleep: { _ in }
        )
        return SyncEngine(client: client, store: store, now: { clock.now })
    }

    func testPagesRemovedInNotionAreDeleted() async throws {
        seed()
        try await engine.sync(dataSourceID: "ds-1")

        notion.pages[1].inTrash = true
        try await engine.sync(dataSourceID: "ds-1")

        let notes = try await store.notes(dataSourceID: "ds-1")
        XCTAssertEqual(notes.map(\.id), ["p1"])
        let blocks = try await store.blocks(pageID: "p2")
        XCTAssertTrue(blocks.isEmpty)
    }

    func testFollowsPaginationForPagesAndBlocks() async throws {
        notion.pageSize = 2
        notion.pages = (1...5).map {
            .init(id: "p\($0)", title: "ノート\($0)", lastEdited: "2026-12-1\($0)T00:00:00.000Z")
        }
        notion.setBody("p1", (1...3).map { .init(id: "x\($0)", type: "paragraph", text: "行\($0)") })

        try await engine.sync(dataSourceID: "ds-1")

        let notes = try await store.notes(dataSourceID: "ds-1")
        XCTAssertEqual(notes.count, 5)
        let blocks = try await store.blocks(pageID: "p1")
        XCTAssertEqual(blocks.map(\.id), ["x1", "x2", "x3"])
    }

    func testDeleteDataSourceAndDeleteAll() async throws {
        seed()
        try await engine.sync(dataSourceID: "ds-1")

        try await store.deleteDataSource("ds-1")
        let afterRemove = try await store.notes(dataSourceID: "ds-1")
        XCTAssertTrue(afterRemove.isEmpty)
        let status = try await store.status(dataSourceID: "ds-1")
        XCTAssertEqual(status, .empty)

        try await engine.sync(dataSourceID: "ds-1")
        try await store.deleteAll()
        let blocks = try await store.blocks(pageID: "p1")
        XCTAssertTrue(blocks.isEmpty)
    }

    private func seedColumns() {
        notion.pages = [.init(id: "p1", title: "カレー", lastEdited: "2026-12-18T10:00:00.000Z")]
        notion.setBody("p1", [
            .init(id: "a", type: "paragraph", text: "はじめに"),
            .init(id: "cl", type: "column_list", children: [
                .init(id: "c1", type: "column", children: [
                    .init(id: "l1", type: "paragraph", text: "2人分"),
                    .init(id: "l2", type: "to_do", text: "玉ねぎ 1個", children: [
                        .init(id: "l3", type: "paragraph", text: "字下げ"),
                    ]),
                ]),
                .init(id: "c2", type: "column", children: [.init(id: "r1", type: "paragraph", text: "4人分")]),
            ]),
            .init(id: "z", type: "paragraph", text: "おわりに"),
        ])
    }

    private let columnsPreview: [PreviewLine] = [
        .text("はじめに"), .text("2人分"), .toDo("玉ねぎ 1個", checked: false), .text("4人分"), .text("おわりに"),
    ]

    func testColumnsAreOpenedLeftToRightInPreview() async throws {
        seedColumns()
        try await engine.sync(dataSourceID: "ds-1")

        let notes = try await store.notes(dataSourceID: "ds-1")
        XCTAssertEqual(notes[0].preview, columnsPreview, "字下げした行は今までどおり冒頭に出さない")
        let blocks = try await store.blocks(pageID: "p1")
        XCTAssertEqual(blocks.map(\.id), ["a", "cl", "z"])
        XCTAssertEqual(blocks[1].children.map(\.id), ["c1", "c2"])
        XCTAssertEqual(blocks[1].children[0].children.map(\.id), ["l1", "l2"])

        // チェックや編集で冒頭を作り直しても、段組みの中身が残る
        try await store.recomputePreview(pageID: "p1")
        let afterCheck = try await store.notes(dataSourceID: "ds-1")
        XCTAssertEqual(afterCheck[0].preview, columnsPreview)
        try await store.recomputeSummary(pageID: "p1")
        let afterEdit = try await store.notes(dataSourceID: "ds-1")
        XCTAssertEqual(afterEdit[0].preview, columnsPreview)
    }

    func testOldStoreGetsColumnsInPreviewWithoutResync() async throws {
        seedColumns()
        try await engine.sync(dataSourceID: "ds-1")
        let url = directory.appendingPathComponent("notes.sqlite")
        do {
            // 段組みを読めなかった版（V6）の保存データに戻す
            let db = try SQLiteConnection(path: url.path)
            try db.execute("UPDATE pages SET preview = NULL; PRAGMA user_version = 6;")
        }

        let reopened = try NoteStore(url: url)
        let notes = try await reopened.notes(dataSourceID: "ds-1")
        XCTAssertEqual(notes[0].preview, columnsPreview, "Notionから取り直さずに出る")
    }

    func testDatesStayMarkedInPreviewAndSearchableAsText() async throws {
        let date = DateMention(start: "2026-06-21")
        notion.pages = [.init(id: "p1", title: "図書館", lastEdited: "2026-12-18T10:00:00.000Z")]
        notion.setBody("p1", [
            .init(id: "a", type: "paragraph", text: date.token),
            .init(id: "b", type: "to_do", text: date.token + " までに返す"),
        ])
        try await engine.sync(dataSourceID: "ds-1")

        let notes = try await store.notes(dataSourceID: "ds-1")
        XCTAssertEqual(notes[0].preview, [.text(date.token), .toDo(date.token + " までに返す", checked: false)])
        let blocks = try await store.blocks(pageID: "p1")
        XCTAssertEqual(blocks[0].block.plainText, "2026-06-21")
    }

    func testStoreSurvivesReopen() async throws {
        seed()
        try await engine.sync(dataSourceID: "ds-1")

        let reopened = try NoteStore(url: directory.appendingPathComponent("notes.sqlite"))
        let notes = try await reopened.notes(dataSourceID: "ds-1")
        XCTAssertEqual(notes.count, 2, "オフラインでも保存分が残る")
    }
}

final class BodySummaryTests: XCTestCase {
    private func block(_ type: String, _ text: String = "") throws -> Block {
        var json: [String: Any] = [
            "id": UUID().uuidString, "type": type, "has_children": false,
            "last_edited_time": "2026-12-01T00:00:00.000Z",
        ]
        json[type] = type == "divider" ? [String: Any]() : ["rich_text": FakeNotion.richText(text)] as [String: Any]
        return try Block.decode(json: JSONSerialization.data(withJSONObject: json))
    }

    func testPreviewSkipsLeadingBlankAndLimitsLines() throws {
        let blocks = try [block("paragraph", "")] + (1...20).map { try block("paragraph", "行\($0)") }
        let preview = BodySummary.preview(of: blocks)
        XCTAssertEqual(preview.count, BodySummary.maxPreviewLines)
        XCTAssertEqual(preview.first, .text("行1"))
    }

    private func toDo(_ text: String, checked: Bool) throws -> Block {
        let json: [String: Any] = [
            "id": UUID().uuidString, "type": "to_do", "has_children": false,
            "last_edited_time": "2026-12-01T00:00:00.000Z",
            "to_do": ["rich_text": FakeNotion.richText(text), "checked": checked] as [String: Any],
        ]
        return try Block.decode(json: JSONSerialization.data(withJSONObject: json))
    }

    func testChecklistPreviewKeepsOpenItemsBehindManyCheckedOnes() throws {
        let done = try (1...20).map { try toDo("済\($0)", checked: true) }
        let open = try (1...20).map { try toDo("まだ\($0)", checked: false) }
        let limit = BodySummary.maxPreviewLines

        let preview = BodySummary.preview(of: done + [try block("paragraph", "")] + open)
        XCTAssertEqual(preview.prefix(limit).last, .toDo("済\(limit)", checked: true), "先頭からの分は本文の順")
        XCTAssertEqual(preview.dropFirst(limit).first, .toDo("まだ1", checked: false))
        XCTAssertEqual(preview.count, limit * 2)

        let mixed = BodySummary.preview(of: done + [try block("paragraph", "メモ")] + open)
        XCTAssertEqual(mixed.count, limit, "文章もあるノートは先頭からだけ")
    }

    func testPreviewSplitsMultilineAndDropsDividers() throws {
        let blocks = try [block("paragraph", "1行目\n2行目"), block("divider"), block("bookmark"), block("quote", "引用")]
        XCTAssertEqual(BodySummary.preview(of: blocks), [.text("1行目"), .text("2行目"), .text("引用")])
    }
}

/// テストで進められる時計。
final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var _now: Date

    init(_ time: String) { _now = Self.date(time) }

    var now: Date { lock.withLock { _now } }

    func set(_ time: String) { lock.withLock { _now = Self.date(time) } }

    private static func date(_ time: String) -> Date { ISO8601DateFormatter().date(from: time)! }
}

/// progress の値を記録する。
final class ProgressRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var _values: [SyncStatus] = []

    var values: [SyncStatus] { lock.withLock { _values } }

    var record: @Sendable (SyncStatus) async -> Void {
        { [self] status in lock.withLock { _values.append(status) } }
    }
}

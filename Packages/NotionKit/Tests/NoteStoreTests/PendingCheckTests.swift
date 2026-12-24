import NotionKit
import XCTest
@testable import NoteStore

final class PendingCheckTests: XCTestCase {
    private var directory: URL!
    private var notion: FakeNotion!
    private var store: NoteStore!
    private var engine: SyncEngine!
    private var sender: PendingSender!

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
        engine = SyncEngine(client: client, store: store)
        sender = PendingSender(client: client, store: store)

        notion.pages = [.init(id: "p1", title: "買い物", lastEdited: "2026-12-18T10:00:00.000Z")]
        notion.setBody("p1", [
            .init(id: "t1", type: "to_do", text: "卵"),
            .init(id: "t2", type: "to_do", text: "牛乳"),
        ])
        try await engine.sync(dataSourceID: "ds-1")
        notion.resetRequests()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func checked(_ blockID: String) async throws -> Bool? {
        let blocks = try await store.blocks(pageID: "p1")
        return blocks.first { $0.id == blockID }.flatMap { NoteStore.checkedValue($0.block) }
    }

    func testToggleAppliesLocallyAndQueues() async throws {
        try await store.toggleCheck(pageID: "p1", blockID: "t1", checked: true)

        let isChecked = try await checked("t1")
        XCTAssertEqual(isChecked, true, "端末の本文はすぐ変わる")
        let pending = try await store.pendingBlockIDs(pageID: "p1")
        XCTAssertEqual(pending, ["t1"])
        let notes = try await store.notes(dataSourceID: "ds-1")
        XCTAssertEqual(notes.first?.preview.first, .toDo("卵", checked: true), "カードの冒頭も変わる")
        XCTAssertTrue(notion.requests.isEmpty, "まだ送らない")
    }

    func testTogglingBackRemovesFromQueue() async throws {
        try await store.toggleCheck(pageID: "p1", blockID: "t1", checked: true)
        try await store.toggleCheck(pageID: "p1", blockID: "t1", checked: false)

        let pending = try await store.pendingChecks()
        XCTAssertTrue(pending.isEmpty)
    }

    func testRepeatedTogglesKeepOnlyTheLast() async throws {
        try await store.toggleCheck(pageID: "p1", blockID: "t1", checked: true)
        try await store.toggleCheck(pageID: "p1", blockID: "t2", checked: true)

        let pending = try await store.pendingChecks()
        XCTAssertEqual(pending.map(\.blockID), ["t1", "t2"], "古い順")
    }

    func testSendsWhenNotionUnchanged() async throws {
        try await store.toggleCheck(pageID: "p1", blockID: "t1", checked: true)

        try await sender.flush()

        XCTAssertTrue(notion.requests.contains("PATCH /v1/blocks/t1"))
        XCTAssertEqual(notion.findBlock("t1")?.checked, true)
        let pending = try await store.pendingChecks()
        XCTAssertTrue(pending.isEmpty)
        let notice = try await store.notice(pageID: "p1")
        XCTAssertNil(notice)
    }

    func testAlreadyDoneInNotionIsNotSentAgain() async throws {
        try await store.toggleCheck(pageID: "p1", blockID: "t1", checked: true)
        notion.updateBlock("t1") { $0.checked = true }

        try await sender.flush()

        XCTAssertFalse(notion.requests.contains("PATCH /v1/blocks/t1"))
        let pending = try await store.pendingChecks()
        XCTAssertTrue(pending.isEmpty)
    }

    func testNotionWinsWhenEditedThere() async throws {
        try await store.toggleCheck(pageID: "p1", blockID: "t1", checked: true)
        notion.updateBlock("t1") { $0.text = "卵（10個入り）" }

        try await sender.flush()

        XCTAssertFalse(notion.requests.contains("PATCH /v1/blocks/t1"), "Notionを優先して送らない")
        let isChecked = try await checked("t1")
        XCTAssertEqual(isChecked, false, "端末をNotionに合わせる")
        let notice = try await store.notice(pageID: "p1")
        XCTAssertEqual(notice, PendingSender.notionWinsNotice)
        try await store.clearNotice(pageID: "p1")
        let cleared = try await store.notice(pageID: "p1")
        XCTAssertNil(cleared)
    }

    func testDeletedBlockIsDroppedAndPageRefetched() async throws {
        try await store.toggleCheck(pageID: "p1", blockID: "t1", checked: true)
        notion.removeBlock("t1")

        try await sender.flush()

        let pending = try await store.pendingChecks()
        XCTAssertTrue(pending.isEmpty)
        let needing = try await store.pagesNeedingBody(dataSourceID: "ds-1")
        XCTAssertEqual(needing.map(\.id), ["p1"], "全文を取り直す")
        let notice = try await store.notice(pageID: "p1")
        XCTAssertEqual(notice, PendingSender.notionWinsNotice)
    }

    func testSyncSendsPendingFirst() async throws {
        try await store.toggleCheck(pageID: "p1", blockID: "t2", checked: true)

        try await engine.sync(dataSourceID: "ds-1")

        XCTAssertEqual(notion.requests.first, "GET /v1/blocks/t2")
        XCTAssertEqual(notion.findBlock("t2")?.checked, true)
    }

    func testPendingSurvivesBodyRefetch() async throws {
        try await store.toggleCheck(pageID: "p1", blockID: "t1", checked: true)
        // 送る前に、Notionで別の行が変わって本文を取り直したとき
        notion.pages[0].lastEdited = "2026-12-19T10:00:00.000Z"
        notion.updateBlock("t2") { $0.text = "牛乳 2本" }
        let rows = try await engine.fetchBlocks(under: "p1", pageID: "p1")
        try await store.saveBody(pageID: "p1", editedTime: Date(), fetchedAt: Date(), blocks: rows)

        let isChecked = try await checked("t1")
        XCTAssertEqual(isChecked, true, "送れていないチェックは消えない")
    }
}

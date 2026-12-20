import NotionKit
import XCTest
@testable import NoteStore

/// 編集を端末に積んで、送る直前にNotionと比べて送る（docs/editing.md 3.2）。
final class EditSenderTests: XCTestCase {
    private var directory: URL!
    private var notion: FakeNotion!
    private var store: NoteStore!
    private var engine: SyncEngine!
    private var sender: EditSender!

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
        sender = EditSender(client: client, store: store)

        notion.pages = [.init(id: "p1", title: "買い物", lastEdited: "2026-12-18T10:00:00.000Z", tags: ["買い物"])]
        notion.setBody("p1", [
            .init(id: "t1", type: "to_do", text: "卵"),
            .init(id: "t2", type: "to_do", text: "牛乳"),
            .init(id: "x1", type: "paragraph", text: "メモ"),
        ])
        try await engine.sync(dataSourceID: "ds-1")
        notion.resetRequests()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func localTexts(_ pageID: String = "p1") async throws -> [String] {
        try await store.blocks(pageID: pageID).map(\.block.plainText)
    }

    private func todo(_ text: String, _ checked: Bool = false) -> EditableBlock {
        EditableBlock(kind: .toDo, text: text, checked: checked)
    }

    // MARK: - 端末に積む

    func testEditsApplyLocallyAndQueue() async throws {
        try await store.updateBlock(pageID: "p1", blockID: "t1", to: todo("卵 2パック"))
        let added = try await store.insertBlock(pageID: "p1", after: "t2", block: todo("豆腐"))
        try await store.deleteBlock(pageID: "p1", blockID: "x1")

        let texts = try await localTexts()
        XCTAssertEqual(texts, ["卵 2パック", "牛乳", "豆腐"])
        XCTAssertTrue(PendingEdit.isLocalID(added))
        let pending = try await store.pendingEdits()
        XCTAssertEqual(pending.count, 3)
        let notes = try await store.notes(dataSourceID: "ds-1")
        XCTAssertEqual(notes.first?.preview.first, .toDo("卵 2パック", checked: false), "カードの冒頭も変わる")
        let editing = try await store.pageIDsWithPendingEdits()
        XCTAssertEqual(editing, ["p1"])
        XCTAssertTrue(notion.requests.isEmpty, "まだ送らない")
    }

    func testCheckThenEditBecomesOneUpdate() async throws {
        try await store.toggleCheck(pageID: "p1", blockID: "t1", checked: true)
        try await store.updateBlock(pageID: "p1", blockID: "t1", to: todo("卵 2パック", true))

        let checks = try await store.pendingChecks()
        XCTAssertTrue(checks.isEmpty, "チェックは編集にまとめる")
        let pending = try await store.pendingEdits()
        XCTAssertEqual(pending, [.updateBlock(.init(blockID: "t1", pageID: "p1", before: todo("卵"), after: todo("卵 2パック", true)))])
    }

    func testDecoratedBlockIsNotEditable() async throws {
        let decorated = try Block.decode(json: JSONSerialization.data(withJSONObject: [
            "object": "block", "id": "d1", "type": "paragraph", "has_children": false,
            "last_edited_time": "2026-12-01T00:00:00.000Z",
            "paragraph": ["rich_text": [[
                "type": "text", "plain_text": "太字", "href": NSNull(),
                "annotations": ["bold": true, "italic": false, "strikethrough": false, "underline": false, "code": false, "color": "default"],
            ]]],
        ] as [String: Any]))
        XCTAssertNil(EditableBlock(decorated), "装飾のある行は今は読むだけ（issue #18）")
    }

    // MARK: - 送る

    func testSendsEditsInOrder() async throws {
        try await store.updateBlock(pageID: "p1", blockID: "t1", to: todo("卵 2パック"))
        let added = try await store.insertBlock(pageID: "p1", after: "t2", block: todo("豆腐"))
        try await store.deleteBlock(pageID: "p1", blockID: "x1")

        try await sender.flush()

        XCTAssertEqual(notion.body(of: "p1").map(\.text), ["卵 2パック", "牛乳", "豆腐"])
        let pending = try await store.pendingEdits()
        XCTAssertTrue(pending.isEmpty)
        let blocks = try await store.blocks(pageID: "p1")
        XCTAssertFalse(blocks.contains { $0.id == added }, "仮のIDは本当のIDに付け替える")
        XCTAssertEqual(blocks.map(\.block.plainText), ["卵 2パック", "牛乳", "豆腐"])
        let position = notion.lastBody("PATCH /v1/blocks/p1/children")?["position"] as? [String: Any]
        XCTAssertEqual(position?["type"] as? String, "after_block", "2026-03-11 の position で位置を指定する")
    }

    func testInsertAfterAnotherNewBlockUsesItsRealID() async throws {
        let first = try await store.insertBlock(pageID: "p1", after: "t2", block: todo("豆腐"))
        try await store.insertBlock(pageID: "p1", after: first, block: todo("納豆"))

        try await sender.flush()

        XCTAssertEqual(notion.body(of: "p1").map(\.text), ["卵", "牛乳", "豆腐", "納豆", "メモ"])
    }

    func testInsertFallsBackWhenAnchorWasDeletedInNotion() async throws {
        try await store.insertBlock(pageID: "p1", after: "t2", block: todo("豆腐"))
        notion.removeBlock("t2")

        try await sender.flush()

        XCTAssertEqual(notion.body(of: "p1").map(\.text), ["卵", "豆腐", "メモ"], "1つ前の、Notionに残っている行の後ろへ")
    }

    func testChangingKindAppendsNewBlockAndDeletesOld() async throws {
        try await store.updateBlock(pageID: "p1", blockID: "x1", to: EditableBlock(kind: .heading2, text: "メモ"))

        try await sender.flush()

        XCTAssertEqual(notion.body(of: "p1").map(\.type), ["to_do", "to_do", "heading_2"])
        let blocks = try await store.blocks(pageID: "p1")
        XCTAssertEqual(blocks.last?.block.type, "heading_2")
        XCTAssertFalse(blocks.contains { $0.id == "x1" })
    }

    func testAlreadySameInNotionIsNotSent() async throws {
        try await store.updateBlock(pageID: "p1", blockID: "t1", to: todo("卵 2パック"))
        notion.updateBlock("t1") { $0.text = "卵 2パック" }

        try await sender.flush()

        XCTAssertFalse(notion.requests.contains("PATCH /v1/blocks/t1"))
        let pending = try await store.pendingEdits()
        XCTAssertTrue(pending.isEmpty)
    }

    func testNotionWinsAndMyTextIsKept() async throws {
        try await store.updateBlock(pageID: "p1", blockID: "t1", to: todo("卵 2パック"))
        notion.updateBlock("t1") { $0.text = "卵（10個入り）" }

        try await sender.flush()

        XCTAssertFalse(notion.requests.contains("PATCH /v1/blocks/t1"), "Notionを優先して送らない")
        let texts = try await localTexts()
        XCTAssertEqual(texts.first, "卵（10個入り）", "端末をNotionに合わせる")
        let kept = try await store.keptEdits(pageID: "p1")
        XCTAssertEqual(kept.map(\.mine), ["卵 2パック"], "自分の文章は残す")
        XCTAssertEqual(kept.first?.notion, "卵（10個入り）")
        let notice = try await store.notice(pageID: "p1")
        XCTAssertEqual(notice, EditSender.notionWinsNotice)
        let merged = try await store.pageIDsWithNotices()
        XCTAssertEqual(merged, ["p1"], "一覧のカードにも印を出す（issue #25）")

        try await store.dismissKeptEdits(pageID: "p1")
        let after = try await store.keptEdits(pageID: "p1")
        XCTAssertTrue(after.isEmpty)
    }

    func testDeleteIsSkippedWhenNotionChanged() async throws {
        try await store.deleteBlock(pageID: "p1", blockID: "x1")
        notion.updateBlock("x1") { $0.text = "メモ（追記あり）" }

        try await sender.flush()

        XCTAssertNotNil(notion.findBlock("x1"), "Notionで書き足したものは消さない")
        let needing = try await store.pagesNeedingBody(dataSourceID: "ds-1")
        XCTAssertEqual(needing.map(\.id), ["p1"], "全文を取り直して端末にも戻す")
        let kept = try await store.keptEdits(pageID: "p1")
        XCTAssertEqual(kept.count, 1)
    }

    func testEditsOfTrashedPageAreDroppedAndKept() async throws {
        try await store.updateBlock(pageID: "p1", blockID: "t1", to: todo("卵 2パック"))
        notion.pages[0].inTrash = true

        try await sender.flush()

        let pending = try await store.pendingEdits()
        XCTAssertTrue(pending.isEmpty)
        XCTAssertFalse(notion.requests.contains("PATCH /v1/blocks/t1"))
        let kept = try await store.keptEdits(pageID: "p1")
        XCTAssertEqual(kept.map(\.mine), ["卵 2パック"])
    }

    func testTitleConflictPrefersNotion() async throws {
        try await store.setTitle(pageID: "p1", title: "週末の買い物")
        notion.pages[0].title = "買い出し"

        try await sender.flush()

        let notes = try await store.notes(dataSourceID: "ds-1")
        XCTAssertEqual(notes.first?.title, "買い出し")
        XCTAssertFalse(notion.requests.contains("PATCH /v1/pages/p1"))
    }

    func testTitleIsSentWhenUnchangedInNotion() async throws {
        try await store.setTitle(pageID: "p1", title: "週末の買い物")

        try await sender.flush()

        XCTAssertEqual(notion.pages[0].title, "週末の買い物")
    }

    func testTagsMergeWithNotion() async throws {
        try await store.setTag(pageID: "p1", propertyID: "tag", option: SelectOption(id: nil, name: "料理", color: .default), on: true)
        // Notion側でも別のタグを足していた
        notion.pages[0].tags = ["買い物", "旅行"]

        try await sender.flush()

        XCTAssertEqual(notion.pages[0].tags, ["買い物", "旅行", "料理"], "両方で足したタグは両方残る")
        let notes = try await store.notes(dataSourceID: "ds-1")
        XCTAssertEqual(notes.first?.tags(propertyID: "tag").map(\.name), ["買い物", "旅行", "料理"])
    }

    func testNewNoteIsCreatedWithBlocksAndTags() async throws {
        let pageID = try await store.createNote(
            dataSourceID: "ds-1", title: "", tagPropertyID: "tag",
            tags: [SelectOption(id: "o2", name: "買い物", color: .green)]
        )
        let first = try await store.insertBlock(pageID: pageID, after: nil, block: todo("キャベツ"))
        try await store.insertBlock(pageID: pageID, after: first, block: todo("にんじん"))
        try await store.setTitle(pageID: pageID, title: "八百屋")

        let before = try await store.notes(dataSourceID: "ds-1")
        XCTAssertEqual(before.first?.id, pageID, "作ったノートは一覧のいちばん上にすぐ出る")
        XCTAssertEqual(before.first?.preview, [.toDo("キャベツ", checked: false), .toDo("にんじん", checked: false)])

        try await sender.flush()

        let created = try XCTUnwrap(notion.pages.first { $0.title == "八百屋" })
        XCTAssertEqual(created.tags, ["買い物"])
        XCTAssertEqual(notion.body(of: created.id).map(\.text), ["キャベツ", "にんじん"])
        let notes = try await store.notes(dataSourceID: "ds-1")
        XCTAssertEqual(notes.first?.id, created.id, "仮のIDは本当のIDに付け替える")
        let blocks = try await store.blocks(pageID: created.id)
        XCTAssertEqual(blocks.map(\.block.plainText), ["キャベツ", "にんじん"])
    }

    func testUnsentNewNoteSurvivesSync() async throws {
        let pageID = try await store.createNote(dataSourceID: "ds-1", title: "下書き", tagPropertyID: nil, tags: [])
        // 作るのに失敗して（送り直しても通らない）送信待ちに残ったまま、同期が最後まで進んだとき
        notion.failNext = (status: 400, code: "validation_error")

        try await engine.sync(dataSourceID: "ds-1")

        let notes = try await store.notes(dataSourceID: "ds-1")
        XCTAssertTrue(notes.contains { $0.id == pageID }, "送れていない新しいノートは同期で消さない")
    }

    func testEmptyNewNoteIsDiscarded() async throws {
        let pageID = try await store.createNote(dataSourceID: "ds-1", title: "", tagPropertyID: nil, tags: [])
        try await store.insertBlock(pageID: pageID, after: nil, block: EditableBlock(kind: .paragraph, text: "  "))

        let discarded = try await store.finishNewNote(pageID: pageID)

        XCTAssertTrue(discarded)
        let notes = try await store.notes(dataSourceID: "ds-1")
        XCTAssertFalse(notes.contains { $0.id == pageID }, "何も書いていなければ作らない")
        let pending = try await store.pendingEdits()
        XCTAssertTrue(pending.isEmpty, "Notionにも送らない")
        try await sender.flush()
        XCTAssertTrue(notion.requests.isEmpty)
    }

    func testNewNoteWithoutTitleUsesFirstLine() async throws {
        let pageID = try await store.createNote(dataSourceID: "ds-1", title: "", tagPropertyID: nil, tags: [])
        let first = try await store.insertBlock(pageID: pageID, after: nil, block: EditableBlock(kind: .paragraph, text: ""))
        try await store.insertBlock(pageID: pageID, after: first, block: todo(String(repeating: "あ", count: 50)))

        let discarded = try await store.finishNewNote(pageID: pageID)

        XCTAssertFalse(discarded)
        try await sender.flush()
        let created = try XCTUnwrap(notion.pages.first { $0.id != "p1" })
        XCTAssertEqual(created.title, String(repeating: "あ", count: 40), "空でない最初の行を40文字まで")
    }

    func testNewNoteIsHeldUntilScreenCloses() async throws {
        let pageID = try await store.createNote(
            dataSourceID: "ds-1", title: "", tagPropertyID: nil, tags: [], holdUntilFinished: true
        )
        try await sender.flush()
        XCTAssertTrue(notion.requests.isEmpty, "書いている間（キーボードを閉じただけ）は作らない")

        try await store.insertBlock(pageID: pageID, after: nil, block: todo("キャベツ"))
        try await store.finishNewNote(pageID: pageID)
        try await sender.flush()
        let created = try XCTUnwrap(notion.pages.first { $0.id != "p1" })
        XCTAssertEqual(created.title, "キャベツ")
    }

    func testNewNoteWithTitleKeepsIt() async throws {
        let pageID = try await store.createNote(dataSourceID: "ds-1", title: "", tagPropertyID: nil, tags: [])
        try await store.setTitle(pageID: pageID, title: "八百屋")
        try await store.finishNewNote(pageID: pageID)
        try await sender.flush()
        XCTAssertEqual(notion.pages.first { $0.id != "p1" }?.title, "八百屋")
    }

    func testOldLocalIDsKeepWorkingAfterSend() async throws {
        let pageID = try await store.createNote(dataSourceID: "ds-1", title: "八百屋", tagPropertyID: nil, tags: [])
        let blockID = try await store.insertBlock(pageID: pageID, after: nil, block: todo("キャベツ"))
        try await sender.flush()

        let realPage = try await store.resolvedID(pageID)
        let realBlock = try await store.resolvedID(blockID)
        XCTAssertFalse(PendingEdit.isLocalID(realPage))
        XCTAssertFalse(PendingEdit.isLocalID(realBlock))

        // 開いたままの画面は古い仮IDのまま書き続ける
        try await store.updateBlock(pageID: pageID, blockID: blockID, to: todo("キャベツ 半分"))
        try await store.insertBlock(pageID: pageID, after: blockID, block: todo("にんじん"))
        try await sender.flush()

        XCTAssertEqual(notion.body(of: realPage).map(\.text), ["キャベツ 半分", "にんじん"])
        let blocks = try await store.blocks(pageID: pageID)
        XCTAssertEqual(blocks.map(\.block.plainText), ["キャベツ 半分", "にんじん"], "古いIDでも読める")
    }

    func testPermissionErrorStopsAndIsReported() async throws {
        try await store.insertBlock(pageID: "p1", after: "t2", block: todo("豆腐"))
        notion.failNext = (status: 403, code: "restricted_resource")

        try await sender.flush()

        let failure = try await store.editFailure()
        XCTAssertEqual(failure, EditSender.missingInsertPermission)
        let pending = try await store.pendingEdits()
        XCTAssertEqual(pending.count, 1, "送れなかった編集は残す")
        let failedPages = try await store.failedEditPageCount()
        XCTAssertEqual(failedPages, 1)
    }

    func testSyncSendsEditsAndThenRefreshes() async throws {
        try await store.updateBlock(pageID: "p1", blockID: "t1", to: todo("卵 2パック"))

        try await engine.sync(dataSourceID: "ds-1")

        XCTAssertEqual(notion.findBlock("t1")?.text, "卵 2パック")
        let texts = try await localTexts()
        XCTAssertEqual(texts.first, "卵 2パック")
    }

    func testPageWithPendingEditsIsNotRefetched() async throws {
        try await store.updateBlock(pageID: "p1", blockID: "t1", to: todo("卵 2パック"))
        try await store.markNeedsRefetch(pageID: "p1")

        let needing = try await store.pagesNeedingBody(dataSourceID: "ds-1")
        XCTAssertTrue(needing.isEmpty, "取り直すと書いたものが消えるので後回し")
    }
}

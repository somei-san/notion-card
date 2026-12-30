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

    // MARK: - コールアウトとコード（docs/editing.md 2.15）

    func testCalloutAndCodeKeepTheirLook() async throws {
        notion.setBody("p1", [
            .init(id: "c1", type: "callout", text: "鍵は受付", extra: Data(#"{"icon":{"type":"emoji","emoji":"🔑"},"color":"red_background"}"#.utf8)),
            .init(id: "c2", type: "callout", text: "地図", extra: Data(#"{"icon":{"type":"external","external":{"url":"https://example.com/a.png"}}}"#.utf8)),
            .init(id: "k1", type: "code", text: "a = 1", extra: Data(#"{"language":"python"}"#.utf8)),
        ])
        notion.pages[0].lastEdited = "2026-12-19T10:00:00.000Z"
        try await engine.sync(dataSourceID: "ds-1")
        for (id, text) in [("c1", "鍵は受付\n2階"), ("c2", "地図2"), ("k1", "a = 1\n\nb = 2")] {
            let stored = try await store.blocks(pageID: "p1").first { $0.block.id == id }
            let block = try XCTUnwrap(EditableBlock(try XCTUnwrap(stored).block))
            try await store.updateBlock(pageID: "p1", blockID: id, to: block.replacingText(with: text))
        }
        _ = try await sender.flush()

        XCTAssertEqual(notion.body(of: "p1").map(\.text), ["鍵は受付\n2階", "地図2", "a = 1\n\nb = 2"])
        XCTAssertEqual(notion.body(of: "p1")[0].extraContent["color"] as? String, "red_background")
        XCTAssertEqual(notion.body(of: "p1")[2].extraContent["language"] as? String, "python")
        let sent = notion.lastBody("PATCH /v1/blocks/c2")?["callout"] as? [String: Any]
        XCTAssertNotNil(sent)
        XCTAssertNil(sent?["icon"], "画像のアイコンには触らない")
        let pending = try await store.pendingEdits()
        XCTAssertTrue(pending.isEmpty)
    }

    func testNewCalloutAndCode() async throws {
        let id = try await store.insertBlock(pageID: "p1", after: "x1", block: EditableBlock(kind: .callout, text: "鍵"))
        try await store.updateBlock(pageID: "p1", blockID: "x1", to: EditableBlock(kind: .paragraph, text: "メモ").converted(to: .code))
        _ = try await sender.flush()

        let body = notion.body(of: "p1").suffix(2)
        XCTAssertEqual(body.map(\.type), ["code", "callout"])
        XCTAssertEqual(body.first?.extraContent["language"] as? String, "plain text", "言語が無いと、Notionが受け付けない")
        XCTAssertEqual(body.last?.extraContent["color"] as? String, "gray_background")
        XCTAssertEqual((body.last?.extraContent["icon"] as? [String: Any])?["emoji"] as? String, "💡")

        // 送ったあとに続けて書いても、Notionと食い違っていることにならない
        try await store.updateBlock(pageID: "p1", blockID: id, to: EditableBlock(kind: .callout, text: "鍵2"))
        _ = try await sender.flush()
        XCTAssertEqual(notion.body(of: "p1").last?.text, "鍵2")
        let kept = try await store.keptEdits(pageID: "p1")
        XCTAssertTrue(kept.isEmpty)
    }

    func testCodeWithCaptionIsReadOnly() throws {
        func code(_ caption: String) throws -> Block {
            try Block.decode(json: Data(#"{"id":"k","type":"code","last_edited_time":"2026-12-01T00:00:00.000Z","code":{"rich_text":[],"language":"swift","caption":\#(caption)}}"#.utf8))
        }
        XCTAssertNotNil(EditableBlock(try code("[]")))
        XCTAssertNil(EditableBlock(try code(#"[{"type":"text","plain_text":"例","href":null,"annotations":{"bold":false,"italic":false,"strikethrough":false,"underline":false,"code":false,"color":"default"}}]"#)))
    }

    /// 前の版が積んだ送信待ちには、枠の見た目が入っていない。
    func testDecodesEditsWithoutBox() throws {
        let old = try JSONDecoder().decode(EditableBlock.self, from: Data(#"{"kind":"quote","text":"a","checked":false}"#.utf8))
        XCTAssertEqual(old, EditableBlock(kind: .quote, text: "a"))
    }

    // MARK: - 端末に積む

    func testTitleIsReadableRightAfterWriting() async throws {
        try await store.setTitle(pageID: "p1", title: "週末の買い物")
        let title = try await store.title(pageID: "p1")
        XCTAssertEqual(title, "週末の買い物")
        let missing = try await store.title(pageID: "none")
        XCTAssertNil(missing)
    }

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

    /// 装飾のある行（issue #18）。`setUp` の最後の行を差し替えて、書ける形で返す。
    private func decorate(_ pieces: [(text: String, bold: Bool, link: String?)]) async throws -> EditableBlock {
        let richText = pieces.map { piece -> [String: Any] in
            [
                "type": "text", "plain_text": piece.text, "href": piece.link as Any? ?? NSNull(),
                "text": ["content": piece.text, "link": piece.link.map { ["url": $0] as Any } ?? NSNull()] as [String: Any],
                "annotations": ["bold": piece.bold, "italic": false, "strikethrough": false,
                                "underline": false, "code": false, "color": "default"] as [String: Any],
            ]
        }
        let data = try JSONSerialization.data(withJSONObject: richText)
        notion.updateBlock("x1") { $0.text = pieces.map(\.text).joined(); $0.decorated = data }
        let raw = try JSONSerialization.data(withJSONObject: [
            "object": "block", "id": "x1", "type": "paragraph", "has_children": false,
            "last_edited_time": "2026-12-01T00:00:00.000Z",
            "paragraph": ["rich_text": richText, "color": "default"] as [String: Any],
        ] as [String: Any])
        try await store.replaceLocalBlock(pageID: "p1", blockID: "x1", json: raw)
        return try XCTUnwrap(EditableBlock(Block.decode(json: raw)))
    }

    private func remoteX1() throws -> [(text: String, bold: Bool, link: String?)] {
        try XCTUnwrap(notion.body(of: "p1").last).richText.map { item in
            (item["plain_text"] as? String ?? "", (item["annotations"] as? [String: Any])?["bold"] as? Bool ?? false, item["href"] as? String)
        }
    }

    func testDecorationSurvivesEditingAndSending() async throws {
        let before = try await decorate([("卵は", false, nil), ("2個", true, nil), ("買う。", false, nil), ("お店", false, "https://example.com/shop")])
        try await store.updateBlock(pageID: "p1", blockID: "x1", to: before.replacingText(with: "卵は12個買う。お店"))
        let stored = try await store.blocks(pageID: "p1").last
        XCTAssertEqual(try EditableBlock(XCTUnwrap(stored).block)?.runs, before.replacingText(with: "卵は12個買う。お店").runs, "端末にも装飾が残る")
        try await sender.flush()

        let remote = try remoteX1()
        XCTAssertEqual(remote.map(\.text), ["卵は1", "2個", "買う。", "お店"])
        XCTAssertEqual(remote.map(\.bold), [false, true, false, false])
        XCTAssertEqual(remote.map(\.link), [nil, nil, nil, "https://example.com/shop"])
        let kept = try await store.keptEdits(pageID: "p1")
        XCTAssertTrue(kept.isEmpty)
    }

    /// 送ったURLの書き方をNotionがそろえて返しても、次の書き換えが競合にならない。
    func testLinkNormalizedByNotionIsNotConflict() async throws {
        let before = try await decorate([("https://example.co", false, "https://example.co")])
        let first = before.replacingText(with: "https://example.com")
        try await store.updateBlock(pageID: "p1", blockID: "x1", to: first)
        try await sender.flush()
        XCTAssertEqual(try remoteX1().map(\.link), ["https://example.com/"])

        try await store.updateBlock(pageID: "p1", blockID: "x1", to: first.replacingText(with: "https://example.com を見る"))
        try await sender.flush()
        XCTAssertEqual(try remoteX1().map(\.text), ["https://example.com", " を見る"])
        let kept = try await store.keptEdits(pageID: "p1")
        XCTAssertTrue(kept.isEmpty)
    }

    /// 文字が同じでも、Notionで装飾が変わっていたら、Notionを優先する。
    func testDecorationChangedInNotionIsConflict() async throws {
        let before = try await decorate([("卵", true, nil)])
        try await store.updateBlock(pageID: "p1", blockID: "x1", to: before.replacingText(with: "卵 2個"))
        notion.updateBlock("x1") { $0.decorated = nil }
        try await sender.flush()
        XCTAssertEqual(notion.body(of: "p1").last?.text, "卵")
        let kept = try await store.keptEdits(pageID: "p1")
        XCTAssertEqual(kept.count, 1)
    }

    func testLineWithDateIsEditableAndKeepsDateWhenSent() async throws {
        let date = DateMention(start: "2026-12-25", end: "2026-12-26")
        notion.updateBlock("x1") { $0.text = date.token + " まで" }
        let raw = try JSONSerialization.data(withJSONObject: [
            "object": "block", "id": "x1", "type": "paragraph", "has_children": false,
            "last_edited_time": "2026-12-01T00:00:00.000Z",
            "paragraph": ["rich_text": FakeNotion.richText(date.token + " まで")],
        ] as [String: Any])
        let before = try XCTUnwrap(EditableBlock(Block.decode(json: raw)))
        XCTAssertEqual(before.text, date.token + " まで")
        XCTAssertEqual(before.plainText, "2026-12-25 → 2026-12-26 まで")
        try await store.replaceLocalBlock(pageID: "p1", blockID: "x1", json: raw)

        try await store.updateBlock(pageID: "p1", blockID: "x1", to: EditableBlock(kind: .paragraph, text: date.token + " までに返す"))
        let local = try await localTexts()
        XCTAssertEqual(local.last, "2026-12-25 → 2026-12-26 までに返す")
        try await sender.flush()

        XCTAssertEqual(notion.body(of: "p1").last?.text, date.token + " までに返す", "終わりの日も残る")
        let pending = try await store.pendingEdits()
        XCTAssertTrue(pending.isEmpty)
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

    // MARK: - 字下げした行（issue #44）

    /// t1 の下に、c1（段落）と c2（ToDo）を字下げする。
    private func syncNested() async throws {
        notion.setBody("p1", [
            .init(id: "t1", type: "bulleted_list_item", text: "野菜", children: [
                .init(id: "c1", type: "paragraph", text: "玉ねぎ"),
                .init(id: "c2", type: "to_do", text: "にんじん"),
            ]),
            .init(id: "t2", type: "to_do", text: "牛乳"),
        ])
        notion.pages[0].lastEdited = "2026-12-18T11:00:00.000Z"
        try await engine.sync(dataSourceID: "ds-1")
        notion.resetRequests()
    }

    private func localChildren(_ blockID: String) async throws -> [String] {
        try await store.blocks(pageID: "p1").first { $0.id == blockID }?.children.map(\.block.plainText) ?? []
    }

    func testNestedLinesCanBeEditedAddedAndDeleted() async throws {
        try await syncNested()
        try await store.updateBlock(pageID: "p1", blockID: "c1", to: EditableBlock(kind: .paragraph, text: "玉ねぎ 2個"))
        let first = try await store.insertBlock(pageID: "p1", after: "c1", block: EditableBlock(kind: .paragraph, text: "じゃがいも"))
        try await store.insertBlock(pageID: "p1", after: first, block: todo("なす"))
        try await store.deleteBlock(pageID: "p1", blockID: "c2")

        let expected = ["玉ねぎ 2個", "じゃがいも", "なす"]
        var local = try await localChildren("t1")
        XCTAssertEqual(local, expected, "同じ字下げで足す")

        try await sender.flush()

        XCTAssertEqual(notion.findBlock("t1")?.children.map(\.text), expected)
        XCTAssertEqual(notion.body(of: "p1").map(\.text), ["野菜", "牛乳"], "ページのすぐ下には足さない")
        local = try await localChildren("t1")
        XCTAssertEqual(local, expected)
        let pending = try await store.pendingEdits()
        XCTAssertTrue(pending.isEmpty)
    }

    func testChangingKindOfNestedLineKeepsItsPlace() async throws {
        try await syncNested()
        try await store.updateBlock(pageID: "p1", blockID: "c1", to: todo("玉ねぎ"))

        try await sender.flush()

        XCTAssertEqual(notion.findBlock("t1")?.children.map(\.type), ["to_do", "to_do"])
        XCTAssertEqual(notion.findBlock("t1")?.children.map(\.text), ["玉ねぎ", "にんじん"])
        XCTAssertEqual(notion.body(of: "p1").count, 2)
    }

    /// 段組みの中の行を書き換え・足し・消し・種類を変えても、同じ列に残る。
    func testLinesInColumnsStayInTheirColumn() async throws {
        notion.setBody("p1", [
            .init(id: "cl", type: "column_list", children: [
                .init(id: "left", type: "column", children: [.init(id: "l1", type: "paragraph", text: "会場")]),
                .init(id: "right", type: "column", children: [
                    .init(id: "r1", type: "paragraph", text: "案内"), .init(id: "r2", type: "paragraph", text: "名札"),
                ]),
            ]),
        ])
        notion.pages[0].lastEdited = "2026-12-18T11:00:00.000Z"
        try await engine.sync(dataSourceID: "ds-1")

        try await store.updateBlock(pageID: "p1", blockID: "l1", to: todo("会場を探す"))
        try await store.insertBlock(pageID: "p1", after: "l1", block: todo("予約する"))
        try await store.updateBlock(pageID: "p1", blockID: "r1", to: EditableBlock(kind: .paragraph, text: "案内を送る"))
        try await store.deleteBlock(pageID: "p1", blockID: "r2")
        try await sender.flush()

        XCTAssertEqual(notion.body(of: "p1").map(\.type), ["column_list"], "ページのすぐ下には足さない")
        XCTAssertEqual(notion.findBlock("left")?.children.map(\.text), ["会場を探す", "予約する"])
        XCTAssertEqual(notion.findBlock("left")?.children.map(\.type), ["to_do", "to_do"])
        XCTAssertEqual(notion.findBlock("right")?.children.map(\.text), ["案内を送る"])
        let pending = try await store.pendingEdits()
        XCTAssertTrue(pending.isEmpty)
        let kept = try await store.keptEdits(pageID: "p1")
        XCTAssertTrue(kept.isEmpty)
    }

    func testKindOfLineWithNestedLinesIsNotChanged() async throws {
        try await syncNested()
        try await store.updateBlock(pageID: "p1", blockID: "t1", to: todo("野菜"))
        let pending = try await store.pendingEdits()
        XCTAssertTrue(pending.isEmpty, "種類を変えると、Notionで子ブロックごと消えてしまう")
    }

    func testNestedLinesAddedInNotionAreNotDeletedWithParent() async throws {
        try await store.updateBlock(pageID: "p1", blockID: "t1", to: EditableBlock(kind: .paragraph, text: "卵"))
        try await store.deleteBlock(pageID: "p1", blockID: "t2")
        for id in ["t1", "t2"] {
            notion.updateBlock(id) { $0.children = [.init(id: "n-\(id)", type: "paragraph", text: "Notionで足した")] }
        }

        try await sender.flush()

        XCTAssertNotNil(notion.findBlock("n-t1"), "種類の変更で子を消さない")
        XCTAssertNotNil(notion.findBlock("n-t2"), "削除で子を消さない")
        let pending = try await store.pendingEdits()
        XCTAssertTrue(pending.isEmpty)
    }

    func testNestedLineIsKeptWhenParentWasDeletedInNotion() async throws {
        try await syncNested()
        try await store.insertBlock(pageID: "p1", after: "c2", block: todo("なす"))
        notion.removeBlock("t1")

        try await sender.flush()

        XCTAssertEqual(notion.body(of: "p1").map(\.text), ["牛乳"])
        let kept = try await store.keptEdits(pageID: "p1")
        XCTAssertEqual(kept.map(\.mine), ["なす"], "書いた文章は残す")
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

    // MARK: - 開いたまま送る

    private func newOpenNote() async throws -> String {
        try await store.createNote(
            dataSourceID: "ds-1", title: "", tagPropertyID: "tag", tags: [], holdUntilFinished: true
        )
    }

    private var created: FakeNotion.Page? { notion.pages.first { $0.id != "p1" } }

    func testNewNoteIsSentWhileOpenOnceSomethingIsWritten() async throws {
        let pageID = try await newOpenNote()
        let line = try await store.insertBlock(pageID: pageID, after: nil, block: todo(""))
        try await sender.flush()
        XCTAssertTrue(notion.requests.isEmpty, "何も書いていないうちは作らない")

        try await store.updateBlock(pageID: pageID, blockID: line, to: todo("かに"))
        try await sender.flush()
        let page = try XCTUnwrap(created, "開いたままでも作る")
        XCTAssertEqual(notion.body(of: page.id).map(\.text), ["かに"])
        let pending = try await store.pendingEdits()
        XCTAssertTrue(pending.isEmpty)

        // 続きを書いて閉じる：同じページに足され、タイトルが入る
        try await store.insertBlock(pageID: pageID, after: line, block: todo("ごはん"))
        try await store.finishNewNote(pageID: pageID)
        try await sender.flush()
        XCTAssertEqual(notion.pages.count, 2, "ページは1つだけ")
        XCTAssertEqual(created?.title, "かに")
        XCTAssertEqual(notion.body(of: page.id).map(\.text), ["かに", "ごはん"])
    }

    /// 新しいノートを開いたままアプリが終了し、次に起動したとき。
    private func reopenStore() throws {
        store = try NoteStore(url: directory.appendingPathComponent("notes.sqlite"))
        let client = NotionClient(
            tokenProvider: StaticTokenProvider("ntn_test"),
            transport: notion,
            rateLimiter: RateLimiter(minimumInterval: .zero),
            sleep: { _ in }
        )
        sender = EditSender(client: client, store: store)
    }

    func testBlankNewNoteLeftOpenIsDiscardedOnNextLaunch() async throws {
        let pageID = try await newOpenNote()
        try await store.insertBlock(pageID: pageID, after: nil, block: EditableBlock(kind: .paragraph, text: ""))

        // 一覧を出すより先に送り始めても、Notionに作らない
        try reopenStore()
        try await sender.flush()

        XCTAssertNil(created)
        let notes = try await store.notes(dataSourceID: "ds-1")
        XCTAssertEqual(notes.map(\.id), ["p1"], "一覧にも残らない")
        let pending = try await store.pendingEdits()
        XCTAssertTrue(pending.isEmpty)
    }

    func testWrittenNewNoteLeftOpenIsKeptOnNextLaunch() async throws {
        let pageID = try await newOpenNote()
        try await store.insertBlock(pageID: pageID, after: nil, block: todo("かに"))

        try reopenStore()
        let notes = try await store.notes(dataSourceID: "ds-1")
        XCTAssertEqual(notes.first?.title, "かに", "閉じたときと同じく、1行目をタイトルにする")
        try await sender.flush()

        let page = try XCTUnwrap(created)
        XCTAssertEqual(page.title, "かに")
        XCTAssertEqual(notion.body(of: page.id).map(\.text), ["かに"])
    }

    func testBlankNewNoteDoesNotBlockOtherPages() async throws {
        _ = try await newOpenNote()
        try await store.setTitle(pageID: "p1", title: "新しい題")
        try await sender.flush()
        XCTAssertEqual(notion.pages.first { $0.id == "p1" }?.title, "新しい題")
        XCTAssertNil(created)
    }

    func testTypingWhileBlockIsBeingAddedIsNotLost() async throws {
        let line = try await store.insertBlock(pageID: "p1", after: "t2", block: todo("か"))
        let longer = todo("かに")
        notion.during["PATCH /v1/blocks/p1/children"] = { [store] in
            try await store!.updateBlock(pageID: "p1", blockID: line, to: longer)
        }
        try await sender.flush()

        XCTAssertEqual(notion.body(of: "p1").filter { $0.text.hasPrefix("か") }.map(\.text), ["かに"])
        let local = try await store.blocks(pageID: "p1").map(\.block.plainText)
        XCTAssertTrue(local.contains("かに"))
        XCTAssertFalse(local.contains("か"))
        let kept = try await store.keptEdits(pageID: "p1")
        XCTAssertTrue(kept.isEmpty, "自分の書き足しは競合にしない")
    }

    func testRemovingLineWhileItIsBeingAddedRemovesItInNotion() async throws {
        let line = try await store.insertBlock(pageID: "p1", after: "t2", block: todo("かに"))
        notion.during["PATCH /v1/blocks/p1/children"] = { [store] in
            try await store!.deleteBlock(pageID: "p1", blockID: line)
        }
        try await sender.flush()
        XCTAssertFalse(notion.body(of: "p1").contains { $0.text == "かに" })
    }

    func testTitleAndTagChangedWhilePageIsBeingCreated() async throws {
        let pageID = try await newOpenNote()
        try await store.setTitle(pageID: pageID, title: "八百")
        notion.during["POST /v1/pages"] = { [store] in
            try await store!.setTitle(pageID: pageID, title: "八百屋")
            try await store!.setTag(pageID: pageID, propertyID: "tag",
                                    option: SelectOption(id: nil, name: "買い物", color: .default), on: true)
        }
        try await sender.flush()
        XCTAssertEqual(created?.title, "八百屋")
        XCTAssertEqual(created?.tags, ["買い物"])
        XCTAssertEqual(notion.pages.count, 2)
    }

    func testSecondSenderDoesNotSendTheSameEditTwice() async throws {
        let pageID = try await newOpenNote()
        try await store.setTitle(pageID: pageID, title: "八百屋")
        notion.during["POST /v1/pages"] = { [sender] in try await sender!.flush() }
        try await sender.flush()
        XCTAssertEqual(notion.requests.filter { $0 == "POST /v1/pages" }.count, 1)
    }

    func testCancellingDoesNotInterruptARequest() async throws {
        let pageID = try await newOpenNote()
        try await store.setTitle(pageID: pageID, title: "八百屋")
        let task = Task { [sender] in try await sender!.flush() }
        notion.during["POST /v1/pages"] = {
            task.cancel()
            try Task.checkCancellation()
        }
        _ = try? await task.value
        try await sender.flush()
        XCTAssertEqual(notion.requests.filter { $0 == "POST /v1/pages" }.count, 1)
        XCTAssertEqual(notion.pages.count, 2)
    }

    func testNoteErasedAfterSendingIsTrashedOnClose() async throws {
        let pageID = try await newOpenNote()
        let line = try await store.insertBlock(pageID: pageID, after: nil, block: todo("かに"))
        try await sender.flush()
        try await store.updateBlock(pageID: pageID, blockID: line, to: todo(""))

        let discarded = try await store.finishNewNote(pageID: pageID)
        try await sender.flush()

        XCTAssertTrue(discarded)
        XCTAssertEqual(created?.inTrash, true)
        let pending = try await store.pendingEdits()
        XCTAssertTrue(pending.isEmpty)
    }

    func testErasedNoteIsKeptWhenNotionHasText() async throws {
        let pageID = try await newOpenNote()
        let line = try await store.insertBlock(pageID: pageID, after: nil, block: todo("かに"))
        try await sender.flush()
        try await store.updateBlock(pageID: pageID, blockID: line, to: todo(""))
        let page = try XCTUnwrap(created)
        notion.setBody(page.id, notion.body(of: page.id) + [.init(id: "extra", type: "paragraph", text: "Notionで書いた")])

        try await store.finishNewNote(pageID: pageID)
        try await sender.flush()
        XCTAssertEqual(created?.inTrash, false)
    }

    func testConflictWaitsUntilKeyboardCloses() async throws {
        await store.setEditingPage("p1")
        try await store.updateBlock(pageID: "p1", blockID: "t1", to: todo("自分の文章"))
        notion.updateBlock("t1") { $0.text = "Notionの文章" }

        try await sender.flush()
        var texts = try await store.blocks(pageID: "p1").map(\.block.plainText)
        XCTAssertTrue(texts.contains("自分の文章"), "書いている間は端末の内容を変えない")
        XCTAssertEqual(notion.findBlock("t1")?.text, "Notionの文章")

        await store.setEditingPage(nil)
        try await sender.flush()
        texts = try await store.blocks(pageID: "p1").map(\.block.plainText)
        XCTAssertTrue(texts.contains("Notionの文章"))
        let kept = try await store.keptEdits(pageID: "p1")
        XCTAssertEqual(kept.map(\.mine), ["自分の文章"])
    }

    func testSyncDoesNotReplacePageBeingEdited() async throws {
        await store.setEditingPage("p1")
        notion.pages[0].lastEdited = "2026-12-22T10:00:00.000Z"
        notion.updateBlock("t1") { $0.text = "Notionの文章" }
        try await engine.sync(dataSourceID: "ds-1")
        var texts = try await store.blocks(pageID: "p1").map(\.block.plainText)
        XCTAssertFalse(texts.contains("Notionの文章"))

        await store.setEditingPage(nil)
        try await engine.sync(dataSourceID: "ds-1")
        texts = try await store.blocks(pageID: "p1").map(\.block.plainText)
        XCTAssertTrue(texts.contains("Notionの文章"))
    }

    func testFailedUpdateStaysQueued() async throws {
        try await store.updateBlock(pageID: "p1", blockID: "t1", to: todo("書いた"))
        notion.during["PATCH /v1/blocks/t1"] = { throw URLError(.networkConnectionLost) }
        _ = try? await sender.flush()
        let pending = try await store.pendingEdits()
        XCTAssertEqual(pending.count, 1, "通信に失敗しても、書いたものは送信待ちに残る")
        try await sender.flush()
        XCTAssertEqual(notion.findBlock("t1")?.text, "書いた")
    }

    func testLineKeepsWorkingAfterKindChange() async throws {
        try await store.updateBlock(pageID: "p1", blockID: "t1", to: EditableBlock(kind: .paragraph, text: "本文に"))
        try await sender.flush()
        // 開いたままの画面は、付け替わる前のIDで書き続ける
        try await store.updateBlock(pageID: "p1", blockID: "t1", to: EditableBlock(kind: .paragraph, text: "本文に変えた"))
        try await sender.flush()
        XCTAssertNil(notion.findBlock("t1"))
        XCTAssertTrue(notion.body(of: "p1").contains { $0.text == "本文に変えた" })
    }

    func testPageCreatedWhileListingIsNotDeleted() async throws {
        let pageID = try await newOpenNote()
        try await store.setTitle(pageID: pageID, title: "八百屋")
        try await sender.flush()
        // Notionの一覧にまだ出てこない（作成時刻は 2026-12-01T00:00）
        let real = try await store.resolvedID(pageID)
        let createdAt = ISO8601DateFormatter().date(from: "2026-12-01T00:00:30Z")!
        try await store.deletePages(dataSourceID: "ds-1", keeping: ["p1"], listedAt: createdAt)
        var ids = try await store.allPageIDs()
        XCTAssertTrue(ids.contains(real))

        try await store.deletePages(dataSourceID: "ds-1", keeping: ["p1"], listedAt: createdAt.addingTimeInterval(600))
        ids = try await store.allPageIDs()
        XCTAssertFalse(ids.contains(real), "あとの一覧にも無ければ消す")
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

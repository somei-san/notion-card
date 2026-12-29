@testable import NotionKit
import XCTest
@testable import NoteStore

/// 並び替え（docs/editing.md 2.6、issue #58）。
final class MoveBlockTests: XCTestCase {
    private var directory: URL!
    private var notion: FakeNotion!
    private var store: NoteStore!
    private var sender: EditSender!
    private var engine: SyncEngine!
    private var checks: PendingSender!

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
        checks = PendingSender(client: client, store: store)
        notion.pages = [.init(id: "p1", title: "買い物", lastEdited: "2026-12-18T10:00:00.000Z")]
        notion.setBody("p1", ["卵", "牛乳", "パン", "トマト"].enumerated().map {
            .init(id: "t\($0.offset + 1)", type: "to_do", text: $0.element)
        })
        try await engine.sync(dataSourceID: "ds-1")
        notion.resetRequests()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private var remote: [String] { notion.body(of: "p1").map(\.text) }

    private func local() async throws -> [String] {
        try await store.blocks(pageID: "p1").map(\.block.plainText)
    }

    private func pendingCount() async throws -> Int { try await store.pendingEdits().count }

    func testMovesLocallyThenInNotion() async throws {
        try await store.moveBlock(pageID: "p1", blockID: "t4", after: "t1")
        var texts = try await local()
        XCTAssertEqual(texts, ["卵", "トマト", "牛乳", "パン"])
        XCTAssertTrue(notion.requests.isEmpty)

        try await sender.flush()

        XCTAssertEqual(remote, ["卵", "トマト", "牛乳", "パン"])
        texts = try await local()
        XCTAssertEqual(texts, remote)
        XCTAssertEqual(notion.body(of: "p1").map(\.id).filter { $0.hasPrefix("t") }, ["t1", "t2", "t3"], "動かした行だけ作り直す")
        let count = try await pendingCount()
        XCTAssertEqual(count, 0)
        let resolved = try await store.resolvedID("t4")
        let ids = try await store.blocks(pageID: "p1").map(\.id)
        XCTAssertEqual(resolved, ids[1], "開いている画面は元のIDのまま使える")
        // 足してから消す（途中で止まっても行が無くならない）
        let writes = notion.requests.filter { !$0.hasPrefix("GET") }
        XCTAssertEqual(writes, ["PATCH /v1/blocks/p1/children", "DELETE /v1/blocks/t4"])
    }

    // MARK: - 消した行を戻す（issue #149）

    func testRestoreBeforeSendingKeepsTheBlock() async throws {
        let milk = EditableBlock(kind: .toDo, text: "牛乳 2本")
        try await store.updateBlock(pageID: "p1", blockID: "t2", to: milk)
        try await store.deleteBlock(pageID: "p1", blockID: "t2")
        let newID = NoteStore.newLocalID()
        try await store.restoreBlock(pageID: "p1", deletedID: "t2", as: newID, block: milk, under: nil, after: "t1")
        let texts = try await local()
        XCTAssertEqual(texts, ["卵", "牛乳 2本", "パン", "トマト"])
        // 戻した行は、画面で振ったIDのまま続けて書ける
        try await store.updateBlock(pageID: "p1", blockID: newID, to: EditableBlock(kind: .toDo, text: "牛乳 3本"))

        try await sender.flush()

        XCTAssertEqual(remote, ["卵", "牛乳 3本", "パン", "トマト"])
        XCTAssertEqual(notion.body(of: "p1").map(\.id), ["t1", "t2", "t3", "t4"], "消していないので、作り直さない")
        let kept = try await store.keptEdits(pageID: "p1")
        XCTAssertTrue(kept.isEmpty)
    }

    func testRestoreAfterSendingMakesItAgain() async throws {
        try await store.deleteBlock(pageID: "p1", blockID: "t1")
        try await sender.flush()
        XCTAssertEqual(remote, ["牛乳", "パン", "トマト"])
        let newID = NoteStore.newLocalID()
        try await store.restoreBlock(pageID: "p1", deletedID: "t1", as: newID, block: EditableBlock(kind: .toDo, text: "卵"),
                                     under: nil, after: nil)
        try await sender.flush()
        XCTAssertEqual(remote, ["卵", "牛乳", "パン", "トマト"])
        let texts = try await local()
        XCTAssertEqual(texts, remote)
    }

    func testRestoreLineThatWasNeverSent() async throws {
        let id = NoteStore.newLocalID(), again = NoteStore.newLocalID()
        let block = EditableBlock(kind: .toDo, text: "豆腐")
        try await store.insertBlock(pageID: "p1", after: "t2", block: block, id: id)
        try await store.deleteBlock(pageID: "p1", blockID: id)
        try await store.restoreBlock(pageID: "p1", deletedID: id, as: again, block: block, under: nil, after: "t2")
        try await sender.flush()
        XCTAssertEqual(remote, ["卵", "牛乳", "豆腐", "パン", "トマト"])
    }

    func testMovesToTopAndDown() async throws {
        try await store.moveBlock(pageID: "p1", blockID: "t3", after: nil)
        try await store.moveBlock(pageID: "p1", blockID: "t1", after: "t4")
        try await sender.flush()
        XCTAssertEqual(remote, ["パン", "牛乳", "トマト", "卵"])
        let texts = try await local()
        XCTAssertEqual(texts, remote)
    }

    func testMovingBackSendsNothing() async throws {
        try await store.moveBlock(pageID: "p1", blockID: "t4", after: "t1")
        try await store.moveBlock(pageID: "p1", blockID: "t4", after: "t2")
        var count = try await pendingCount()
        XCTAssertEqual(count, 1, "続けて動かした分は1回にまとめる")
        try await store.moveBlock(pageID: "p1", blockID: "t4", after: "t3")
        count = try await pendingCount()
        XCTAssertEqual(count, 0, "元の場所に戻したら作り直さない")
    }

    func testLinesPlacedAfterMovedLineKeepTheirPlace() async throws {
        try await store.moveBlock(pageID: "p1", blockID: "t4", after: nil)
        try await store.insertBlock(pageID: "p1", after: "t4", block: EditableBlock(kind: .toDo, text: "豆腐"))
        try await store.moveBlock(pageID: "p1", blockID: "t4", after: "t2")
        try await store.moveBlock(pageID: "p1", blockID: "t1", after: "t4")
        let texts = try await local()
        XCTAssertEqual(texts, ["豆腐", "牛乳", "トマト", "卵", "パン"])
        try await sender.flush()
        XCTAssertEqual(remote, texts)
    }

    /// 足す・消す・動かす・書き換えるを混ぜても、送ったあとのNotionが端末と同じになる。
    func testRandomOperationsMatchNotion() async throws {
        var seed: UInt64 = 7
        func random(_ n: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 33) % UInt64(n))
        }
        for round in 0..<60 {
            for step in 0..<(1 + random(7)) {
                let ids = try await store.blocks(pageID: "p1").map(\.id)
                let anchor = random(ids.count + 1)
                let after = anchor == 0 ? nil : ids[anchor - 1]
                switch random(6) {
                case 0:
                    try await store.insertBlock(pageID: "p1", after: after, block: EditableBlock(kind: .toDo, text: "新\(round)-\(step)"))
                case 1 where ids.count > 2:
                    try await store.deleteBlock(pageID: "p1", blockID: ids[random(ids.count)])
                case 2 where !ids.isEmpty:
                    try await store.updateBlock(pageID: "p1", blockID: ids[random(ids.count)],
                                                to: EditableBlock(kind: .toDo, text: "変\(round)-\(step)"))
                default:
                    guard !ids.isEmpty else { continue }
                    try await store.moveBlock(pageID: "p1", blockID: ids[random(ids.count)], after: after)
                }
            }
            let expected = try await local()
            try await sender.flush()
            XCTAssertEqual(remote, expected, "round \(round)")
            let after = try await local()
            XCTAssertEqual(after, expected, "round \(round)")
        }
    }

    // MARK: - 字下げの上げ下げ（issue #150）

    /// 「卵(牛乳(パン))」のように、中の行をかっこに入れて並べる。
    private func outline(_ blocks: [StoredBlock]) -> String {
        blocks.map { $0.block.plainText + ($0.children.isEmpty ? "" : "(\(outline($0.children)))") }.joined(separator: " ")
    }

    private func outline(_ blocks: [FakeNotion.FakeBlock]) -> String {
        blocks.map { $0.text + ($0.children.isEmpty ? "" : "(\(outline($0.children)))") }.joined(separator: " ")
    }

    func testMovesIntoAndOutOfAnotherLine() async throws {
        try await store.moveBlock(pageID: "p1", blockID: "t2", under: "t1", after: nil)
        try await store.moveBlock(pageID: "p1", blockID: "t3", under: "t1", after: "t2")
        var shown = outline(try await store.blocks(pageID: "p1"))
        XCTAssertEqual(shown, "卵(牛乳 パン) トマト")
        try await sender.flush()
        XCTAssertEqual(outline(notion.body(of: "p1")), shown)

        // 戻す：上の行を外へ出し、下の行はその中へ
        try await store.moveBlock(pageID: "p1", blockID: "t2", after: "t1")
        try await store.moveBlock(pageID: "p1", blockID: "t3", under: "t2", after: nil)
        shown = outline(try await store.blocks(pageID: "p1"))
        XCTAssertEqual(shown, "卵 牛乳(パン) トマト")
        try await sender.flush()
        XCTAssertEqual(outline(notion.body(of: "p1")), shown)
        let count = try await pendingCount()
        XCTAssertEqual(count, 0)
    }

    func testIndentAndBackSendsNothing() async throws {
        try await store.moveBlock(pageID: "p1", blockID: "t2", under: "t1", after: nil)
        try await store.moveBlock(pageID: "p1", blockID: "t2", after: "t1")
        let count = try await pendingCount()
        XCTAssertEqual(count, 0, "元の字下げに戻したら作り直さない")
    }

    func testIndentingUnsentLineOnlyChangesWhereItIsAdded() async throws {
        let id = try await store.insertBlock(pageID: "p1", after: "t1", block: EditableBlock(kind: .toDo, text: "6個"))
        try await store.moveBlock(pageID: "p1", blockID: id, under: "t1", after: nil)
        try await sender.flush()
        XCTAssertEqual(outline(notion.body(of: "p1")), "卵(6個) 牛乳 パン トマト")
        XCTAssertFalse(notion.requests.contains { $0.hasPrefix("DELETE") }, "作り直さない")
    }

    func testOldParentCanBeDeletedAfterLineMovesOut() async throws {
        try await store.moveBlock(pageID: "p1", blockID: "t2", under: "t1", after: nil)
        try await sender.flush()
        try await store.moveBlock(pageID: "p1", blockID: "t2", after: "t1")
        try await store.deleteBlock(pageID: "p1", blockID: "t1")
        try await sender.flush()
        XCTAssertEqual(remote, ["牛乳", "パン", "トマト"])
        let kept = try await store.keptEdits(pageID: "p1")
        XCTAssertTrue(kept.isEmpty)
    }

    func testCannotMoveIntoItself() async throws {
        try await store.moveBlock(pageID: "p1", blockID: "t2", under: "t1", after: nil)
        try await store.moveBlock(pageID: "p1", blockID: "t1", under: "t2", after: nil)
        let shown = outline(try await store.blocks(pageID: "p1"))
        XCTAssertEqual(shown, "卵(牛乳) パン トマト")
    }

    func testNewParentDeletedInNotion() async throws {
        try await store.moveBlock(pageID: "p1", blockID: "t2", under: "t1", after: nil)
        notion.removeBlock("t1")
        try await sender.flush()
        XCTAssertEqual(remote, ["牛乳", "パン", "トマト"], "動かす先が消えていたら、元の場所に残す")
        let needing = try await store.pagesNeedingBody(dataSourceID: "ds-1")
        XCTAssertEqual(needing.map(\.id), ["p1"])
    }

    /// 字下げの上げ下げに、足す・消す・書き換えるを混ぜても、送ったあとのNotionが端末と同じになる。
    func testRandomNestedOperationsMatchNotion() async throws {
        var seed: UInt64 = 11
        func random(_ n: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 33) % UInt64(n))
        }
        func flat(_ blocks: [StoredBlock], parent: String?, depth: Int) -> [(block: StoredBlock, parent: String?, depth: Int)] {
            blocks.flatMap { [($0, parent, depth)] + flat($0.children, parent: $0.id, depth: depth + 1) }
        }
        func height(_ block: StoredBlock) -> Int { (block.children.map(height).max() ?? -1) + 1 }
        for round in 0..<80 {
            for step in 0..<(1 + random(7)) {
                let all = flat(try await store.blocks(pageID: "p1"), parent: nil, depth: 0)
                guard !all.isEmpty else {
                    try await store.insertBlock(pageID: "p1", after: nil, block: EditableBlock(kind: .toDo, text: "新\(round)-\(step)"))
                    continue
                }
                let item = all[random(all.count)]
                switch random(6) {
                case 0:
                    try await store.insertBlock(pageID: "p1", after: item.block.id,
                                                block: EditableBlock(kind: .toDo, text: "新\(round)-\(step)"))
                case 1 where all.count > 2 && item.block.children.isEmpty:
                    try await store.deleteBlock(pageID: "p1", blockID: item.block.id)
                case 2:
                    try await store.updateBlock(pageID: "p1", blockID: item.block.id,
                                                to: EditableBlock(kind: .toDo, text: "変\(round)-\(step)"))
                default:
                    // 写せる深さ（中に2段）を超えないように
                    let target = random(4) == 0 ? nil : all[random(all.count)]
                    if let target, target.depth + 1 + height(item.block) > 2 { continue }
                    let siblings = all.filter { $0.parent == target?.block.id && $0.block.id != item.block.id }
                    let anchor = random(siblings.count + 1)
                    try await store.moveBlock(pageID: "p1", blockID: item.block.id, under: target?.block.id,
                                              after: anchor == 0 ? nil : siblings[anchor - 1].block.id)
                }
            }
            let expected = outline(try await store.blocks(pageID: "p1"))
            try await sender.flush()
            XCTAssertEqual(outline(notion.body(of: "p1")), expected, "round \(round)")
            let after = outline(try await store.blocks(pageID: "p1"))
            XCTAssertEqual(after, expected, "round \(round)")
        }
    }

    func testTextAndCheckWrittenAroundMoveAreKept() async throws {
        try await store.updateBlock(pageID: "p1", blockID: "t4", to: EditableBlock(kind: .toDo, text: "ミニトマト"))
        try await store.moveBlock(pageID: "p1", blockID: "t4", after: nil)
        notion.during["PATCH /v1/blocks/p1/children"] = { [store] in
            try await store!.updateBlock(pageID: "p1", blockID: "t4", to: EditableBlock(kind: .toDo, text: "ミニトマト 2袋", checked: true))
        }
        try await sender.flush()
        XCTAssertEqual(remote, ["ミニトマト 2袋", "卵", "牛乳", "パン"])
        XCTAssertEqual(notion.body(of: "p1").first?.checked, true)
        let kept = try await store.keptEdits(pageID: "p1")
        XCTAssertTrue(kept.isEmpty)
    }

    func testCopiesWhatNotionHasNow() async throws {
        try await store.moveBlock(pageID: "p1", blockID: "t4", after: nil)
        notion.updateBlock("t4") { $0.text = "トマト（赤い）" }
        try await sender.flush()
        XCTAssertEqual(remote, ["トマト（赤い）", "卵", "牛乳", "パン"], "Notionで書き換えた文字も一緒に動く")
    }

    func testCheckArrivingBetweenCopyAndDeleteIsCarriedOver() async throws {
        try await store.moveBlock(pageID: "p1", blockID: "t4", after: nil)
        notion.during["DELETE /v1/blocks/t4"] = nil
        notion.during["PATCH /v1/blocks/p1/children"] = { [notion] in
            // 写す中身を読んだあとで、元の行がチェックされた
            notion!.updateBlock("t4") { $0.checked = true }
        }
        try await sender.flush()
        XCTAssertEqual(remote, ["トマト", "卵", "牛乳", "パン"])
        XCTAssertEqual(notion.body(of: "p1").first?.checked, true)
    }

    func testTextChangedBetweenCopyAndDeleteKeepsBoth() async throws {
        try await store.moveBlock(pageID: "p1", blockID: "t4", after: nil)
        notion.during["PATCH /v1/blocks/p1/children"] = { [notion] in notion!.updateBlock("t4") { $0.text = "トマト缶" } }
        try await sender.flush()
        XCTAssertEqual(remote, ["トマト", "卵", "牛乳", "パン", "トマト缶"], "Notionで書いたものは消さない")
        let notice = try await store.notice(pageID: "p1")
        XCTAssertEqual(notice, EditSender.movedTwiceNotice)
        let count = try await pendingCount()
        XCTAssertEqual(count, 0)
    }

    func testFailedDeleteIsRetriedWithoutCopyingAgain() async throws {
        try await store.moveBlock(pageID: "p1", blockID: "t4", after: nil)
        notion.during["DELETE /v1/blocks/t4"] = { throw URLError(.networkConnectionLost) }
        do {
            try await sender.flush()
            XCTFail("通信の失敗は投げる")
        } catch {}
        XCTAssertEqual(remote.count, 5, "足せたが、まだ消せていない")
        try await sender.flush()
        XCTAssertEqual(remote, ["トマト", "卵", "牛乳", "パン"])
    }

    func testNestedLinesMoveTogether() async throws {
        notion.updateBlock("t1") {
            $0.children = [.init(id: "c1", type: "to_do", text: "6個", children: [.init(id: "g1", type: "paragraph", text: "赤い卵")])]
        }
        notion.pages[0].lastEdited = "2026-12-19T10:00:00.000Z"
        try await engine.sync(dataSourceID: "ds-1")
        try await store.moveBlock(pageID: "p1", blockID: "t1", after: "t4")
        try await store.updateBlock(pageID: "p1", blockID: "c1", to: EditableBlock(kind: .toDo, text: "10個"))

        try await sender.flush()

        let moved = try XCTUnwrap(notion.body(of: "p1").last)
        XCTAssertEqual(moved.text, "卵")
        XCTAssertEqual(moved.children.map(\.text), ["10個"], "動かしたあとの子の書き換えも届く")
        XCTAssertEqual(moved.children.first?.children.map(\.text), ["赤い卵"])
        XCTAssertNil(notion.findBlock("t1"))
    }

    func testBlockThatCannotBeCopiedStaysInNotion() async throws {
        notion.updateBlock("t1") { $0.children = [.init(id: "c1", type: "child_page", text: "別のページ")] }
        try await store.moveBlock(pageID: "p1", blockID: "t1", after: "t4")
        try await sender.flush()
        XCTAssertEqual(remote, ["卵", "牛乳", "パン", "トマト"], "中身が落ちるなら動かさない")
        let notice = try await store.notice(pageID: "p1")
        XCTAssertEqual(notice, EditSender.cannotMoveNotice)
        let needing = try await store.pagesNeedingBody(dataSourceID: "ds-1")
        XCTAssertEqual(needing.map(\.id), ["p1"])
    }

    func testMovedLineDeletedInNotion() async throws {
        try await store.moveBlock(pageID: "p1", blockID: "t4", after: nil)
        notion.removeBlock("t4")
        try await sender.flush()
        XCTAssertEqual(remote, ["卵", "牛乳", "パン"])
    }

    func testPendingCheckOfReadOnlyLineFollowsMove() async throws {
        try await store.toggleCheck(pageID: "p1", blockID: "t4", checked: true)
        try await store.moveBlock(pageID: "p1", blockID: "t4", after: nil)
        try await sender.flush()
        let isChecked = try await store.blocks(pageID: "p1").first?.block.content
        guard case let .toDo(toDo) = isChecked else { return XCTFail("ToDoのまま") }
        XCTAssertTrue(toDo.checked, "押したチェックが一瞬戻らない")
        try await checks.flush()
        XCTAssertEqual(notion.body(of: "p1").first?.checked, true)
    }

    // MARK: - チェックした項目を下へ移す（issue #59）

    private func openThenChecked() async throws -> [String] {
        let blocks = try await store.blocks(pageID: "p1")
        func texts(_ checked: Bool) -> [String] {
            blocks.compactMap { if case let .toDo(t) = $0.block.content, t.checked == checked { return t.richText.plainText } else { return nil } }
        }
        return texts(false) + texts(true)
    }

    func testCheckedLinesMoveBelowOpenLines() async throws {
        try await store.toggleCheck(pageID: "p1", blockID: "t1", checked: true)
        try await store.toggleCheck(pageID: "p1", blockID: "t2", checked: true)
        try await store.toggleCheck(pageID: "p1", blockID: "t4", checked: true)
        let shown = try await openThenChecked()
        let moved = try await store.groupToggled(pageID: "p1", blockIDs: ["t1", "t2", "t4"])
        XCTAssertEqual(moved, 2, "もう下にある項目は作り直さない")
        try await checks.flush()
        try await sender.flush()
        try await checks.flush()
        XCTAssertEqual(remote, ["パン", "卵", "牛乳", "トマト"])
        XCTAssertEqual(remote, shown, "アプリで見えている順番のまま")
        XCTAssertEqual(notion.body(of: "p1").map(\.checked), [false, true, true, true])

        // 外したら、未チェックの最後へ戻る
        try await store.toggleCheck(pageID: "p1", blockID: "t2", checked: false)
        try await store.groupToggled(pageID: "p1", blockIDs: ["t2"])
        try await checks.flush()
        try await sender.flush()
        XCTAssertEqual(remote, ["パン", "牛乳", "卵", "トマト"])
        XCTAssertEqual(notion.body(of: "p1").map(\.checked), [false, false, true, true])
    }

    func testNeedsGroupingOnlyWhenSomethingMoves() async throws {
        try await store.toggleCheck(pageID: "p1", blockID: "t4", checked: true)
        var needs = try await store.needsGrouping(pageID: "p1", blockIDs: ["t4"])
        XCTAssertFalse(needs, "もう下にある")
        try await store.toggleCheck(pageID: "p1", blockID: "t1", checked: true)
        needs = try await store.needsGrouping(pageID: "p1", blockIDs: ["t1"])
        XCTAssertTrue(needs)
        let texts = try await local()
        XCTAssertEqual(texts.first, "卵", "調べるだけで動かさない")
    }

    func testOnlyToggledLinesMove() async throws {
        notion.updateBlock("t1") { $0.checked = true }
        notion.pages[0].lastEdited = "2026-12-19T10:00:00.000Z"
        try await engine.sync(dataSourceID: "ds-1")
        try await store.toggleCheck(pageID: "p1", blockID: "t2", checked: true)
        try await store.groupToggled(pageID: "p1", blockIDs: ["t2"])
        let texts = try await local()
        XCTAssertEqual(texts, ["卵", "パン", "トマト", "牛乳"], "Notionで付けたチェック（卵）は動かさない")
    }

    func testUncheckedLineAboveAllOpenLinesGoesToTop() {
        let moves = CheckedOrder.moves(
            [.init(id: "a", checked: true), .init(id: "b", checked: false), .init(id: "c", checked: false)],
            toggled: ["b"], previous: { $0 == "a" ? "空の行" : nil }
        )
        XCTAssertEqual(moves, [.init(id: "b", after: "空の行")])
    }

    /// チェックを送っている途中で行が動いても、余計な知らせを出さず、チェックも失わない。
    func testCheckSentWhileLineMoves() async throws {
        try await store.toggleCheck(pageID: "p1", blockID: "t1", checked: true)
        try await store.toggleCheck(pageID: "p1", blockID: "t2", checked: true)
        try await store.groupToggled(pageID: "p1", blockIDs: ["t1", "t2"])
        notion.during["PATCH /v1/blocks/t1"] = { [sender] in _ = try await sender!.flush() }
        try? await checks.flush()
        try await checks.flush()
        try await sender.flush()
        XCTAssertEqual(remote, ["パン", "トマト", "卵", "牛乳"])
        XCTAssertEqual(notion.body(of: "p1").map(\.checked), [false, false, true, true])
        let notice = try await store.notice(pageID: "p1")
        XCTAssertNil(notice)
        let left = try await store.pendingChecks()
        XCTAssertTrue(left.isEmpty)
    }

    func testCopyKeepsDecorationsAndMentions() throws {
        let annotations: [String: Any] = [
            "bold": true, "italic": false, "strikethrough": false, "underline": false, "code": false, "color": "red",
        ]
        func tree(_ richText: [[String: Any]]) throws -> BlockCopy.Tree {
            let json = try JSONSerialization.data(withJSONObject: [
                "object": "block", "id": "d1", "type": "to_do", "has_children": false,
                "last_edited_time": "2026-12-01T00:00:00.000Z",
                "to_do": ["rich_text": richText, "checked": true, "color": "blue_background"] as [String: Any],
            ] as [String: Any])
            return .init(raw: RawBlock(block: try Block.decode(json: json), json: json))
        }
        let copy = try XCTUnwrap(BlockCopy(tree([
            ["type": "text", "text": ["content": "牛乳", "link": ["url": "https://example.com"]], "plain_text": "牛乳",
             "href": "https://example.com", "annotations": annotations],
            ["type": "mention", "plain_text": "2026-12-24", "href": NSNull(), "annotations": annotations,
             "mention": ["type": "date", "date": ["start": "2026-12-24", "end": NSNull(), "time_zone": NSNull()]]],
            ["type": "mention", "plain_text": "@A", "href": NSNull(), "annotations": annotations,
             "mention": ["type": "user", "user": ["object": "user", "id": "u1", "name": "A"]]],
        ])))
        let toDo = try XCTUnwrap(copy.requestBody["to_do"] as? [String: Any])
        XCTAssertEqual(toDo["color"] as? String, "blue_background")
        XCTAssertEqual(toDo["checked"] as? Bool, true)
        XCTAssertEqual(toDo["rich_text"] as? NSArray, [
            ["type": "text", "text": ["content": "牛乳", "link": ["url": "https://example.com"]], "annotations": annotations],
            ["type": "mention", "mention": ["type": "date", "date": ["start": "2026-12-24"]], "annotations": annotations],
            ["type": "mention", "mention": ["type": "user", "user": ["id": "u1"]], "annotations": annotations],
        ] as NSArray)
        XCTAssertNil(BlockCopy(try tree([
            ["type": "mention", "plain_text": "x", "annotations": annotations, "mention": ["type": "link_preview", "link_preview": ["url": "https://example.com"]]],
        ])), "APIで書けないものがあれば写さない")
    }
}

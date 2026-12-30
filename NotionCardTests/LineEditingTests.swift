import NoteStore
import NotionKit
import XCTest
@testable import NotionCard

/// 全文画面でそのまま書くときの行の操作（docs/editing.md 2.2）。
final class LineEditingTests: XCTestCase {
    private func p(_ text: String) -> EditableBlock { EditableBlock(kind: .paragraph, text: text) }
    private func todo(_ text: String, _ checked: Bool = false) -> EditableBlock { EditableBlock(kind: .toDo, text: text, checked: checked) }

    func testShortcutsAtLineStartChangeKind() {
        XCTAssertEqual(LineEditing.applyingShortcut(p("- 卵")), EditableBlock(kind: .bulletedListItem, text: "卵"))
        XCTAssertEqual(LineEditing.applyingShortcut(p("[] 卵")), todo("卵"))
        XCTAssertEqual(LineEditing.applyingShortcut(p("## 材料")), EditableBlock(kind: .heading2, text: "材料"))
        XCTAssertEqual(LineEditing.applyingShortcut(p("> 引用")), EditableBlock(kind: .quote, text: "引用"))
        XCTAssertNil(LineEditing.applyingShortcut(p("#料理")), "#の後に空白が無ければ見出しにしない（#タグ用）")
        XCTAssertNil(LineEditing.applyingShortcut(EditableBlock(kind: .bulletedListItem, text: "- 卵")), "段落のときだけ")
    }

    func testReturnSplitsAtCursorAndContinuesToDo() {
        XCTAssertEqual(
            LineEditing.onReturn(todo("卵牛乳", true), cursor: 1),
            .split(current: todo("卵", true), next: todo("牛乳"))
        )
    }

    func testReturnAfterHeadingStartsParagraph() {
        XCTAssertEqual(
            LineEditing.onReturn(EditableBlock(kind: .heading2, text: "材料"), cursor: 2),
            .split(current: EditableBlock(kind: .heading2, text: "材料"), next: p(""))
        )
    }

    func testReturnOnEmptyListItemEndsTheList() {
        XCTAssertEqual(LineEditing.onReturn(todo(""), cursor: 0), .convert(p("")))
    }

    func testBackspaceAtStartConvertsThenMerges() {
        XCTAssertEqual(
            LineEditing.onBackspaceAtStart(todo("卵"), previous: p("前"), hasPrevious: true),
            .convert(p("卵")),
            "段落以外は、まず段落に戻す"
        )
        XCTAssertEqual(
            LineEditing.onBackspaceAtStart(p("卵"), previous: p("前の行"), hasPrevious: true),
            .merge(previous: p("前の行卵"), cursor: 3)
        )
    }

    func testBackspaceOnEmptyLineAfterUneditableDeletesIt() {
        XCTAssertEqual(LineEditing.onBackspaceAtStart(p(""), previous: nil, hasPrevious: true), .delete)
        XCTAssertEqual(LineEditing.onBackspaceAtStart(p("文字"), previous: nil, hasPrevious: true), .none)
        XCTAssertEqual(LineEditing.onBackspaceAtStart(p(""), previous: nil, hasPrevious: false), .none)
    }

    // MARK: - 字下げ（issue #150）

    private func line(_ id: String, _ kind: EditableBlock.Kind = .bulletedListItem, _ children: [EditLine] = []) -> EditLine {
        var line = EditLine(id: id, draft: EditableBlock(kind: kind, text: id))
        line.children = children
        return line
    }

    /// 「a(b c)」のように、中の行をかっこに入れて並べる。
    private func outline(_ lines: [EditLine]) -> String {
        lines.map { $0.id + ($0.children.isEmpty ? "" : "(\(outline($0.children)))") }.joined(separator: " ")
    }

    /// 動かしたあとの並び。動かせなければ nil。
    private func shifted(_ direction: LineIndent.Direction, _ id: String, in lines: [EditLine], previous: String? = nil) -> String? {
        guard let indent = LineIndent(direction, of: id, in: lines, previous: previous) else { return nil }
        var lines = lines
        for move in indent.moves { lines.apply(move) }
        return outline(lines)
    }

    func testDeeperGoesToTheEndOfLineAbove() {
        let lines = [line("a", .bulletedListItem, [line("a1")]), line("b", .bulletedListItem, [line("b1"), line("b2")])]
        XCTAssertEqual(shifted(.deeper, "b", in: lines, previous: "a"), "a(a1 b(b1 b2))")
        XCTAssertEqual(shifted(.deeper, "b2", in: lines), "a(a1) b(b1(b2))")
        XCTAssertNil(shifted(.deeper, "b1", in: lines), "親の中の先頭は、これ以上下げられない")
        XCTAssertNil(shifted(.deeper, "a", in: lines), "上に行が無い")
    }

    func testDeeperOnlyUnderLinesThatCanHoldLines() {
        let lines = [line("見出し", .heading2), line("a"), line("本文", .paragraph), line("b", .toDo)]
        XCTAssertNil(shifted(.deeper, "a", in: lines, previous: "見出し"))
        XCTAssertNil(shifted(.deeper, "本文", in: lines, previous: "a"), "箇条書き・番号・ToDoだけ")
        XCTAssertEqual(shifted(.deeper, "b", in: lines, previous: "本文"), "見出し a 本文(b)")
    }

    func testShallowerKeepsTheVisibleOrder() {
        let lines = [line("a", .bulletedListItem, [line("b"), line("c", .toDo, [line("c1")]), line("d"), line("e")]), line("f")]
        XCTAssertEqual(shifted(.shallower, "c", in: lines), "a(b) c(c1 d e) f")
        XCTAssertEqual(shifted(.shallower, "c1", in: lines), "a(b c c1 d e) f")
        XCTAssertEqual(shifted(.shallower, "e", in: lines), "a(b c(c1) d) e f")
        XCTAssertNil(shifted(.shallower, "a", in: lines), "もう字下げしていない")
    }

    func testTooDeepLinesCannotShift() {
        let deep = line("b", .bulletedListItem, [line("1", .bulletedListItem, [line("2", .bulletedListItem, [line("3")])])])
        XCTAssertNil(shifted(.deeper, "b", in: [line("a"), deep], previous: "a"))
    }

    func testFlattenKeepsIndentAndNumbers() {
        let lines = [line("1", .numberedListItem, [line("x", .numberedListItem)]), line("2", .numberedListItem)]
        let flat = FlatLine.flatten(lines)
        XCTAssertEqual(flat.map(\.id), ["1", "x", "2"])
        XCTAssertEqual(flat.map(\.number), [1, 1, 2])
        XCTAssertEqual(flat.map(\.depth), [0, 1, 0])
        XCTAssertEqual(flat.map(\.indent), [0, ListLayout.childIndent, 0])
    }

    func testToolbarTreatsAllHeadingsAsHeading() {
        XCTAssertTrue(KeyboardToolbar.matches(.heading3, .heading2))
        XCTAssertFalse(KeyboardToolbar.matches(.paragraph, .heading2))
        XCTAssertFalse(KeyboardToolbar.matches(nil, .paragraph))
    }

    /// Aa のメニューに添える記法は、実際に行頭で打つとその種類になるものだけ。
    func testMenuMarksAreRealShortcuts() {
        for item in KeyboardToolbar.kinds {
            guard let mark = item.mark else { continue }
            let typed = LineEditing.applyingShortcut(EditableBlock(kind: .paragraph, text: mark + "文字"))
            XCTAssertEqual(typed?.kind, item.kind, mark)
            XCTAssertEqual(typed?.text, "文字", mark)
        }
    }

    func testGroupCheckedOnlyOnChecklistPages() {
        XCTAssertTrue(CheckedGrouping.applies([.toDo(checked: false), .toDo(checked: true), .blank]))
        XCTAssertFalse(CheckedGrouping.applies([.toDo(checked: false), .toDo(checked: false)]), "チェック済みが無ければまとめない")
        XCTAssertFalse(CheckedGrouping.applies([.other, .toDo(checked: true)]), "ToDo以外の行があればまとめない")
        XCTAssertFalse(CheckedGrouping.applies([]))
    }

    /// まとめると、まだの行 → 件数 → チェック済みの順。行のIDは変わらない（入力欄を作り直さないため）。
    func testGroupedRows() {
        let ids = ["かに", "ごはん", "なな"]
        let checked = [true, false, true]
        XCTAssertEqual(CheckedGrouping.rows(ids: ids, checked: checked, grouped: true, expanded: true), [
            .line(index: 1, id: "ごはん"), .checkedHeader(count: 2),
            .line(index: 0, id: "かに"), .line(index: 2, id: "なな"),
        ])
        XCTAssertEqual(CheckedGrouping.rows(ids: ids, checked: checked, grouped: true, expanded: false),
                       [.line(index: 1, id: "ごはん"), .checkedHeader(count: 2)])
        XCTAssertEqual(CheckedGrouping.rows(ids: ids, checked: checked, grouped: false, expanded: true).map(\.id), ids)
        XCTAssertEqual(CheckedGrouping.rows(ids: ids, checked: [false, false, false], grouped: true, expanded: true).map(\.id),
                       ids, "チェック済みが無くなったら件数の行も出さない")
    }

    /// 「＋」は未チェックの項目のすぐ下、「チェック済み n件」の上。
    func testAddItemRow() {
        XCTAssertEqual(CheckedGrouping.rows(ids: ["a", "b", "c"], checked: [true, false, true],
                                            grouped: true, expanded: false, addAt: 2),
                       [.line(index: 1, id: "b"), .addItem, .checkedHeader(count: 2)])
        XCTAssertEqual(CheckedGrouping.rows(ids: ["a", "b"], checked: [true, true],
                                            grouped: true, expanded: false, addAt: 0),
                       [.addItem, .checkedHeader(count: 2)], "全部チェック済み")
        XCTAssertEqual(CheckedGrouping.rows(ids: ["a", "空の段落"], checked: [false, false],
                                            grouped: false, expanded: true, addAt: 1),
                       [.line(index: 0, id: "a"), .addItem, .line(index: 1, id: "空の段落")], "チェック済みが無い")
    }

    func testAddPosition() {
        let done = CheckedGrouping.Item.toDo(checked: true)
        let open = CheckedGrouping.Item.toDo(checked: false)
        XCTAssertEqual(CheckedGrouping.addPosition([done, open, done], grouped: true), 2)
        XCTAssertEqual(CheckedGrouping.addPosition([done, done], grouped: true), 0, "未チェックが無ければ先頭")
        XCTAssertEqual(CheckedGrouping.addPosition([open, open, .blank], grouped: false), 2, "末尾の空の段落より前")
        XCTAssertEqual(CheckedGrouping.addPosition([open, done], grouped: false), 2, "まとめていないときは最後")
    }

    func testAddItemOnlyOnChecklists() {
        XCTAssertTrue(CheckedGrouping.isChecklist([.toDo(checked: false), .blank]))
        XCTAssertFalse(CheckedGrouping.isChecklist([.toDo(checked: false), .other]))
        XCTAssertFalse(CheckedGrouping.isChecklist([.blank]))
        XCTAssertFalse(CheckedGrouping.isChecklist([]))
    }

    func testToDoKeepsTapWidth() {
        XCTAssertEqual(ToDoLayout.tapWidth, 56)
        XCTAssertEqual(ToDoLayout.textOffset, 36)
    }

    func testGroupingItemOfLines() {
        XCTAssertEqual(EditLine(id: "a", draft: todo("卵", true)).groupingItem, .toDo(checked: true))
        XCTAssertEqual(EditLine(id: "b", draft: p("")).groupingItem, .blank)
        XCTAssertEqual(EditLine(id: "c", draft: p("メモ")).groupingItem, .other)
        XCTAssertTrue(EditLine(id: "d", draft: todo("卵", true)).isCheckedToDo)
        XCTAssertFalse(EditLine(id: "e", draft: todo("卵")).isCheckedToDo)
    }

    /// 空の行は種類によらず数えない。人へのメンションの入ったToDoは、アプリで書けなくてもToDoと数える（issue #55）。
    func testGroupingItemOfBlankAndDecoratedLines() throws {
        XCTAssertEqual(EditLine(id: "a", draft: EditableBlock(kind: .bulletedListItem, text: "")).groupingItem, .blank)
        XCTAssertEqual(EditLine(id: "b", draft: EditableBlock(kind: .heading2, text: " ")).groupingItem, .blank)
        XCTAssertEqual(EditLine(id: "c", draft: todo("")).groupingItem, .toDo(checked: false))

        let bold = EditLine(stored: try storedToDo(bold: true, checked: true), editable: true)
        XCTAssertNotNil(bold.draft, "太字のToDoも書ける（issue #18）")
        XCTAssertEqual(bold.groupingItem, .toDo(checked: true))

        var mention = EditLine(stored: try storedToDo(type: "mention", checked: true), editable: true)
        XCTAssertNil(mention.draft, "人へのメンションがあるToDoはアプリでは書けない")
        XCTAssertEqual(mention.groupingItem, .toDo(checked: true))
        XCTAssertTrue(mention.isCheckedToDo)
        mention.storedChecked = false
        XCTAssertFalse(mention.isCheckedToDo, "チェックを押したら、読み直す前から反映する")
    }

    private func storedToDo(type: String = "text", bold: Bool = false, checked: Bool) throws -> StoredBlock {
        let json = """
        {"object":"block","id":"x","type":"to_do","has_children":false,"in_trash":false,
         "created_time":"2026-12-24T11:00:00.000Z","last_edited_time":"2026-12-24T11:00:00.000Z",
         "to_do":{"checked":\(checked),"color":"default","rich_text":[{"type":"\(type)","plain_text":"卵","href":null,
          "text":{"content":"卵","link":null},
          "annotations":{"bold":\(bold),"italic":false,"strikethrough":false,"underline":false,"code":false,"color":"default"}}]}}
        """
        return StoredBlock(block: try Block.decode(json: Data(json.utf8)), children: [])
    }

    /// 専用の表示では、空の行を見せない。
    func testHiddenRows() {
        XCTAssertEqual(CheckedGrouping.rows(ids: ["空1", "a", "b", "空2"], checked: [false, false, true, false],
                                            grouped: true, expanded: true, addAt: 2, hidden: ["空1", "空2"]),
                       [.line(index: 1, id: "a"), .addItem, .checkedHeader(count: 1), .line(index: 2, id: "b")])
    }

    // MARK: - 戻す（issue #149）

    /// 続けて打った文字は1回で、間が空いたら別々に戻す。改行は、2行分を1回で戻す。
    func testHistoryGroupsTyping() {
        var history = LineHistory()
        let start = Date(timeIntervalSince1970: 0)
        history.record(.draft(id: "a", p("")), typing: "a", at: start)
        history.record(.draft(id: "a", p("卵")), typing: "a", at: start + 0.5)
        history.record(.draft(id: "a", p("卵と")), typing: "a", at: start + 1.4)
        history.record(.draft(id: "a", p("卵と牛乳")), typing: "a", at: start + 3)
        history.record(.draft(id: "b", p("")), typing: "b", at: start + 3.1)
        history.beginGroup()
        history.record(.draft(id: "b", p("パンと米")))
        history.record(.remove(id: "c"))
        history.endGroup()
        history.rename(["c": "c2"])
        XCTAssertEqual(history.popLast()?.changes, [.remove(id: "c2"), .draft(id: "b", p("パンと米"))])
        XCTAssertEqual(history.popLast()?.changes, [.draft(id: "b", p(""))])
        XCTAssertEqual(history.popLast()?.changes, [.draft(id: "a", p("卵と牛乳"))])
        XCTAssertEqual(history.popLast()?.changes, [.draft(id: "a", p(""))])
        XCTAssertTrue(history.isEmpty)
    }

    /// 読み込めなかった画像の分は戻す分から外し、空になった1回は無くす。
    func testHistoryForgetsFailedImages() {
        var history = LineHistory()
        history.record(.title("前"))
        history.beginGroup()
        history.record(.remove(id: "a"))
        history.record(.remove(id: "b"))
        history.endGroup()
        history.forgetInsertion(of: "a")
        XCTAssertEqual(history.steps.last?.changes, [.remove(id: "b")])
        history.forgetInsertion(of: "b")
        XCTAssertEqual(history.steps.map(\.changes), [[.title("前")]])
    }

    /// 準備中の画像は端末に無いので、書き込むときの目印には、その前の行を使う。
    func testSavedAnchorSkipsPreparingImages() {
        let lines = ["a", "b", "c", "d"].map { EditLine(id: $0, draft: p($0)) }
        XCTAssertEqual(lines.savedAnchor("c", preparing: ["b", "c"]), "a")
        XCTAssertEqual(lines.savedAnchor("d", preparing: ["b", "c"]), "d")
        XCTAssertNil(lines.savedAnchor("b", preparing: ["a", "b"]))
        XCTAssertNil(lines.savedAnchor(nil, preparing: ["a"]))
    }

    /// 送ってIDが替わっただけなら続けて戻せる。Notionで書き換わっていたら戻せなくする。
    func testHistoryAfterReload() throws {
        let lines = try nestedLines()
        let sent = lines.map { EditLine(id: $0.id == "e" ? "new" : $0.id, copying: $0) }
        XCTAssertEqual(LineHistory.renames(from: lines, to: sent), ["e": "new"])
        var changed = lines
        changed.updateLine("c") { $0.draft = p("Notionで書いた") }
        XCTAssertNil(LineHistory.renames(from: lines, to: changed))
        XCTAssertNil(LineHistory.renames(from: lines, to: Array(lines.dropLast())))
    }

    func testMoveBackAndRestore() throws {
        let before = try nestedLines()
        var lines = before
        let back = try XCTUnwrap(lines.moveBack("d"))
        lines.apply(.init(id: "d", parentID: nil, after: "e"))
        XCTAssertNotEqual(lines, before)
        lines.apply(back)
        XCTAssertEqual(lines, before)

        let place = try XCTUnwrap(lines.moveBack("c"))
        let line = try XCTUnwrap(lines.line("c"))
        lines.removeLine("c")
        lines.restore(line, parentID: place.parentID, after: place.after)
        XCTAssertEqual(lines, before)
    }

    func testCursorAfterUndo() {
        XCTAssertEqual(LineHistory.cursor(from: "卵と牛乳", to: "卵"), 1)
        XCTAssertEqual(LineHistory.cursor(from: "卵パン", to: "卵と牛乳とパン"), 5, "戻った文字の後ろ")
        XCTAssertEqual(LineHistory.cursor(from: "", to: "卵"), 1)
        XCTAssertEqual(LineHistory.cursor(from: "ああ", to: "あ"), 1)
    }

    // MARK: - 字下げした行（issue #44）

    private func stored(_ id: String, _ type: String, _ children: [StoredBlock] = []) throws -> StoredBlock {
        let checked = type == "to_do" ? #""checked":true,"# : ""
        let json = #"{"id":"\#(id)","type":"\#(type)","has_children":\#(!children.isEmpty),"last_edited_time":"2026-12-01T00:00:00.000Z","\#(type)":{\#(checked)"rich_text":[],"color":"default"}}"#
        return StoredBlock(block: try Block.decode(json: Data(json.utf8)), children: children)
    }

    /// a（b（c）、d）、e の並び。
    private func nestedLines() throws -> [EditLine] {
        [
            EditLine(stored: try stored("a", "bulleted_list_item", [
                stored("b", "paragraph", [stored("c", "to_do")]), stored("d", "to_do"),
            ]), editable: true),
            EditLine(stored: try stored("e", "to_do"), editable: true),
        ]
    }

    func testNestedLinesAreEditable() throws {
        let lines = try nestedLines()
        XCTAssertEqual(lines.line("c")?.draft?.kind, .toDo)
        XCTAssertEqual(lines.place(of: "d"), .init(parentID: "a", index: 1))
        XCTAssertEqual(lines.place(of: "e"), .init(parentID: nil, index: 1))
        XCTAssertNil(lines.place(of: "x"))
        XCTAssertEqual(lines.outermost(containing: "c")?.id, "a")
        XCTAssertEqual(lines.toDoCount.total, 3)
        XCTAssertEqual(lines.toDoCount.done, 3)
        XCTAssertEqual(lines.line("a")?.canChangeKind, false, "字下げした行ごと消えるので、親の種類は変えない")
        XCTAssertEqual(lines.line("c")?.canChangeKind, true)
    }

    func testNestedLinesKeepIndentWhenAddedAndRemoved() throws {
        var lines = try nestedLines()
        lines.insertLine(EditLine(id: "new", draft: p("追加")), after: "b")
        XCTAssertEqual(lines.line("a")?.children.map(\.id), ["b", "new", "d"], "同じ字下げで足す")
        lines.updateLine("c") { $0.draft = $0.draft?.replacingText(with: "書いた") }
        XCTAssertEqual(lines.line("c")?.draft?.text, "書いた")
        lines.removeLine("new")
        lines.removeLine("c")
        XCTAssertEqual(lines.line("a")?.children.map(\.id), ["b", "d"])
        XCTAssertEqual(lines.line("b")?.children, [])
        lines.insertLine(EditLine(id: "top", draft: p("")), after: "a")
        lines.insertLine(EditLine(id: "first", draft: p("")), after: nil)
        XCTAssertEqual(lines.map(\.id), ["first", "a", "top", "e"])
    }

    /// 段組みの中の行も書ける。足した行は同じ列に入る。
    func testLinesInColumnsAreEditable() throws {
        let columns = try [
            stored("left", "column", [stored("l1", "to_do")]),
            stored("right", "column", [stored("r1", "paragraph"), stored("r2", "paragraph")]),
        ]
        var lines = [EditLine(stored: try stored("list", "column_list", columns), editable: true)]
        XCTAssertTrue(lines[0].isColumnList)
        XCTAssertEqual(lines[0].children.map(\.isColumn), [true, true])
        XCTAssertEqual(lines[0].groupingItem, .other, "ToDoだけの段組みでも、チェックリストの表示にはしない")
        XCTAssertNotNil(lines.line("r1")?.draft)
        XCTAssertEqual(lines.toDoCount.total, 1)
        lines.insertLine(EditLine(id: "new", draft: p("追加")), after: "l1")
        XCTAssertEqual(lines.line("left")?.children.map(\.id), ["l1", "new"])
        XCTAssertEqual(lines.line("right")?.children.map(\.id), ["r1", "r2"])

        let empty = EditLine(stored: try stored("list", "column_list", [stored("c", "column")]), editable: true)
        XCTAssertFalse(empty.isColumnList, "中身が端末に無いときは、枠を出す")
    }

    /// トグルの中身は、トグルを開いたときに今までどおり出す（読むだけ）。
    func testToggleContentsStayInsideToggle() throws {
        let line = EditLine(stored: try stored("t", "toggle", [stored("i", "to_do")]), editable: true)
        XCTAssertTrue(line.children.isEmpty)
        XCTAssertEqual([line].toDoCount.total, 1)
    }

    // MARK: - コールアウトとコード（docs/editing.md 2.15）

    func testReturnStaysInsideBox() {
        func result(_ kind: EditableBlock.Kind, _ text: String, at cursor: Int? = nil) -> LineEditing.ReturnResult {
            LineEditing.onReturn(EditableBlock(kind: kind, text: text), cursor: cursor ?? text.count)
        }
        func box(_ kind: EditableBlock.Kind, _ text: String) -> EditableBlock { EditableBlock(kind: kind, text: text) }

        XCTAssertEqual(result(.callout, "鍵"), .newLine)
        XCTAssertEqual(result(.callout, "鍵\n"), .split(current: box(.callout, "鍵"), next: p("")))
        XCTAssertEqual(result(.callout, "鍵\n", at: 1), .newLine, "途中の改行では出ない")
        XCTAssertEqual(result(.callout, ""), .convert(p("")))

        XCTAssertEqual(result(.code, ""), .newLine)
        XCTAssertEqual(result(.code, "a\n"), .newLine, "空の行1つでは出ない")
        XCTAssertEqual(result(.code, "a\n\n"), .split(current: box(.code, "a"), next: p("")))
        XCTAssertEqual(result(.code, "\n\n"), .convert(p("")))

        XCTAssertEqual(LineEditing.onReturn(box(.callout, "鍵\n"), cursor: 2, hasInner: true), .newLine, "中に行が続いていれば出ない")
    }

    func testCodeShortcutAndBackspace() {
        XCTAssertEqual(LineEditing.applyingShortcut(p("```"))?.kind, .code)
        let code = EditableBlock(kind: .code, text: "a\nb")
        XCTAssertEqual(LineEditing.onBackspaceAtStart(code, previous: p("前"), hasPrevious: true), .convert(p("a\nb")))
    }

    /// 書けるコールアウトの中の行は、枠の中で書ける。
    func testLinesInsideCallout() throws {
        var line = EditLine(stored: try stored("c", "callout", [stored("i", "bulleted_list_item")]), editable: true)
        XCTAssertEqual(line.draft?.kind, .callout)
        XCTAssertNotNil(line.children.first?.draft)
        XCTAssertFalse(line.canChangeKind, "中の行ごと消えるので、種類は変えない")
        XCTAssertEqual(FlatLine.flatten([line]).map(\.id), ["c"], "中の行は枠の中に出す")
        XCTAssertNil([line].calloutToLeave(from: "i"))
        line.children.append(EditLine(id: "blank", draft: p("")))
        XCTAssertEqual([line].calloutToLeave(from: "blank"), "c")

        let readOnly = EditLine(stored: try stored("c", "callout", [stored("i", "paragraph")]), editable: false)
        XCTAssertTrue(readOnly.children.isEmpty, "読むだけのときは、今までどおり1つのブロックで出す")
        XCTAssertEqual(EditLine(id: "e", draft: EditableBlock(kind: .callout, text: "")).groupingItem, .other, "空の枠も隠さない")
    }

    // MARK: - 書けない所を押したときの案内

    func testGuideForReadOnlyBlocks() throws {
        func message(_ type: String, _ richText: String = "[]") throws -> String? {
            let json = #"{"id":"g","type":"\#(type)","has_children":false,"last_edited_time":"2026-12-01T00:00:00.000Z","\#(type)":{"rich_text":\#(richText),"color":"default"}}"#
            return EditGuide.message(for: try Block.decode(json: Data(json.utf8)))
        }
        func piece(_ type: String, href: String = "null") -> String {
            #"[{"type":"\#(type)","plain_text":"卵","href":\#(href),"annotations":{"bold":false,"italic":false,"strikethrough":false,"underline":false,"code":false,"color":"default"}}]"#
        }
        XCTAssertEqual(try message("toggle"), "トグルは、Notionで編集できます")
        XCTAssertEqual(try message("paragraph", piece("mention")), "メンションのある行は、Notionで編集できます")
        XCTAssertEqual(try message("paragraph", piece("equation")), "数式のある行は、Notionで編集できます")
        XCTAssertEqual(try message("quote", piece("text", href: #""/abc""#)), "Notionのページへのリンクがある行は、Notionで編集できます")
        XCTAssertNil(try message("divider"), "書く文字が無い")
        XCTAssertNil(try message("bookmark"), "枠を押すとNotionが開く")
    }

    /// リマインドが付いているかは分からないので、時刻のある日付の行で知らせる（docs/editing.md 2.5）
    func testReminderGuideForLinesWithTimedDate() throws {
        func warns(_ text: String, id: String = "a") -> Bool {
            EditGuide.reminder(for: EditLine(id: id, draft: p(text))) != nil
        }
        let timed = DateMention(start: "2026-12-25T09:00:00.000+09:00").token
        XCTAssertTrue(warns("提出は" + timed + "まで"))
        XCTAssertFalse(warns(DateMention(start: "2026-12-25").token), "時刻の無い日付")
        XCTAssertFalse(warns("9:00に提出"))
        XCTAssertFalse(warns(timed, id: NoteStore.newLocalID()), "アプリで足して、まだ送っていない行")
        XCTAssertNil(EditGuide.reminder(for: EditLine(stored: try stored("a", "divider"), editable: true)), "書けない行")

        // 見出しで、押した行のどの日付の話かを言う。時刻の無い日付が先にあっても、時刻のある日付を出す
        let date = DateMention(start: "2020-12-24T09:00:00.000+09:00")
        let line = EditLine(id: "a", draft: p(DateMention(start: "2020-12-01").token + "と" + date.token))
        XCTAssertEqual(EditGuide.reminder(for: line)?.title, "「@\(DateLabel.text(date))」が入った行です")
    }

    func testNumberingFromKinds() {
        XCTAssertEqual(BlockNumbering.numbers(kinds: [true, true, false, true]), [1, 2, nil, 1])
    }
}

private extension EditLine {
    /// 中身はそのままで、IDだけを替えたもの。
    init(id: String, copying line: EditLine) {
        self.init(id: id, draft: line.draft ?? EditableBlock(kind: .paragraph, text: ""))
        draft = line.draft
        stored = line.stored
        children = line.children
        storedChecked = line.storedChecked
    }
}

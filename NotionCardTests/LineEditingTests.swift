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

    /// 空の行は種類によらず数えない。日付や太字の入ったToDoは、アプリで書けなくてもToDoと数える（issue #55）。
    func testGroupingItemOfBlankAndDecoratedLines() throws {
        XCTAssertEqual(EditLine(id: "a", draft: EditableBlock(kind: .bulletedListItem, text: "")).groupingItem, .blank)
        XCTAssertEqual(EditLine(id: "b", draft: EditableBlock(kind: .heading2, text: " ")).groupingItem, .blank)
        XCTAssertEqual(EditLine(id: "c", draft: todo("")).groupingItem, .toDo(checked: false))

        var bold = EditLine(stored: try storedToDo(bold: true, checked: true), editable: true)
        XCTAssertNil(bold.draft, "太字のToDoはアプリでは書けない")
        XCTAssertEqual(bold.groupingItem, .toDo(checked: true))
        XCTAssertTrue(bold.isCheckedToDo)
        bold.storedChecked = false
        XCTAssertFalse(bold.isCheckedToDo, "チェックを押したら、読み直す前から反映する")
    }

    private func storedToDo(bold: Bool, checked: Bool) throws -> StoredBlock {
        let json = """
        {"object":"block","id":"x","type":"to_do","has_children":false,"in_trash":false,
         "created_time":"2026-12-24T11:00:00.000Z","last_edited_time":"2026-12-24T11:00:00.000Z",
         "to_do":{"checked":\(checked),"color":"default","rich_text":[{"type":"text","plain_text":"卵","href":null,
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

    func testNumberingFromKinds() {
        XCTAssertEqual(BlockNumbering.numbers(kinds: [true, true, false, true]), [1, 2, nil, 1])
    }
}

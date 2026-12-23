import NoteStore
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
        XCTAssertTrue(CheckedGrouping.applies([.toDo(checked: false), .toDo(checked: true), .emptyParagraph]))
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

    /// 未チェックが無いときだけ、まだの行の最後に空の項目を出す。
    func testBlankItemWhenEverythingIsChecked() {
        let done = CheckedGrouping.Item.toDo(checked: true)
        let open = CheckedGrouping.Item.toDo(checked: false)
        XCTAssertEqual(CheckedGrouping.blankPosition([done, done, done], grouped: true, isWriting: false), 0)
        XCTAssertEqual(CheckedGrouping.blankPosition([done, .emptyParagraph, done], grouped: true, isWriting: false), 2)
        XCTAssertNil(CheckedGrouping.blankPosition([done, open], grouped: true, isWriting: false), "未チェックがあれば出さない")
        XCTAssertNil(CheckedGrouping.blankPosition([done, done], grouped: false, isWriting: false), "まとめていないページには出さない")
        XCTAssertEqual(CheckedGrouping.blankPosition([done, open, done], grouped: true, isWriting: true), 2,
                       "書いている途中なら、ほかのチェックを外しても消さない")
    }

    func testToDoKeepsTapWidth() {
        XCTAssertEqual(ToDoLayout.tapWidth, 56)
        XCTAssertEqual(ToDoLayout.textOffset, 36)
    }

    func testGroupingItemOfLines() {
        XCTAssertEqual(EditLine(id: "a", draft: todo("卵", true)).groupingItem, .toDo(checked: true))
        XCTAssertEqual(EditLine(id: "b", draft: p("")).groupingItem, .emptyParagraph)
        XCTAssertEqual(EditLine(id: "c", draft: p("メモ")).groupingItem, .other)
        XCTAssertTrue(EditLine(id: "d", draft: todo("卵", true)).isCheckedToDo)
        XCTAssertFalse(EditLine(id: "e", draft: todo("卵")).isCheckedToDo)
    }

    func testNumberingFromKinds() {
        XCTAssertEqual(BlockNumbering.numbers(kinds: [true, true, false, true]), [1, 2, nil, 1])
    }
}

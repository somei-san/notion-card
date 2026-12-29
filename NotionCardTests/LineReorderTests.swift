import NoteStore
import NotionKit
import XCTest
@testable import NotionCard

/// つまんで並び替えるときの計算（issue #58）。
final class LineReorderTests: XCTestCase {
    private func reorder(_ id: String, by translation: CGFloat) throws -> LineReorder {
        var reorder = try XCTUnwrap(LineReorder(id: id, ids: ["a", "b", "c"], heights: ["a": 48, "b": 100, "c": 48]))
        reorder.translation = translation
        return reorder
    }

    func testSwapsAfterPassingTheMiddle() throws {
        XCTAssertEqual(try reorder("a", by: 49).target, 0)
        XCTAssertEqual(try reorder("a", by: 51).target, 1, "高い行は、その真ん中を越えたら")
        XCTAssertEqual(try reorder("a", by: 125).target, 2)
        XCTAssertEqual(try reorder("c", by: -51).target, 1)
        XCTAssertEqual(try reorder("c", by: -1000).target, 0)
    }

    func testOffsets() throws {
        let down = try reorder("a", by: 60)
        XCTAssertEqual(down.offset(of: "a"), 60)
        XCTAssertEqual(down.offset(of: "b"), -48, "つまんだ行の高さだけよける")
        XCTAssertEqual(down.offset(of: "c"), 0)
        XCTAssertEqual(down.offset(of: "チェック済み"), 0)
        XCTAssertEqual(try reorder("a", by: 1000).offset(of: "a"), 148, "リストの外へは出ない")
        XCTAssertEqual(try reorder("a", by: -20).offset(of: "a"), 0)
    }

    /// 本文にはチェック済みや見せていない空の行が混ざっている。
    func testDestination() {
        let lines = ["空", "済1", "a", "済2", "b", "c"]
        func to(_ id: String, _ target: Int) -> LineReorder.Destination {
            LineReorder.destination(of: id, to: target, movable: ["a", "b", "c"], lineIDs: lines)
        }
        XCTAssertEqual(to("c", 1), .after("a"))
        XCTAssertEqual(to("a", 2), .after("c"))
        XCTAssertEqual(to("a", 1), .after("b"))
        XCTAssertEqual(to("c", 0), .after("済1"), "見えている最初の行のすぐ前")
        XCTAssertEqual(to("b", 1), .unchanged)
        XCTAssertEqual(to("c", 3), .unchanged, "読み上げの操作で、端より先へは動かない")
        XCTAssertEqual(LineReorder.destination(of: "b", to: 0, movable: ["a", "b"], lineIDs: ["a", "b"]), .after(nil))
    }

    func testMoveLine() {
        var lines = ["a", "b", "c"].map { EditLine(id: $0, draft: EditableBlock(kind: .toDo, text: $0)) }
        lines.apply(.init(id: "c", parentID: nil, after: "a"))
        XCTAssertEqual(lines.map(\.id), ["a", "c", "b"])
        lines.apply(.init(id: "a", parentID: nil, after: "b"))
        XCTAssertEqual(lines.map(\.id), ["c", "b", "a"])
        lines.apply(.init(id: "a", parentID: nil, after: nil))
        XCTAssertEqual(lines.map(\.id), ["a", "c", "b"])
        lines.apply(.init(id: "a", parentID: nil, after: "消えた行"))
        XCTAssertEqual(lines.map(\.id), ["a", "c", "b"], "目印の行が無ければ動かさない")
    }

    /// 動かす行は、中の行とまとめて1枚の板に載せる。字下げした箇条書きだけを動かすとき（issue #143）は、その中の行だけ。
    func testGroupsInnerLinesOfMovedLine() {
        func line(_ id: String, _ children: [EditLine] = []) -> EditLine {
            var line = EditLine(id: id, draft: EditableBlock(kind: .bulletedListItem, text: id))
            line.children = children
            return line
        }
        let flat = FlatLine.flatten([line("a", [line("b", [line("c")]), line("d")])])
        func grouped(_ id: String?) -> [[String]] {
            FlatLine.grouping(flat, under: id).map { [$0.row.id] + $0.inner.map(\.id) }
        }
        XCTAssertEqual(grouped(nil), [["a"], ["b"], ["c"], ["d"]])
        XCTAssertEqual(grouped("a"), [["a", "b", "c", "d"]])
        XCTAssertEqual(grouped("b"), [["a"], ["b", "c"], ["d"]])
        XCTAssertEqual(grouped("ほかの行"), [["a"], ["b"], ["c"], ["d"]])
    }

    @MainActor
    func testScrollsOnlyNearEdges() {
        XCTAssertEqual(DragHandleView.scrollStep(y: 400, top: 100, bottom: 800), 0)
        XCTAssertEqual(DragHandleView.scrollStep(y: 130, top: 100, bottom: 800), -5)
        XCTAssertEqual(DragHandleView.scrollStep(y: 900, top: 100, bottom: 800), 10)
    }

    func testHandleAndCheckboxDoNotOverlap() {
        XCTAssertEqual(ToDoLayout.handleWidth, 44)
        XCTAssertEqual(ToDoLayout.tapOutsetBesideHandle + ToDoLayout.textOffset, 43)
    }
}

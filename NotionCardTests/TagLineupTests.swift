import NotionKit
import XCTest
@testable import NotionCard

/// 「すべて」より前に置くタグ（仕様4.2）。
final class TagLineupTests: XCTestCase {
    private let options = ["料理", "買い物", "仕事"].map { SelectOption(id: "id-\($0)", name: $0, color: .blue) }

    private func lineup(first: String? = nil) -> TagLineup {
        TagLineup(options, first: first.flatMap { name in options.first { $0.name == name } }.map(FirstTag.init))
    }

    /// 行を1つ動かす（画面の並べ替えと同じ）
    private func moving(_ source: Int, to target: Int, in lineup: TagLineup) -> TagLineup {
        var rows = lineup.rows
        rows.insert(rows.remove(at: source), at: target)
        var moved = lineup
        moved.move(to: rows, notionOrder: options)
        return moved
    }

    func testRows() {
        XCTAssertEqual(lineup().rows.map(\.label), ["すべて", "#料理", "#買い物", "#仕事"])
        XCTAssertEqual(lineup(first: "仕事").rows.map(\.label), ["#仕事", "すべて", "#料理", "#買い物"])
    }

    func testMovingAboveAllKeepsNotionOrder() {
        let moved = moving(3, to: 0, in: lineup())
        XCTAssertEqual(moved.rows.map(\.label), ["#仕事", "すべて", "#料理", "#買い物"])
        XCTAssertNil(moved.changedNotionOrder(from: options))
    }

    func testSecondTagReplacesTheFirst() {
        for target in [0, 1] {
            let moved = moving(3, to: target, in: lineup(first: "買い物"))
            XCTAssertEqual(moved.rows.map(\.label), ["#仕事", "すべて", "#料理", "#買い物"], "前のタグは元の場所へ戻る")
            XCTAssertNil(moved.changedNotionOrder(from: options))
        }
    }

    func testMovingAllDownLeavesOneTagAbove() {
        let moved = moving(0, to: 2, in: lineup())
        XCTAssertEqual(moved.rows.map(\.label), ["#料理", "すべて", "#買い物", "#仕事"])
    }

    func testReorderBelowAllChangesNotionOrder() {
        XCTAssertEqual(moving(1, to: 3, in: lineup()).changedNotionOrder(from: options), ["買い物", "仕事", "料理"])
        // 先頭のタグは、Notionでは1つ前だったタグの後ろのまま
        XCTAssertEqual(
            moving(2, to: 3, in: lineup(first: "買い物")).changedNotionOrder(from: options), ["仕事", "料理", "買い物"]
        )
    }

    func testColorChangeDoesNotChangeTheOrder() {
        for first in [nil, "買い物"] {
            var changed = lineup(first: first)
            changed.setColor(.red, of: "買い物")
            XCTAssertNil(changed.changedNotionOrder(from: options))
            XCTAssertEqual(changed.changedColors(from: options), ["買い物": .red])
        }
        XCTAssertEqual(lineup().changedColors(from: options), [:])
    }

    func testMovingFirstBelowAllStopsUsingIt() {
        let moved = moving(0, to: 1, in: lineup(first: "料理"))
        XCTAssertNil(moved.first)
        XCTAssertNil(moved.changedNotionOrder(from: options))
    }
}

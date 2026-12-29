import NotionKit
import XCTest
@testable import NotionCard

/// `#タグ` → マルチセレクト（docs/editing.md 2.3）。
final class TagInputTests: XCTestCase {
    private let options = [
        SelectOption(id: "1", name: "料理", color: .orange),
        SelectOption(id: "2", name: "買い物", color: .green),
        SelectOption(id: "3", name: "お料理メモ", color: .blue),
        SelectOption(id: "4", name: "Swift", color: .red),
    ]

    func testQueryAtLineStartAndAfterSpace() {
        XCTAssertEqual(TagInput.query(in: "#料", cursor: 2), HashtagQuery(start: 0, end: 2, name: "料"))
        XCTAssertEqual(TagInput.query(in: "卵 #買い", cursor: 5), HashtagQuery(start: 2, end: 5, name: "買い"))
        XCTAssertEqual(TagInput.query(in: "卵 ＃買い", cursor: 5)?.name, "買い", "全角の＃も")
        XCTAssertEqual(TagInput.query(in: "#", cursor: 1)?.name, "", "#だけでも候補は出す")
    }

    func testNoQueryWhenNotATag() {
        XCTAssertNil(TagInput.query(in: "C#", cursor: 2), "#の直前が空白でない")
        XCTAssertNil(TagInput.query(in: "#料理 です", cursor: 6), "空白のあと")
        XCTAssertNil(TagInput.query(in: "卵", cursor: 1))
        XCTAssertNil(TagInput.query(in: "", cursor: 0))
    }

    func testConvertible() {
        XCTAssertTrue(HashtagQuery(start: 0, end: 3, name: "料理").isConvertible)
        XCTAssertFalse(HashtagQuery(start: 0, end: 2, name: "1").isConvertible, "#1 は変えない")
        XCTAssertFalse(HashtagQuery(start: 0, end: 1, name: "").isConvertible, "# は見出しの記法")
    }

    func testCandidatesPrefixFirstThenContains() {
        let names = TagInput.candidates(options, matching: "料理", excluding: []).map(\.name)
        XCTAssertEqual(names, ["料理", "お料理メモ"])
        XCTAssertEqual(TagInput.candidates(options, matching: "swi", excluding: []).map(\.name), ["Swift"])
        XCTAssertEqual(TagInput.candidates(options, matching: "", excluding: ["料理"]).map(\.name), ["買い物", "お料理メモ", "Swift"],
                       "付いているタグは出さない")
    }

    func testNewTagOnlyWhenNoSameName() {
        XCTAssertEqual(TagInput.newTagName(HashtagQuery(start: 0, end: 5, name: "ラーメン"), options: options), "ラーメン")
        XCTAssertNil(TagInput.newTagName(HashtagQuery(start: 0, end: 3, name: "料理"), options: options))
        XCTAssertNil(TagInput.newTagName(HashtagQuery(start: 0, end: 6, name: "swift"), options: options))
        XCTAssertEqual(TagInput.option(named: "swift", in: options).id, "4", "同じ名前なら既存の選択肢")
        XCTAssertEqual(TagInput.option(named: "ラーメン", in: options).color, .default, "新しいタグは送る前はグレー")
    }

    func testPickerRowsAttachedFirstThenNotionOrder() {
        let names = TagInput.pickerRows(options, attached: ["Swift", "買い物"], search: "").map(\.name)
        XCTAssertEqual(names, ["買い物", "Swift", "料理", "お料理メモ"])
        XCTAssertEqual(TagInput.pickerRows(options, attached: ["お料理メモ"], search: "料理").map(\.name), ["お料理メモ", "料理"],
                       "絞っても付いているものが先")
        XCTAssertEqual(TagInput.pickerRows(options, attached: [], search: " swi ").map(\.name), ["Swift"])
    }

    func testPickerChangeComparesWithWhenOpened() {
        func change(_ name: String, _ attached: Set<String>) -> TagInput.PickerChange? {
            TagInput.pickerChange(name, original: ["料理"], attached: attached)
        }
        XCTAssertEqual(change("買い物", ["料理", "買い物"]), .added)
        XCTAssertEqual(change("料理", ["買い物"]), .removed)
        XCTAssertNil(change("料理", ["料理"]), "外して付け直したら、元のまま")
        XCTAssertNil(change("買い物", ["料理"]))
    }

    func testPickerNewTagName() {
        XCTAssertEqual(TagInput.newTagName(search: "ラーメン", options: options), "ラーメン")
        XCTAssertEqual(TagInput.newTagName(search: "#ラーメン", options: options), "ラーメン", "先頭の#は取る")
        XCTAssertNil(TagInput.newTagName(search: "SWIFT", options: options), "同じ名前があれば作らない")
        XCTAssertNil(TagInput.newTagName(search: "  ", options: options))
        XCTAssertNil(TagInput.newTagName(search: "ラー メン", options: options), "空白を含む名前は作らない")
    }

    func testRemovingTagTextFromLine() {
        func remove(_ text: String, cursor: Int) -> (String, Int) {
            let query = TagInput.query(in: text, cursor: cursor)!
            let result = TagInput.removing(query, from: text)
            return (result.text, result.cursor)
        }
        XCTAssertTrue(remove("卵 #買い物", cursor: 6) == ("卵", 1), "末尾の空白は残さない")
        XCTAssertTrue(remove("#料理", cursor: 3) == ("", 0))
        XCTAssertTrue(remove("#料理 カレー", cursor: 3) == ("カレー", 0), "行頭なら後ろの空白を詰める")
        XCTAssertTrue(remove("卵 #買い物 牛乳", cursor: 6) == ("卵 牛乳", 1), "空白が2つ並ばない")
    }
}

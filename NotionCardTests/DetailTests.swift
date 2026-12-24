import NoteStore
import NotionKit
import SwiftUI
import XCTest
@testable import NotionCard

final class DetailTests: XCTestCase {
    private func block(_ type: String, _ text: String = "") throws -> Block {
        let json = #"""
        {"id":"\#(UUID().uuidString)","type":"\#(type)","has_children":false,"last_edited_time":"2026-12-01T00:00:00.000Z",
         "\#(type)":{"rich_text":[\#(Samples.richText(text))],"color":"default"}}
        """#
        return try Block.decode(json: Data(json.utf8))
    }

    func testNumberedListRestartsAfterOtherBlocks() throws {
        let blocks = try [
            block("numbered_list_item", "a"), block("numbered_list_item", "b"),
            block("paragraph", "間"),
            block("numbered_list_item", "c"),
        ]
        XCTAssertEqual(BlockNumbering.numbers(for: blocks), [1, 2, nil, 1])
    }

    func testRichTextKeepsTextAndLink() throws {
        let json = #"""
        [{"type":"text","plain_text":"太字","href":null,"annotations":{"bold":true,"italic":false,"strikethrough":false,"underline":false,"code":false,"color":"red"}},
         {"type":"text","plain_text":"リンク","href":"https://example.com","annotations":{"bold":false,"italic":false,"strikethrough":false,"underline":false,"code":false,"color":"default"}}]
        """#
        let texts = try JSONDecoder().decode([RichText].self, from: Data(json.utf8))

        let attributed = RichTextRenderer.attributed(texts)

        XCTAssertEqual(String(attributed.characters), "太字リンク")
        let link = attributed.runs.compactMap(\.link).first
        XCTAssertEqual(link, URL(string: "https://example.com"))
    }

    func testDateMentionIsShownAsDate() throws {
        let json = #"""
        [{"type":"mention","mention":{"type":"date","date":{"start":"2001-06-21","end":null,"time_zone":null}},"plain_text":"2001-06-21","href":null,"annotations":{"bold":false,"italic":false,"strikethrough":false,"underline":false,"code":false,"color":"default"}}]
        """#
        let texts = try JSONDecoder().decode([RichText].self, from: Data(json.utf8))

        XCTAssertEqual(String(RichTextRenderer.attributed(texts).characters), "@2001年6月21日")
        let card = RichTextRenderer.attributed(texts.textWithDates + "まで", font: .body)
        XCTAssertEqual(String(card.characters), "@2001年6月21日まで")
    }

    func testUserMentionIsShownInMentionStyle() throws {
        let plain = #""href":null,"annotations":{"bold":false,"italic":false,"strikethrough":false,"underline":false,"code":false,"color":"default"}"#
        let json = """
        [{"type":"mention","mention":{"type":"user","user":{"object":"user","id":"u1"}},"plain_text":"@山田",\(plain)},
         {"type":"text","plain_text":"に渡す",\(plain)}]
        """
        let attributed = RichTextRenderer.attributed(try JSONDecoder().decode([RichText].self, from: Data(json.utf8)))

        XCTAssertEqual(String(attributed.characters), "@山田に渡す", "@は重ねない")
        XCTAssertEqual(attributed.runs.map { $0.swiftUI.foregroundColor != nil }, [true, true, false], "人の名前だけ色を変える")
    }

    func testNotionColorsMapToTextOrBackground() {
        XCTAssertNotNil(RichTextRenderer.textColor(.blue))
        XCTAssertNil(RichTextRenderer.backgroundColor(.blue))
        XCTAssertNil(RichTextRenderer.textColor(.blueBackground))
        XCTAssertNotNil(RichTextRenderer.backgroundColor(.blueBackground))
        XCTAssertNil(RichTextRenderer.textColor(.default))
    }

    func testToDoProgressCountsNestedItems() throws {
        let todo = { (checked: Bool) -> Block in
            try! Block.decode(json: Data(Samples.toDo(id: UUID().uuidString, text: "x", checked: checked).utf8))
        }
        let blocks = [
            StoredBlock(block: todo(true), children: [StoredBlock(block: todo(false), children: [])]),
            StoredBlock(block: try block("paragraph", "メモ"), children: []),
            StoredBlock(block: todo(true), children: []),
        ]
        let count = ToDoProgress.count(blocks)
        XCTAssertEqual(count.done, 2)
        XCTAssertEqual(count.total, 3)
    }

    func testUnsupportedBlockNames() {
        XCTAssertEqual(BlockTypeName.japanese("bookmark"), "ブックマーク")
        XCTAssertEqual(BlockTypeName.japanese("something_new"), "対応していないブロック（something_new）")
    }

    // MARK: - M8

    func testChildrenOfToggleCalloutAndTableAreShownInside() throws {
        XCTAssertTrue(BlockView.showsChildrenBelow(try block("bulleted_list_item", "a")))
        XCTAssertFalse(BlockView.showsChildrenBelow(try block("toggle", "a")), "トグルの中身は開いたときだけ")
        XCTAssertFalse(BlockView.showsChildrenBelow(try block("callout", "a")), "コールアウトの中に出す")
        XCTAssertTrue(BlockView.showsChildrenBelow(try block("heading_2", "a")))

        let toggleHeading = try Block.decode(json: Data(#"""
        {"id":"h","type":"heading_2","has_children":true,"last_edited_time":"2026-12-01T00:00:00.000Z",
         "heading_2":{"rich_text":[\#(Samples.richText("見出し"))],"color":"default","is_toggleable":true}}
        """#.utf8))
        XCTAssertFalse(BlockView.showsChildrenBelow(toggleHeading), "見出しのトグルも開いたときだけ")
    }

    func testColumnsShowOnlyColumnsWithContent() throws {
        func container(_ id: String, _ type: String) throws -> Block {
            try Block.decode(json: Data(#"{"id":"\#(id)","type":"\#(type)","has_children":true,"last_edited_time":"2026-12-01T00:00:00.000Z","\#(type)":{}}"#.utf8))
        }
        let list = try container("cl", "column_list")
        XCTAssertEqual(list.content, .columnList)
        XCTAssertFalse(BlockView.showsChildrenBelow(list), "列は段組みの中に出す（字下げしない）")

        let text = StoredBlock(block: try block("paragraph", "2人分"), children: [])
        let columns = [
            StoredBlock(block: try container("c1", "column"), children: [text]),
            StoredBlock(block: try container("c2", "column"), children: []),
            StoredBlock(block: try container("c3", "column"), children: [text]),
        ]
        XCTAssertEqual(ColumnsBlockView.visibleColumns(columns).map(\.id), ["c1", "c3"], "空の列は線が余るので出さない")
    }

    func testCalloutBackgroundUsesBackgroundColorsOnly() {
        XCTAssertEqual(CalloutBlockView.background(.red), Palette.codeBackground, "文字色の指定は背景にしない")
        XCTAssertEqual(CalloutBlockView.background(nil), Palette.codeBackground)
    }
}

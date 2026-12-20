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
}

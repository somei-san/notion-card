import XCTest
@testable import NotionKit

final class ModelDecodingTests: XCTestCase {
    func testDecodesPagesFromQuery() throws {
        let list = try NotionJSON.decoder.decode(NotionList<NotionPage>.self, from: Fixture.data("query_data_source"))

        XCTAssertTrue(list.hasMore)
        XCTAssertEqual(list.nextCursor, "cursor-2")
        let page = try XCTUnwrap(list.results.first)
        XCTAssertEqual(page.title, "買い物リスト")
        XCTAssertFalse(page.inTrash)
        XCTAssertEqual(page.lastEditedTime, ISO8601DateFormatter().date(from: "2026-12-18T22:31:00Z"))

        // プロパティ名のアンダースコアはそのまま残る（キーの自動変換をしない）
        let tags = page.multiSelect(named: "tag_list")
        XCTAssertEqual(tags.map(\.name), ["買い物", "週末"])
        XCTAssertEqual(tags.map(\.color), [.green, .default], "知らない色は default にする")

        // 使わない型のプロパティも読み飛ばせる
        XCTAssertEqual(page.properties["作成者"]?.type, "created_by")
    }

    func testDecodesBlocks() throws {
        let list = try NotionJSON.decoder.decode(NotionList<Block>.self, from: Fixture.data("block_children"))
        let blocks = list.results

        XCTAssertEqual(blocks.count, 5)
        XCTAssertNil(list.nextCursor)

        guard case let .heading2(heading) = blocks[0].content else { return XCTFail("見出し2のはず") }
        XCTAssertEqual(heading.richText.plainText, "野菜")
        XCTAssertTrue(heading.richText[0].annotations.bold)

        guard case let .toDo(toDo) = blocks[1].content else { return XCTFail("ToDoのはず") }
        XCTAssertEqual(toDo.richText.plainText, "にんじん")
        XCTAssertTrue(toDo.checked)

        XCTAssertEqual(blocks[2].content, .divider, "ミリ秒のない日時も読める")

        XCTAssertEqual(blocks[3].type, "bookmark")
        XCTAssertEqual(blocks[3].content, .unsupported)

        guard case let .bulletedListItem(item) = blocks[4].content else { return XCTFail("箇条書きのはず") }
        XCTAssertTrue(blocks[4].hasChildren)
        XCTAssertEqual(item.richText.plainText, "詳しくはこちら")
        XCTAssertEqual(item.richText[1].href, "https://example.com")
        XCTAssertEqual(item.richText[1].annotations.color, .blue)
    }

    func testDataSourceListsMultiSelectProperties() throws {
        let dataSource = try NotionJSON.decoder.decode(DataSource.self, from: Fixture.data("data_source"))

        XCTAssertEqual(dataSource.title.plainText, "ノート")
        XCTAssertEqual(dataSource.multiSelectProperties.map(\.name).sorted(), ["タグ", "場所"])
        let tag = try XCTUnwrap(dataSource.properties["タグ"]?.multiSelect)
        XCTAssertEqual(tag.options.map(\.name), ["料理", "筋トレ"])
        XCTAssertEqual(dataSource.parent?.databaseId, "1a2b3c4d-0000-1111-2222-333344445555")
        XCTAssertEqual(dataSource.notionURL?.absoluteString, "https://www.notion.so/1a2b3c4d000011112222333344445555")
    }

    func testOlderArchivedFieldIsReadAsInTrash() throws {
        let json = #"""
        {"id":"p1","created_time":"2026-01-01T00:00:00.000Z","last_edited_time":"2026-01-01T00:00:00.000Z",
         "url":"https://www.notion.so/p1","archived":true,"properties":{}}
        """#
        let page = try NotionJSON.decoder.decode(NotionPage.self, from: Data(json.utf8))
        XCTAssertTrue(page.inTrash)
    }
}

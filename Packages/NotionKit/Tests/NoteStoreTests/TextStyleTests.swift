import NotionKit
import XCTest
@testable import NoteStore

/// 装飾のある行の文字を書き換えたときの、装飾の付け直し（issue #18）。
final class TextStyleTests: XCTestCase {
    private let bold = TextStyle(bold: true)
    private let url = "https://example.com/a"

    private func block(_ pieces: (String, TextStyle)...) -> EditableBlock {
        EditableBlock(kind: .paragraph, text: pieces.map(\.0).joined(), checked: false,
                      runs: StyledText.runs(pieces.flatMap { Array(repeating: $0.1, count: $0.0.count) }))
    }

    private func link(_ url: String) -> TextStyle { TextStyle(link: url) }

    func testTypingInsideAndAfterBoldIsBold() {
        let line = block(("卵を", .plain), ("必ず", bold), ("買う", .plain))
        XCTAssertEqual(line.replacingText(with: "卵を必ーず買う"), block(("卵を", .plain), ("必ーず", bold), ("買う", .plain)))
        XCTAssertEqual(line.replacingText(with: "卵を必ずね買う"), block(("卵を", .plain), ("必ずね", bold), ("買う", .plain)))
        XCTAssertEqual(line.replacingText(with: "卵をも必ず買う"), block(("卵をも", .plain), ("必ず", bold), ("買う", .plain)))
        XCTAssertEqual(line.replacingText(with: "買う"), block(("買う", .plain)))
    }

    func testReplacingSelectionTakesStyleOfItsStart() {
        let line = block(("卵を", .plain), ("必ず", bold), ("買う", .plain))
        XCTAssertEqual(line.replacingText(with: "卵を今日"), block(("卵を", .plain), ("今日", bold)))
    }

    func testTypingAroundNamedLink() {
        let line = block(("お店", link(url)))
        XCTAssertEqual(line.replacingText(with: "お店へ"), block(("お店", link(url)), ("へ", .plain)), "すぐ後ろはリンクにしない")
        XCTAssertEqual(line.replacingText(with: "お店abc"), block(("お店", link(url)), ("abc", .plain)))
        XCTAssertEqual(line.replacingText(with: "お花店"), block(("お花店", link(url))), "名前だけ変わる")
        XCTAssertEqual(line.replacingText(with: "新お店"), block(("新", .plain), ("お店", link(url))))
    }

    func testBareURLFollowsItsText() {
        let line = block(("見る ", .plain), (url, link(url)))
        XCTAssertEqual(line.replacingText(with: "見る https://example.com/b"),
                       block(("見る ", .plain), ("https://example.com/b", link("https://example.com/b"))))
        XCTAssertEqual(line.replacingText(with: "見る https://example.com/ab"),
                       block(("見る ", .plain), ("https://example.com/ab", link("https://example.com/ab"))), "末尾の続き")
        XCTAssertEqual(line.replacingText(with: "見る \(url) を"), block(("見る ", .plain), (url, link(url)), (" を", .plain)))
        XCTAssertEqual(line.replacingText(with: "見る \(url)を"), block(("見る ", .plain), (url, link(url)), ("を", .plain)))
        XCTAssertEqual(line.replacingText(with: "見る ttps://example.com/a").runs, [], "URLでなくなったら外す")
    }

    func testSplitAndMergeKeepStyles() {
        let line = block(("卵を", .plain), ("必ず", bold), (url, link(url)))
        XCTAssertEqual(line.slice(0 ..< 3), block(("卵を", .plain), ("必", bold)))
        XCTAssertEqual(line.slice(3 ..< 4).appending(block(("お店", link(url)))), block(("ず", bold), ("お店", link(url))))
        XCTAssertEqual(line.slice(4 ..< line.text.count - 2), block(("https://example.com", link("https://example.com"))))
        XCTAssertEqual(line.converted(to: .heading2).runs, line.runs)
    }

    func testRestyleChangesOnlySelectedText() {
        let line = block(("卵を必ず買う", .plain)).restyled(in: 2 ..< 4) { $0.bold = true }
        XCTAssertEqual(line, block(("卵を", .plain), ("必ず", bold), ("買う", .plain)))
        XCTAssertEqual(line.commonStyle(in: 2 ..< 4), bold)
        XCTAssertEqual(line.commonStyle(in: 1 ..< 4), .plain, "一部だけなら付いていない")
        XCTAssertEqual(line.commonStyle(in: 3 ..< 3), .plain)
        let red = line.restyled(in: 0 ..< 6) { $0.color = .red }
        XCTAssertEqual(red.commonStyle(in: 0 ..< 6), TextStyle(color: .red))
        XCTAssertEqual(red.restyled(in: 0 ..< 6) { $0 = .plain }.runs, [])
        XCTAssertEqual(line.restyled(in: 4 ..< 99) { $0.bold = true }.commonStyle(in: 2 ..< 6), bold)
    }

    func testLinkURLFromInput() {
        XCTAssertEqual(LinkText.url(from: " https://example.com/a "), "https://example.com/a")
        XCTAssertEqual(LinkText.url(from: "example.com"), "https://example.com")
        XCTAssertNil(LinkText.url(from: ""))
        XCTAssertNil(LinkText.url(from: "お店"))
        XCTAssertNil(LinkText.url(from: "https://"))
        XCTAssertNil(LinkText.url(from: "javascript://example.com"))
        XCTAssertNil(LinkText.url(from: "お店 example.com"))
    }

    func testDateInsideLinkIsNotLink() {
        let date = DateMention(start: "2026-12-25")
        let line = block(("お店@へ", link(url))).replacingText(with: "お店\(date.token)へ")
        XCTAssertEqual(line, block(("お店", link(url)), (date.token, .plain), ("へ", link(url))))
    }

    func testQueueFromOlderVersionDecodes() throws {
        let old = Data(#"{"kind":"paragraph","text":"卵","checked":false}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(EditableBlock.self, from: old), EditableBlock(kind: .paragraph, text: "卵"))
        let line = block(("卵", bold), ("お店", link(url)))
        XCTAssertEqual(try JSONDecoder().decode(EditableBlock.self, from: JSONEncoder().encode(line)), line)
    }

    func testLineWithPageLinkOrMentionIsNotEditable() throws {
        func editable(type: String, href: String) throws -> EditableBlock? {
            let json = """
            {"object":"block","id":"x","type":"paragraph","has_children":false,"last_edited_time":"2026-12-24T11:00:00.000Z",
             "paragraph":{"color":"default","rich_text":[{"type":"\(type)","plain_text":"卵","href":"\(href)",
              "annotations":{"bold":false,"italic":false,"strikethrough":false,"underline":false,"code":false,"color":"default"}}]}}
            """
            return EditableBlock(try Block.decode(json: Data(json.utf8)))
        }
        XCTAssertNotNil(try editable(type: "text", href: url))
        XCTAssertNil(try editable(type: "text", href: "/0123456789abcdef"))
        XCTAssertNil(try editable(type: "mention", href: url))
    }
}

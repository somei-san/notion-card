import XCTest
@testable import NotionKit

final class DateMentionTests: XCTestCase {
    private let dates = [
        DateMention(start: "2026-12-25"),
        DateMention(start: "2026-12-25T09:00:00.000+09:00", end: "2026-12-26T09:00:00.000+09:00"),
        DateMention(start: "2026-12-25T09:00:00.000-08:00", timeZone: "America/Los_Angeles"),
    ]

    func testTokenIsOneCharacterAndReadsBack() {
        for date in dates {
            XCTAssertEqual(date.token.count, 1, "行を分ける・カーソルを数える処理で1文字として扱える")
            XCTAssertEqual(DateMention(token: Character(date.token)), date)
            let text = "あ" + date.token + "い"
            XCTAssertEqual(text.count, 3)
            XCTAssertEqual(DateMention.segments(of: text), [.text("あ"), .date(date), .text("い")])
        }
        XCTAssertNil(DateMention(token: "あ"))
        XCTAssertNil(DateMention(token: "\u{FFFC}"))
        XCTAssertNil(DateMention(token: "🏴󠁧󠁢󠁥󠁮󠁧󠁿"), "タグ文字を使う絵文字")
    }

    func testRequestDropsOffsetWhenTimeZoneIsSent() throws {
        let mention = try XCTUnwrap(dates[2].requestRichText["mention"] as? [String: Any])
        let date = try XCTUnwrap(mention["date"] as? [String: Any])
        XCTAssertEqual(date["start"] as? String, "2026-12-25T09:00:00.000")
        XCTAssertEqual(date["time_zone"] as? String, "America/Los_Angeles")
        XCTAssertNil(date["end"])
    }

    func testDecodesOnlyDateMentionsAsDates() throws {
        let plain = #""href":null,"annotations":{"bold":false,"italic":false,"strikethrough":false,"underline":false,"code":false,"color":"default"}"#
        let json = """
        [{"type":"mention","mention":{"type":"date","date":{"start":"2026-06-21","end":null,"time_zone":null}},"plain_text":"2026-06-21",\(plain)},
         {"type":"mention","mention":{"type":"user","user":{"object":"user","id":"u1"}},"plain_text":"@人",\(plain)}]
        """
        let texts = try JSONDecoder().decode([RichText].self, from: Data(json.utf8))
        XCTAssertEqual(texts[0].date, DateMention(start: "2026-06-21"))
        XCTAssertNil(texts[1].date)
        XCTAssertEqual(texts.map(\.isUserMention), [false, true])
        XCTAssertEqual(texts.plainText, "2026-06-21@人")
        XCTAssertEqual(texts.textWithDates, DateMention(start: "2026-06-21").token + "@人")
    }
}

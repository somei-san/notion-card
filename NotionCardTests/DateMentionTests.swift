import Foundation
import NotionKit
import XCTest
@testable import NotionCard

/// `@` で入れる日付（issue #51、docs/editing.md 2.5）。
final class DateMentionTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return calendar
    }()
    /// 2026-12-24（木）20:00
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 20))! }

    private func label(_ start: String, _ end: String? = nil, zone: String? = nil) -> String {
        DateLabel.text(DateMention(start: start, end: end, timeZone: zone), now: now, calendar: calendar)
    }

    private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    func testLabels() {
        XCTAssertEqual(label("2026-12-24"), "今日")
        XCTAssertEqual(label("2026-12-25"), "明日")
        XCTAssertEqual(label("2026-12-23"), "昨日")
        XCTAssertEqual(label("2026-06-21"), "6月21日")
        XCTAssertEqual(label("2025-06-21"), "2025年6月21日")
        XCTAssertEqual(label("2026-12-25T09:00:00.000+09:00"), "明日 9:00")
        XCTAssertEqual(label("2026-12-24T23:30:00.000Z"), "明日 8:30", "端末の時差での日付にする")
        XCTAssertEqual(label("2026-12-25T09:00:00", zone: "Asia/Tokyo"), "明日 9:00")
    }

    func testRangeLabels() {
        XCTAssertEqual(label("2026-06-21", "2026-06-23"), "6月21日〜23日")
        XCTAssertEqual(label("2026-06-21", "2026-07-02"), "6月21日〜7月2日")
        XCTAssertEqual(label("2026-12-24", "2027-01-03"), "12月24日〜2027年1月3日")
        XCTAssertEqual(label("2026-06-21T09:00:00+09:00", "2026-06-21T10:30:00+09:00"), "6月21日 9:00〜10:30")
    }

    func testMovingKeepsTimeAndShiftsEnd() {
        let range = DateMention(start: "2026-12-30T09:00:00.000+09:00", end: "2026-12-31T10:00:00.000+09:00")
        XCTAssertEqual(
            DateLabel.moving(range, to: day(2027, 1, 2), calendar: calendar),
            DateMention(start: "2027-01-02T09:00:00.000+09:00", end: "2027-01-03T10:00:00.000+09:00")
        )
        XCTAssertEqual(
            DateLabel.moving(DateMention(start: "2026-12-25"), to: day(2026, 12, 1), calendar: calendar),
            DateMention(start: "2026-12-01")
        )
    }

    func testTimeOnAndOff() {
        let on = DateLabel.settingTime(DateMention(start: "2026-12-25", end: "2026-12-26"), hour: 9, minute: 5, calendar: calendar)
        XCTAssertEqual(on, DateMention(start: "2026-12-25T09:05:00+09:00", end: "2026-12-26T09:05:00+09:00"))
        XCTAssertEqual(DateLabel.removingTime(on, calendar: calendar), DateMention(start: "2026-12-25", end: "2026-12-26"))
    }

    func testQuery() {
        XCTAssertEqual(DateInput.query(in: "@", cursor: 1), DateQuery(start: 0, end: 1, name: ""))
        XCTAssertEqual(DateInput.query(in: "提出は＠あし", cursor: 6), DateQuery(start: 3, end: 6, name: "あし"))
        XCTAssertNil(DateInput.query(in: "me@example", cursor: 10), "メールアドレス")
        XCTAssertNil(DateInput.query(in: "@今日 まで", cursor: 6), "空白のあとは対象外")
        XCTAssertNil(DateInput.query(in: "ただの文字", cursor: 5))
    }

    private func titles(_ name: String) -> [String] {
        DateInput.candidates(name, now: now, calendar: calendar).map(\.title)
    }

    func testCandidates() {
        let first = DateInput.candidates("", now: now, calendar: calendar)
        XCTAssertEqual(first.map(\.title), ["今日", "明日"])
        XCTAssertEqual(first.map(\.detail), ["12/24（木）", "12/25（金）"])
        XCTAssertEqual(first.map(\.date.start), ["2026-12-24", "2026-12-25"])
        XCTAssertEqual(titles("あ"), ["明日", "明後日"])
        XCTAssertEqual(titles("今"), ["今日"])
        XCTAssertEqual(titles("12/31"), ["12月31日"])
        XCTAssertEqual(titles("１２月３１日"), ["12月31日"])
        XCTAssertEqual(titles("6/21"), ["2027年6月21日", "6月21日"], "過ぎた日は来年を先に")
        XCTAssertEqual(titles("2025/6/21"), ["2025年6月21日"])
        XCTAssertEqual(titles("2/30"), [])
        XCTAssertEqual(titles("山田"), [])
    }

    func testDisplayText() {
        let text = DateMention(start: "2026-12-25").token + " までに本を返す"
        XCTAssertEqual(DateLabel.display(text, now: now, calendar: calendar), "@明日 までに本を返す")
    }
}

import Foundation
import NotionKit
import XCTest
@testable import NotionCard

/// `@` で入れる日付（issue #51、docs/spec.md 4.6）。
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

    func testDisplayText() {
        let text = DateMention(start: "2026-12-25").token + " までに本を返す"
        XCTAssertEqual(DateLabel.display(text, now: now, calendar: calendar), "@明日 までに本を返す")
    }
}

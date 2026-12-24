import XCTest
@testable import NotionCard

final class SearchHighlightTests: XCTestCase {
    private func hits(_ text: String, _ query: String) -> [String] {
        SearchHighlight.ranges(in: text, query: query).map { String(text[$0]) }
    }

    func testFindsEveryTerm() {
        XCTAssertEqual(hits("カレーとカレーうどん", "カレー"), ["カレー", "カレー"])
        XCTAssertEqual(hits("牛乳とパンを買う", "パン　牛乳"), ["パン", "牛乳"], "全角の空白でも区切る")
        XCTAssertEqual(hits("Swiftのメモ", "swift ＳＷＩＦＴ"), ["Swift", "Swift"])
    }

    func testNoHits() {
        XCTAssertTrue(hits("カレー", "").isEmpty)
        XCTAssertTrue(hits("", "カレー").isEmpty)
        XCTAssertTrue(hits("カレー", "うどん").isEmpty)
    }

    func testRecentSearchesKeepNewestWithoutDuplicates() {
        var settings = AppSettings()
        for query in ["牛乳", " カレー ", "牛乳", "  "] { settings.rememberSearch(query) }
        XCTAssertEqual(settings.recentSearches, ["牛乳", "カレー"])

        for i in 1...20 { settings.rememberSearch("\(i)") }
        XCTAssertEqual(settings.recentSearches.count, AppSettings.recentSearchesLimit)
        XCTAssertEqual(settings.recentSearches.first, "20")

        settings.clearRecentSearches()
        XCTAssertTrue(settings.recentSearches.isEmpty)
    }
}

import XCTest
@testable import NotionCard

final class SearchHighlightTests: XCTestCase {
    func testColorsOnlyTheHits() {
        let text = SearchHighlight.attributed("🍅と牛乳とパン", hits: [3..<5, 6..<8])
        let colored = text.runs.filter { $0.backgroundColor != nil }.map { String(text[$0.range].characters) }
        XCTAssertEqual(colored, ["牛乳", "パン"])
    }

    func testIgnoresHitsOutsideTheText() {
        let text = SearchHighlight.attributed("牛乳", hits: [1..<5])
        XCTAssertTrue(text.runs.allSatisfy { $0.backgroundColor == nil })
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

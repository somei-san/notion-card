import XCTest
@testable import NotionCard

final class SearchLogicTests: XCTestCase {
    private func matched(_ text: String, _ query: String) -> [String] {
        SearchLogic.matches(in: text, query: query).map { String(text[$0]) }
    }

    func testMatchesEveryTermInOrder() {
        XCTAssertEqual(matched("牛乳と卵と牛乳", "卵　牛乳"), ["牛乳", "卵", "牛乳"], "全角の空白でも区切る")
        XCTAssertEqual(matched("Swift と ＳＷＩＦＴ", "swift"), ["Swift", "ＳＷＩＦＴ"], "大文字と全角の違いは見ない")
        XCTAssertTrue(matched("牛乳", "").isEmpty)
        XCTAssertTrue(matched("", "牛乳").isEmpty)
    }

    func testOverlappingMatchesAreMerged() {
        XCTAssertEqual(matched("東京都庁", "東京都 京都"), ["東京都"])
        XCTAssertEqual(matched("買い物リスト", "買い物 リスト"), ["買い物リスト"], "隣どうしもつなげる")
    }

    func testRecentSearches() {
        XCTAssertEqual(SearchLogic.remembering(" 牛乳　卵 ", in: ["Swift"]), ["牛乳 卵", "Swift"])
        XCTAssertEqual(SearchLogic.remembering("swift", in: ["牛乳", "Swift"]), ["swift", "牛乳"], "同じ語は1つ")
        XCTAssertEqual(SearchLogic.remembering("  ", in: ["牛乳"]), ["牛乳"])
        XCTAssertEqual(SearchLogic.remembering("新", in: (1...8).map(String.init)).count, SearchLogic.maxRecentSearches)
    }
}

@testable import NotionCard
import XCTest

/// 遅れて来た画面の更新で、打った文字とカーソルを戻さない
final class WrittenTextsTests: XCTestCase {
    private var texts = WrittenTexts()

    func testUpdatesBehindTypingAreOutdated() {
        XCTAssertFalse(texts.isOutdated(""))
        texts.wrote("出")
        texts.wrote("出発")
        texts.wrote("出発は")
        XCTAssertTrue(texts.isOutdated(""), "打つ前の文字")
        XCTAssertTrue(texts.isOutdated("出"))
        XCTAssertFalse(texts.isOutdated("出発は"))
        XCTAssertFalse(texts.isOutdated("出発は"), "同じ文字でもう一度更新が来た")
    }

    /// Notionに合わせたときやタグにしたときなど、入力欄の外で変わった文字は、そのまま出す
    func testChangesFromOutsideAreShown() {
        XCTAssertFalse(texts.isOutdated("牛乳"))
        texts.wrote("牛乳と")
        XCTAssertFalse(texts.isOutdated("豆乳"))
        XCTAssertFalse(texts.isOutdated("牛乳"), "外で変わったあとは、前の書き込みを忘れる")
    }

    /// 「- 」を打つと記法が消えて空になる
    func testShortcutThatEmptiesTheLine() {
        XCTAssertFalse(texts.isOutdated(""))
        texts.wrote("-")
        texts.wrote("")
        XCTAssertTrue(texts.isOutdated("-"))
        XCTAssertFalse(texts.isOutdated(""))
    }
}

import NotionKit
import XCTest
@testable import NotionCard

/// アプリのターゲットがビルドでき、NotionKit とつながっていることの確認。
/// 画面のロジックのテストはM1以降でここに足す。
final class NotionCardTests: XCTestCase {
    func testAppLinksNotionKit() {
        XCTAssertFalse(NotionClient.defaultVersion.isEmpty)
    }
}

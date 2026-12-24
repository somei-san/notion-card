import SwiftUI
import XCTest
@testable import NotionCard

@MainActor
final class CappedWidthTests: XCTestCase {
    private func size(_ text: String) -> CGSize {
        let view = CappedWidth(maxWidth: 200) {
            Text(text).font(.system(size: 22, weight: .bold)).lineLimit(1)
        }
        return UIHostingController(rootView: view).sizeThatFits(in: CGSize(width: 1000, height: 1000))
    }

    func testLongNameStopsAtMaximumOnOneLine() {
        let short = size("ノート")
        let long = size("仕事のメモとアイデアをためておくデータベース")

        XCTAssertEqual(long.width, 200, accuracy: 1)
        XCTAssertEqual(long.height, short.height, accuracy: 1, "折り返さない")
        XCTAssertLessThan(short.width, 120, "短い名前は広げない")
    }
}

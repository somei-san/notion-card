@testable import NotionCard
import XCTest

/// 切り替わりの動き（issue #137）
final class SwitchMotionTests: XCTestCase {
    func testReduceMotionTurnsAnimationOff() {
        XCTAssertNil(SwitchMotion.animation(reduceMotion: true))
        XCTAssertNotNil(SwitchMotion.animation(reduceMotion: false))
    }

    /// 開く途中は、上の行ほど先に見える。動きの前後では、全部の行がそろう
    func testCheckedRowsUnrollFromTop() {
        for count in [1, 2, 3, 50] {
            let rows = { (progress: CGFloat) in
                (0 ..< count).map { UnrollEffect.visibility(progress: progress, index: $0, count: count) }
            }
            XCTAssertTrue(rows(0).allSatisfy { $0 == 0 }, "\(count)行")
            XCTAssertTrue(rows(1).allSatisfy { $0 == 1 }, "\(count)行")
            XCTAssertEqual(rows(0.5), rows(0.5).sorted(by: >), "\(count)行")
        }
        XCTAssertGreaterThan(
            UnrollEffect.visibility(progress: 0.5, index: 0, count: 3),
            UnrollEffect.visibility(progress: 0.5, index: 2, count: 3)
        )
    }
}

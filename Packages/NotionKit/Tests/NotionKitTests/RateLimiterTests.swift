import XCTest
@testable import NotionKit

final class RateLimiterTests: XCTestCase {
    func testFirstRequestDoesNotWait() async throws {
        let sleep = SleepRecorder()
        let limiter = RateLimiter(minimumInterval: .seconds(10), sleep: sleep.sleep)

        try await limiter.waitForTurn()

        XCTAssertTrue(sleep.durations.isEmpty)
    }

    func testBackToBackRequestsAreSpaced() async throws {
        let sleep = SleepRecorder()
        let limiter = RateLimiter(minimumInterval: .seconds(10), sleep: sleep.sleep)

        try await limiter.waitForTurn()
        try await limiter.waitForTurn()
        try await limiter.waitForTurn()

        // 2回目は約10秒、3回目は約20秒待つ（スリープを差し替えているので実時間は進まない）
        XCTAssertEqual(sleep.durations.count, 2)
        XCTAssertGreaterThan(sleep.durations[0], .seconds(9))
        XCTAssertGreaterThan(sleep.durations[1], .seconds(19))
    }
}

import Foundation

/// Notion APIの上限（平均3回/秒）を守るため、リクエストの開始に間隔を空ける。
/// 同期は順番に行う前提なので、単純に「前回の開始から一定時間」を待つ。
public actor RateLimiter {
    public typealias Sleep = @Sendable (Duration) async throws -> Void

    private let minimumInterval: Duration
    private let clock = ContinuousClock()
    private let sleep: Sleep
    private var nextAllowed: ContinuousClock.Instant?

    /// - Parameters:
    ///   - minimumInterval: リクエストの間隔。既定は約0.34秒（3回/秒）。
    ///   - sleep: 待ち方。テストで差し替える。
    public init(
        minimumInterval: Duration = .milliseconds(340),
        sleep: @escaping Sleep = { try await Task.sleep(for: $0) }
    ) {
        self.minimumInterval = minimumInterval
        self.sleep = sleep
    }

    /// 次のリクエストを送ってよくなるまで待つ。
    public func waitForTurn() async throws {
        let now = clock.now
        if let nextAllowed, nextAllowed > now {
            let wait = now.duration(to: nextAllowed)
            self.nextAllowed = nextAllowed.advanced(by: minimumInterval)
            try await sleep(wait)
        } else {
            nextAllowed = now.advanced(by: minimumInterval)
        }
    }
}

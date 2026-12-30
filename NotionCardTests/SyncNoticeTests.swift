import XCTest
@testable import NotionCard

/// 一覧の同期の知らせ（issue #25）。
final class SyncNoticeTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var hourAgo: Date { now.addingTimeInterval(-3600) }
    private var fourDaysAgo: Date { now.addingTimeInterval(-4 * 24 * 3600) }

    private func make(
        isOnline: Bool = true,
        syncFailed: Bool = false,
        isDisconnected: Bool = false,
        lastSyncedAt: Date? = nil,
        sendFailureReason: String? = nil,
        failedSendPages: Int = 0,
        mergedPages: Int = 0,
        dismissed: Set<String> = []
    ) -> SyncNotice {
        SyncNotice.make(
            isOnline: isOnline, syncFailed: syncFailed, isDisconnected: isDisconnected,
            lastSyncedAt: lastSyncedAt ?? hourAgo, sendFailureReason: sendFailureReason,
            failedSendPages: failedSendPages, mergedPages: mergedPages, dismissed: dismissed, now: now
        )
    }

    func testNothingWhenSynced() {
        XCTAssertEqual(make(), .none)
    }

    func testQuietLineWhenOfflineOrFailed() {
        XCTAssertEqual(make(isOnline: false).quietLastSynced, .some(hourAgo))
        XCTAssertNil(make(isOnline: false).issue)
        XCTAssertEqual(make(syncFailed: true).quietLastSynced, .some(hourAgo))
    }

    /// 端末から読み終わる前は、保存済みのノートがあっても「まだ同期していません」になるので出さない
    func testNoQuietLineBeforeLoading() {
        func quiet(hasLoaded: Bool) -> Date?? {
            SyncNotice.make(
                hasLoaded: hasLoaded, isOnline: false, syncFailed: false, isDisconnected: false, lastSyncedAt: nil,
                sendFailureReason: nil, failedSendPages: 0, mergedPages: 0, now: now
            ).quietLastSynced
        }
        XCTAssertNil(quiet(hasLoaded: false))
        XCTAssertEqual(quiet(hasLoaded: true), .some(nil), "読み終えて一度も同期していなければ出す")
    }

    func testDisconnectedExplainsInsteadOfQuietLine() {
        let notice = make(syncFailed: false, isDisconnected: true)
        XCTAssertEqual(notice.issue, .disconnected)
        XCTAssertNil(notice.quietLastSynced)
    }

    func testStaleAfterThreeDays() {
        let notice = make(isOnline: false, lastSyncedAt: fourDaysAgo)
        XCTAssertEqual(notice.issue, .stale(lastSyncedAt: fourDaysAgo, isOffline: true))
        XCTAssertNil(notice.quietLastSynced)
        XCTAssertNil(notice.issue?.action, "オフラインなら試すボタンは出さない")
        XCTAssertEqual(make(syncFailed: true, lastSyncedAt: fourDaysAgo).issue?.action, "もう一度試す")
        // 同期できていれば、古くても出さない
        XCTAssertEqual(make(lastSyncedAt: fourDaysAgo), .none)
    }

    func testSendFailedAndMergedKeepQuietLine() {
        let failed = make(isOnline: false, sendFailureReason: "権限がありません", failedSendPages: 2)
        XCTAssertEqual(failed.issue, .sendFailed(pages: 2, reason: "権限がありません"))
        XCTAssertEqual(failed.quietLastSynced, .some(hourAgo))

        let merged = make(mergedPages: 2)
        XCTAssertEqual(merged.issue, .mergedFromNotion(pages: 2))
        XCTAssertEqual(merged.issue?.title(now: now), "2件のノートをNotionの内容に合わせました")
        XCTAssertNil(merged.quietLastSynced)
    }

    func testPriority() {
        let notice = make(isDisconnected: true, sendFailureReason: "x", failedSendPages: 1, mergedPages: 1)
        XCTAssertEqual(notice.issue, .disconnected)
        XCTAssertEqual(make(sendFailureReason: "x", failedSendPages: 1, mergedPages: 1).issue, .sendFailed(pages: 1, reason: "x"))
    }

    func testDismissedUntilItChanges() {
        let key = SyncNotice.Issue.mergedFromNotion(pages: 2).key
        XCTAssertNil(make(mergedPages: 2, dismissed: [key]).issue)
        XCTAssertEqual(make(mergedPages: 3, dismissed: [key]).issue, .mergedFromNotion(pages: 3))
    }

    func testStaleTitleCountsDays() {
        XCTAssertEqual(SyncNotice.Issue.stale(lastSyncedAt: fourDaysAgo, isOffline: true).title(now: now), "4日間同期できていません")
    }
}

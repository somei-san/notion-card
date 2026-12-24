import XCTest
@testable import NotionCard

/// 全文のタイトルの下の1行（issue #30）。
final class NoteDateLineTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var edited: Date { now.addingTimeInterval(-7200) }
    private var synced: Date { now.addingTimeInterval(-3600) }

    private func make(cannotSync: Bool = false, sendFailing: Bool = false, hasUnsent: Bool = false) -> NoteDateLine {
        .make(editedAt: edited, cannotSync: cannotSync, sendFailing: sendFailing, lastSyncedAt: synced, hasUnsent: hasUnsent)
    }

    func testOnlyEditedDateWhileSynced() {
        XCTAssertEqual(make(), .edited(edited))
        XCTAssertEqual(make(hasUnsent: true), .edited(edited), "送っている途中の数秒は何も足さない")
        XCTAssertEqual(make().text(now: now), SyncNotice.dateTime(edited, now: now))
    }

    func testLastSyncedWhenCannotSync() {
        XCTAssertEqual(make(cannotSync: true).text(now: now), SyncNotice.lastSyncedLabel(synced, now: now))
        XCTAssertEqual(
            make(cannotSync: true, hasUnsent: true).text(now: now),
            SyncNotice.lastSyncedLabel(synced, now: now) + "・未送信あり"
        )
    }

    func testSendFailureOnlyMattersForNotesWithUnsentChanges() {
        XCTAssertEqual(make(sendFailing: true), .edited(edited))
        XCTAssertEqual(make(sendFailing: true, hasUnsent: true), .notSynced(lastSyncedAt: synced, hasUnsent: true))
    }

    func testNeverSynced() {
        XCTAssertEqual(NoteDateLine.notSynced(lastSyncedAt: nil, hasUnsent: false).text(now: now), "まだ同期していません")
    }
}

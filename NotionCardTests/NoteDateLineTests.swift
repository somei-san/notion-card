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
        XCTAssertNil(make().syncText(now: now))
        XCTAssertNil(make(hasUnsent: true).syncText(now: now), "送っている途中の数秒は何も足さない")
    }

    func testEditedTextNeverChanges() {
        let expected = "編集 \(SyncNotice.dateTime(edited, now: now))"
        XCTAssertEqual(make().editedText(now: now), expected)
        XCTAssertEqual(make(cannotSync: true, hasUnsent: true).editedText(now: now), expected)
    }

    func testLastSyncedIsAddedWhenCannotSync() {
        XCTAssertEqual(make(cannotSync: true).syncText(now: now), SyncNotice.lastSyncedLabel(synced, now: now))
        XCTAssertEqual(
            make(cannotSync: true, hasUnsent: true).syncText(now: now),
            SyncNotice.lastSyncedLabel(synced, now: now) + "・未送信あり"
        )
    }

    func testSendFailureOnlyMattersForNotesWithUnsentChanges() {
        XCTAssertNil(make(sendFailing: true).syncText(now: now))
        XCTAssertEqual(make(sendFailing: true, hasUnsent: true).notSynced, .init(lastSyncedAt: synced, hasUnsent: true))
    }

    func testNeverSynced() {
        let line = NoteDateLine(editedAt: edited, notSynced: .init(lastSyncedAt: nil, hasUnsent: false))
        XCTAssertEqual(line.syncText(now: now), "まだ同期していません")
    }
}

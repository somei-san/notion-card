import SwiftUI

/// 全文のタイトルの下の1行（issue #30）。
/// ふだんは編集日時だけ。同期できていないときは、同じ場所を「最終同期」に差し替える（一覧の薄い1行と同じ言葉）。
/// 送っている途中の数秒は、同期できている扱いで何も足さない。
enum NoteDateLine: Equatable {
    case edited(Date)
    /// `lastSyncedAt` がnilならまだ一度も同期していない。
    case notSynced(lastSyncedAt: Date?, hasUnsent: Bool)

    /// - Parameters:
    ///   - cannotSync: オフライン・最後の同期の失敗・接続切れ。
    ///   - sendFailing: つながっているのに、最後の送信が通信などで失敗したか。
    ///   - hasUnsent: このノートに、まだNotionへ送っていない変更があるか。
    static func make(
        editedAt: Date, cannotSync: Bool, sendFailing: Bool, lastSyncedAt: Date?, hasUnsent: Bool
    ) -> NoteDateLine {
        guard cannotSync || (sendFailing && hasUnsent) else { return .edited(editedAt) }
        return .notSynced(lastSyncedAt: lastSyncedAt, hasUnsent: hasUnsent)
    }

    func text(now: Date = Date()) -> String {
        switch self {
        case let .edited(date):
            SyncNotice.dateTime(date, now: now)
        case let .notSynced(date, hasUnsent):
            SyncNotice.lastSyncedLabel(date, now: now) + (hasUnsent ? "・未送信あり" : "")
        }
    }

    func accessibilityText(now: Date = Date()) -> String {
        switch self {
        case .edited: "編集 \(text(now: now))"
        case .notSynced: "同期できていません。\(text(now: now))"
        }
    }
}

struct NoteDateLineView: View {
    let line: NoteDateLine

    var body: some View {
        HStack(spacing: 5) {
            if case .notSynced = line {
                Image(systemName: "icloud.slash").imageScale(.small)
            }
            Text(line.text())
        }
        .font(.system(size: 12))
        .foregroundStyle(Palette.quiet)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(line.accessibilityText())
    }
}

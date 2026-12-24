import SwiftUI

/// 全文のタイトルの下の1行（issue #30）。
/// 編集日時は、いつも同じ場所に同じ言葉で出す。同期できていないときだけ、後ろに「最終同期」を足す（一覧の薄い1行と同じ言葉）。
/// 送っている途中の数秒は、同期できている扱いで何も足さない。
struct NoteDateLine: Equatable {
    /// 同期できていないときに足す分。
    struct NotSynced: Equatable {
        /// nilならまだ一度も同期していない。
        var lastSyncedAt: Date?
        /// このノートに、まだNotionへ送っていない変更がある。
        var hasUnsent: Bool
    }

    var editedAt: Date
    var notSynced: NotSynced?

    /// - Parameters:
    ///   - cannotSync: オフライン・最後の同期の失敗・接続切れ。
    ///   - sendFailing: つながっているのに、最後の送信が通信などで失敗したか。
    ///   - hasUnsent: このノートに、まだNotionへ送っていない変更があるか。
    static func make(
        editedAt: Date, cannotSync: Bool, sendFailing: Bool, lastSyncedAt: Date?, hasUnsent: Bool
    ) -> NoteDateLine {
        let shows = cannotSync || (sendFailing && hasUnsent)
        return NoteDateLine(
            editedAt: editedAt,
            notSynced: shows ? NotSynced(lastSyncedAt: lastSyncedAt, hasUnsent: hasUnsent) : nil
        )
    }

    /// 「編集 12/20 23:20」
    func editedText(now: Date = Date()) -> String {
        "編集 \(SyncNotice.dateTime(editedAt, now: now))"
    }

    /// 「最終同期 12/24 8:30・未送信あり」。同期できているときはnil。
    func syncText(now: Date = Date()) -> String? {
        notSynced.map {
            SyncNotice.lastSyncedLabel($0.lastSyncedAt, now: now) + ($0.hasUnsent ? "・未送信あり" : "")
        }
    }
}

struct NoteDateLineView: View {
    let line: NoteDateLine

    var body: some View {
        let edited = line.editedText()
        Group {
            if let sync = line.syncText() {
                // 1行に入らなければ、編集日時を1行目に残して同期の分を2行目に送る
                ViewThatFits(in: .horizontal) {
                    Text("\(edited)・\(sync)").lineLimit(1)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(edited)
                        Text(sync)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(edited)。同期できていません。\(sync)")
            } else {
                Text(edited)
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(Palette.quiet)
    }
}

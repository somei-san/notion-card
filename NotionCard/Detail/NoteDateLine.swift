import SwiftUI

/// 全文のタイトルの下の1行（issue #30）。
/// 編集日時を、言葉を付けずにいつも同じ場所に出す。同期できていないときだけ、すぐ右に雲に斜線のアイコンを足し、
/// 押すと「最終同期」（一覧の薄い1行と同じ言葉）と「未送信あり」を吹き出しで見せる。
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

    /// 「12/20 23:20」
    func editedText(now: Date = Date()) -> String {
        SyncNotice.dateTime(editedAt, now: now)
    }

    /// 吹き出しの中身。「最終同期 12/24 8:30」と、あれば「未送信あり」。同期できているときは空。
    func syncTexts(now: Date = Date()) -> [String] {
        guard let notSynced else { return [] }
        return [SyncNotice.lastSyncedLabel(notSynced.lastSyncedAt, now: now)]
            + (notSynced.hasUnsent ? ["未送信あり"] : [])
    }
}

struct NoteDateLineView: View {
    let line: NoteDateLine
    @State private var isShowingSync = false

    /// アイコンは小さいので、日時も含めた行の上下まで押せるようにする（上はタイトルを押せるよう少しだけ）
    private static let tapInsets = EdgeInsets(top: 4, leading: 0, bottom: 14, trailing: 16)

    var body: some View {
        if line.notSynced == nil {
            date.accessibilityLabel("編集日時 \(line.editedText())")
        } else {
            Button { isShowingSync = true } label: {
                HStack(spacing: 6) {
                    date
                    // 行の高さを変えない（同期の状態が変わっても、本文の位置がずれないように）
                    Color.clear.frame(width: 18, height: 1)
                        .overlay {
                            Image(systemName: "icloud.slash")
                                .font(.system(size: 13))
                                .popover(isPresented: $isShowingSync) { syncDetail }
                        }
                }
                .padding(Self.tapInsets)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Palette.quiet)
            .padding(.top, -Self.tapInsets.top)
            .padding(.bottom, -Self.tapInsets.bottom)
            .accessibilityLabel("編集日時 \(line.editedText())。同期できていません")
            .accessibilityHint("最後に同期した日時を表示します")
            // 開いている間に同期できて、また切れたときに、勝手に開かないように
            .onDisappear { isShowingSync = false }
        }
    }

    private var date: some View {
        Text(line.editedText())
            .font(.system(size: 12))
            .foregroundStyle(Palette.quiet)
    }

    private var syncDetail: some View {
        VStack(spacing: 4) {
            ForEach(line.syncTexts(), id: \.self) { Text($0) }
        }
        .font(.system(size: 15))
        .foregroundStyle(Palette.text)
        .fixedSize()
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        // iPhoneでも、シートではなく吹き出しのまま出す
        .presentationCompactAdaptation(.popover)
    }
}

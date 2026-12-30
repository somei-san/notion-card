import Foundation
import SwiftUI

/// 一覧の上に出す同期の知らせ（issue #25）。
/// 同期できているときは何も出さない。できないときは「最終同期」を薄く1行だけ。
/// 自分で何かする必要があるときだけ、何が起きたか・データは無事か・何をすればいいかを説明するカードを出す。
struct SyncNotice: Equatable {
    /// 自分で何かする必要がある問題。強い順。
    enum Issue: Equatable {
        /// 401。接続し直す必要がある。
        case disconnected
        /// 権限が無いなどで、Notionへ送れずに止まっている変更がある。
        case sendFailed(pages: Int, reason: String)
        /// Notion側が新しかったので、Notionの内容に合わせたノートがある（競合）。
        case mergedFromNotion(pages: Int)
        /// 何日も同期できていない。
        case stale(lastSyncedAt: Date, isOffline: Bool)

        /// 閉じたことを覚えるためのキー。中身が変わったらまた出す。
        var key: String {
            switch self {
            case .disconnected: "disconnected"
            case let .sendFailed(pages, reason): "sendFailed:\(pages):\(reason)"
            case let .mergedFromNotion(pages): "merged:\(pages)"
            case let .stale(date, offline): "stale:\(Int(date.timeIntervalSince1970)):\(offline)"
            }
        }
    }

    /// 同期できない（オフライン・一時的な失敗）ときの、最終同期の薄い1行。nilならまだ一度も同期していない。
    var quietLastSynced: Date??
    var issue: Issue?

    static let none = SyncNotice(quietLastSynced: nil, issue: nil)

    /// 何日同期できなかったら説明を出すか。
    static let staleAfter: TimeInterval = 3 * 24 * 60 * 60

    /// - Parameters:
    ///   - hasLoaded: 端末のノートと同期の状態を読み終えたか。読む前は、最後に同期した日時がまだ分からない。
    ///   - isOnline: つながっているか。
    ///   - syncFailed: 最後の同期が失敗したか（401以外）。
    ///   - isDisconnected: 最後の同期が401で止まったか。
    ///   - lastSyncedAt: 最後に同期できた日時。
    ///   - failedSendPages: 送れずに止まっている変更があるページ数（`sendFailureReason` があるときだけ数える）。
    ///   - mergedPages: Notionの内容に合わせたノートの数。
    ///   - dismissed: 閉じた知らせのキー。
    static func make(
        hasLoaded: Bool = true,
        isOnline: Bool,
        syncFailed: Bool,
        isDisconnected: Bool,
        lastSyncedAt: Date?,
        sendFailureReason: String?,
        failedSendPages: Int,
        mergedPages: Int,
        dismissed: Set<String> = [],
        now: Date = Date()
    ) -> SyncNotice {
        let cannotSync = !isOnline || syncFailed
        var issue: Issue?
        if isDisconnected {
            issue = .disconnected
        } else if let reason = sendFailureReason, failedSendPages > 0 {
            issue = .sendFailed(pages: failedSendPages, reason: reason)
        } else if mergedPages > 0 {
            issue = .mergedFromNotion(pages: mergedPages)
        } else if cannotSync, let lastSyncedAt, now.timeIntervalSince(lastSyncedAt) >= staleAfter {
            issue = .stale(lastSyncedAt: lastSyncedAt, isOffline: !isOnline)
        }
        if let current = issue, dismissed.contains(current.key) { issue = nil }

        // 接続切れと「何日も同期できない」はカードで説明するので、薄い1行は重ねない
        let explainsSync: Bool = {
            switch issue {
            case .disconnected, .stale: true
            default: false
            }
        }()
        let quiet: Date?? = (hasLoaded && cannotSync && !isDisconnected && !explainsSync) ? .some(lastSyncedAt) : nil
        return SyncNotice(quietLastSynced: quiet, issue: issue)
    }

    /// 「最終同期 12/19 9:30」
    static func lastSyncedLabel(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return "まだ同期していません" }
        return "最終同期 \(dateTime(date, now: now))"
    }

    static func dateTime(_ date: Date, now: Date = Date()) -> String {
        "\(NoteListLogic.dateLabel(date, now: now)) \(date.formatted(.dateTime.hour().minute()))"
    }
}

extension SyncNotice.Issue {
    func title(now: Date = Date()) -> String {
        switch self {
        case .disconnected: "Notionとの接続が切れました"
        case .sendFailed: "Notionに送れていない変更があります"
        case let .mergedFromNotion(pages): "\(pages)件のノートをNotionの内容に合わせました"
        case let .stale(date, _): "\(Self.days(since: date, now: now))日間同期できていません"
        }
    }

    func body(now: Date = Date()) -> String {
        switch self {
        case .disconnected:
            "新しい内容を取りに行けません。保存済みのノートはこのまま読めます。"
        case let .sendFailed(pages, reason):
            "\(pages)件のノートの変更が送れていません（\(reason)）。変更は端末に残っています。"
        case .mergedFromNotion:
            "オフラインの間にNotionでも書き換えられていました。あなたが書いた文章は消えていません。ノートを開くと戻せます。"
        case let .stale(date, isOffline):
            "最後に同期できたのは \(SyncNotice.dateTime(date, now: now)) です。"
                + (isOffline ? "つながったら自動で同期します。" : "Notionが応答していないようです。")
                + "表示しているのは端末に保存した内容です。"
        }
    }

    /// 主なボタン。nilなら「閉じる」だけ。
    var action: String? {
        switch self {
        case .disconnected: "接続し直す"
        case .sendFailed: "もう一度送る"
        case .mergedFromNotion: "開く"
        case let .stale(_, isOffline): isOffline ? nil : "もう一度試す"
        }
    }

    var dismissLabel: String {
        if case .mergedFromNotion = self { return "閉じる" }
        return "あとで"
    }

    /// 情報（青）か、対応が要る（橙）か。
    var isInformational: Bool {
        if case .mergedFromNotion = self { return true }
        return false
    }

    private static func days(since date: Date, now: Date) -> Int {
        max(1, Int(now.timeIntervalSince(date) / (24 * 60 * 60)))
    }
}

/// 同期できないときの薄い1行（案A）。
struct QuietSyncLine: View {
    let lastSyncedAt: Date?
    /// 共有ボタンから受け取って、まだ送れていない件数
    var waitingShares = 0

    private var text: String {
        let shares = waitingShares > 0 ? "・共有した\(waitingShares)件を送信待ち" : ""
        return SyncNotice.lastSyncedLabel(lastSyncedAt) + shares
    }

    var body: some View {
        Label(text, systemImage: "icloud.slash")
            .labelStyle(QuietLabelStyle())
            .font(.system(size: 12))
            .foregroundStyle(Palette.quiet)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.bottom, 4)
            .accessibilityLabel("同期できていません。\(text)")
    }
}

private struct QuietLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.imageScale(.small)
            configuration.title
        }
    }
}

/// 自分で何かする必要があるときの説明カード。
struct SyncIssueCard: View {
    let issue: SyncNotice.Issue
    let onAction: () -> Void
    let onDismiss: () -> Void

    private var accent: Color { issue.isInformational ? Palette.infoAccent : Palette.warnAccent }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: issue.isInformational ? "arrow.triangle.2.circlepath" : "exclamationmark.circle")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(accent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(issue.title())
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Palette.text)
                Text(issue.body())
                    .font(.system(size: 13))
                    .lineSpacing(3)
                    .foregroundStyle(Palette.sub)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    if let action = issue.action {
                        Button(action: onAction) {
                            Text(action)
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(Palette.onAccent)
                                .padding(.horizontal, 14)
                                .frame(minHeight: 36)
                                .background(accent, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    Button(action: onDismiss) {
                        Text(issue.dismissLabel)
                            .font(.system(size: 13))
                            .foregroundStyle(Palette.sub)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 36)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 6)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14))
        .background(issue.isInformational ? Palette.infoBackground : Palette.warnBackground, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(accent.opacity(0.2)))
        .padding(.horizontal, 14)
        .padding(.top, 2)
        .padding(.bottom, 8)
        .accessibilityElement(children: .contain)
    }
}

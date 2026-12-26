import NoteStore
import NotionKit
import SwiftUI

/// アプリで書けない所や、書くと消えるものがある行を押したときの案内（docs/editing.md 2.5、2.9）。
struct EditGuide: Equatable {
    let message: String
    /// 長い説明。文を帯の幅いっぱいに出してリンクを下に置き、読み終えられるよう長めに出す
    let isLong: Bool
    /// 同じ案内を続けて出したときも、消えるまでの時間を数え直す
    private let id = UUID()

    init(_ message: String, isLong: Bool = false) {
        self.message = message
        self.isLong = isLong
    }

    /// 出しておく秒数。
    var seconds: Double { isLong ? 12 : 5 }

    /// 字下げした行を持つ行は、種類を変えたり消したりすると、Notionで字下げした行ごと消えてしまう。
    static let kindOfParent = "字下げした行が付いているので、種類はNotionで変えられます"
    static let removingParent = "字下げした行が付いているので、消す・つなげるのはNotionでできます"

    /// リマインドはAPIから見えず、行を書き換えると消える。付いていそうな、時刻のある日付の行で知らせる（docs/editing.md 2.5）。
    static let reminder = "このアプリでは、日付にリマインドが付いているか分かりません。この行を書き換えると、日付は残りますが、リマインドは解除されます。"

    /// 書き始めた行で、リマインドが消えることを知らせるか。アプリで足してまだ送っていない行には、リマインドは無い。
    static func warnsAboutReminder(_ line: EditLine) -> Bool {
        guard !PendingEdit.isLocalID(line.id), let text = line.draft?.text else { return false }
        return DateMention.segments(of: text).contains { segment in
            if case let .date(date) = segment { date.hasTime } else { false }
        }
    }

    /// 書けないブロックを押したときの案内。押したときの動きがほかにあるもの（画像、対応しないブロック）と、
    /// 書く文字が無い区切り線は nil。
    static func message(for block: Block) -> String? {
        switch block.content {
        case let .paragraph(text), let .bulletedListItem(text), let .numberedListItem(text), let .quote(text):
            return message(for: text.richText)
        case let .heading1(text), let .heading2(text), let .heading3(text):
            return text.isToggleable ? editable("トグルの見出しと中身") : message(for: text.richText)
        case let .toDo(toDo): return message(for: toDo.richText)
        case .code: return editable("コード")
        case .toggle: return editable("トグル")
        case .callout: return editable("コールアウト")
        case .table: return editable("表")
        case .columnList, .column: return editable("段組みの中")
        default: return nil
        }
    }

    private static func message(for texts: [RichText]) -> String {
        if texts.contains(where: { $0.type == "equation" }) { return editable("数式のある行") }
        if texts.contains(where: { $0.type == "mention" && $0.date == nil }) { return editable("メンションのある行") }
        if texts.contains(where: { $0.href?.hasPrefix("/") == true }) { return editable("Notionのページへのリンクがある行") }
        return editable("この行")
    }

    private static func editable(_ subject: String) -> String {
        "\(subject)は、Notionで編集できます"
    }
}

/// 画面の下に少しの間だけ出す帯。書いている途中の操作は止めない。
struct EditGuideBar: View {
    let guide: EditGuide
    let pageURL: URL?
    var onClose: () -> Void

    var body: some View {
        let layout = guide.isLong
            ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 0))
            : AnyLayout(HStackLayout(spacing: 12))
        layout {
            Text(guide.message)
                .font(.system(size: 14))
                .foregroundStyle(Palette.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, guide.isLong ? 10 : 0)
            if let pageURL {
                Link("Notionで開く", destination: pageURL)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Palette.infoAccent)
                    .frame(minHeight: 44)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .frame(minHeight: 52)
        .background(Palette.banner, in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .task(id: guide) {
            LineUITextView.revealCursorInFocus()
            AccessibilityNotification.Announcement(guide.message).post()
            try? await Task.sleep(for: .seconds(guide.seconds))
            if !Task.isCancelled { onClose() }
        }
    }
}

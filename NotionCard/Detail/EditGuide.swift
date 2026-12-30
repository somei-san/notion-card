import NoteStore
import NotionKit
import SwiftUI

/// アプリで書けない所や、書くと消えるものがある行を押したときの案内（docs/editing.md 2.5、2.9）。
struct EditGuide: Equatable {
    /// なぜ出たかを先に言う見出し。付いた案内は説明が長いので、読み終えられるよう長めに出し、「Notionで開く」は置かない
    let title: String?
    /// 改行で分けた文は、間をあけて出す
    let message: String
    /// 同じ案内を続けて出したときも、消えるまでの時間を数え直す
    private let id = UUID()

    init(_ message: String, title: String? = nil) {
        self.title = title
        self.message = message
    }

    /// 出しておく秒数。
    var seconds: Double { title == nil ? 5 : 12 }

    /// 字下げした行を持つ行は、種類を変えたり消したりすると、Notionで字下げした行ごと消えてしまう。
    static let kindOfParent = "字下げした行が付いているので、種類はNotionで変えられます"
    static let removingParent = "字下げした行が付いているので、消す・つなげるのはNotionでできます"
    static let kindOfCallout = "コールアウトの中にほかの行があるので、種類はNotionで変えられます"

    static func kind(of line: EditLine) -> String {
        line.draft?.kind == .callout ? kindOfCallout : kindOfParent
    }

    /// 書き始めた行に時刻のある日付があれば、リマインドが解除されることを知らせる（docs/editing.md 2.5）。
    /// リマインドはAPIから見えないので、付いていそうな行で出す。アプリで足してまだ送っていない行には、リマインドは無い。
    static func reminder(for line: EditLine) -> EditGuide? {
        guard !PendingEdit.isLocalID(line.id), let text = line.draft?.text else { return nil }
        for case let .date(date) in DateMention.segments(of: text) where date.hasTime {
            return EditGuide(
                """
                リマインドが付いているかは、アプリでは分かりません。
                付いていた場合、この行を書き換えると解除されます。日付は残ります。
                """,
                title: "「@\(DateLabel.text(date))」が入った行です"
            )
        }
        return nil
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
        HStack(alignment: guide.title == nil ? .center : .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                if let title = guide.title {
                    Text(title).font(.system(size: 15, weight: .semibold))
                }
                ForEach(guide.message.components(separatedBy: "\n"), id: \.self) { sentence in
                    Text(sentence).font(.system(size: 14))
                }
            }
            .foregroundStyle(Palette.text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, guide.title == nil ? 0 : 8)
            // 見出しの付いた案内は長いので置かない。Notionは画面の右上のボタンでも開ける
            if guide.title == nil, let pageURL {
                Link("Notionで開く", destination: pageURL)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Palette.infoAccent)
                    .frame(minHeight: 44)
                    .padding(.leading, 12)
            }
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Palette.text)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("閉じる")
        }
        .padding(.leading, 16)
        .padding(.vertical, 4)
        .frame(minHeight: 52)
        .background(Palette.banner, in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .task(id: guide) {
            LineUITextView.revealCursorInFocus()
            AccessibilityNotification.Announcement([guide.title, guide.message].compactMap { $0 }.joined(separator: "。")).post()
            try? await Task.sleep(for: .seconds(guide.seconds))
            if !Task.isCancelled { onClose() }
        }
    }
}

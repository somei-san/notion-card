import NoteStore
import NotionKit
import SwiftUI
import UIKit

/// 全文画面の中で、そのまま書ける1行（docs/editing.md 2.2）。
///
/// SwiftUIの TextField では「行の先頭での削除」を受け取れないので、UITextView を包む。
/// - 改行（Return）は文字に入れず `onReturn` に渡す（次の行を作る）
/// - 先頭での削除は `onBackspaceAtStart` に渡す（前の行とつなげる・消す）
/// - キーボードの上に細いバー（Aa のメニュー・閉じる）を出す
struct LineTextView: UIViewRepresentable {
    /// この行のID（フォーカスの受け渡しに使う）
    let id: String
    @Binding var text: String
    var fontSize: CGFloat = 16
    var bold = false
    var struck = false
    var dimmed = false
    var placeholder: String?
    /// 今フォーカスがある行のID。ほかの行からこの行へ移すときにも使う。
    @Binding var focusedID: String?
    /// カーソルを置く位置の依頼（行のID、文字数）。受け取ったら nil に戻す。
    @Binding var cursorRequest: CursorRequest?
    /// キーボードの上の道具の行
    var toolbar: KeyboardToolbar?
    var onReturn: ((_ cursor: Int) -> Void)?
    var onBackspaceAtStart: (() -> Void)?
    /// この行からカーソルが離れたとき（見えている文字を書き込んだあと）
    var onEndEditing: (() -> Void)?
    /// `#タグ` の入力（docs/editing.md 2.3）。タグ項目を使わないDBでは nil（`#` はただの文字）。
    var tagInput: TagInputCallbacks?

    /// 打っている `#タグ` を知らせる・チップに変える。
    struct TagInputCallbacks {
        /// カーソルの前の `#タグ` が変わったとき（無くなったら nil）
        var onQuery: (HashtagQuery?) -> Void
        /// 空白か改行を打って `#タグ` を確定したとき。空白・改行は文字に入れない
        var onCommit: (HashtagQuery) -> Void
    }

    struct CursorRequest: Equatable {
        var id: String
        var offset: Int
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> LineUITextView {
        let view = LineUITextView()
        view.delegate = context.coordinator
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentHuggingPriority(.defaultHigh, for: .vertical)
        view.adjustsFontForContentSizeCategory = true
        view.onWillFocus = { [weak view] in
            if let view { context.coordinator.attachToolbar(to: view) }
        }
        view.onBackspaceAtStart = { context.coordinator.parent.onBackspaceAtStart?() }
        return view
    }

    func updateUIView(_ view: LineUITextView, context: Context) {
        context.coordinator.parent = self
        let attributes = textAttributes
        if view.markedTextRange == nil { view.typingAttributes = attributes }
        let current = view.attributedText ?? NSAttributedString()
        // 変換中に入れ直すと、変換中の文字が消える（書いている間も送信が終わるたびに画面が更新される）
        if view.markedTextRange != nil {
            // 確定したら textViewDidChange で書き込まれる
        } else if current.string != text || context.coordinator.lastAttributes != AttributesKey(self) {
            let selection = view.selectedRange
            view.attributedText = NSAttributedString(string: text, attributes: attributes)
            let length = (text as NSString).length
            view.selectedRange = NSRange(location: min(selection.location, length), length: 0)
            context.coordinator.lastAttributes = AttributesKey(self)
        }
        view.placeholderLabel.text = placeholder
        view.placeholderLabel.font = attributes[.font] as? UIFont
        view.updatePlaceholder()

        // キーボードの上のバーは、書いている行にだけ用意する（全部の行で作ると、チェック1回ごとに行の数だけ作り直して重い）
        if view.isFirstResponder { context.coordinator.attachToolbar(to: view) }

        if let request = cursorRequest, request.id == id {
            DispatchQueue.main.async {
                if !view.isFirstResponder { view.becomeFirstResponder() }
                let length = (view.text as NSString).length
                let offset = (text.prefix(request.offset) as Substring).utf16.count
                view.selectedRange = NSRange(location: min(offset, length), length: 0)
                if cursorRequest == request { cursorRequest = nil }
            }
        } else if focusedID == id, !view.isFirstResponder, view.window != nil {
            DispatchQueue.main.async { view.becomeFirstResponder() }
        } else if focusedID != id, view.isFirstResponder {
            DispatchQueue.main.async { view.resignFirstResponder() }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: LineUITextView, context: Context) -> CGSize? {
        let width = proposal.width ?? 300
        let size = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: max(size.height, (textAttributes[.font] as? UIFont)?.lineHeight ?? 20))
    }

    private var textAttributes: [NSAttributedString.Key: Any] {
        let base = UIFont.systemFont(ofSize: fontSize, weight: bold ? .bold : .regular)
        let font = UIFontMetrics.default.scaledFont(for: base)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = fontSize >= 18 ? 4 : 6
        var attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: dimmed ? UIColor(Palette.faint) : UIColor(Palette.text),
            .paragraphStyle: paragraph,
        ]
        if struck { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        return attributes
    }

    /// 見た目が変わったときだけ文字を入れ直す（打っている途中にカーソルが動かないように）。
    struct AttributesKey: Equatable {
        let fontSize: CGFloat
        let bold: Bool
        let struck: Bool
        let dimmed: Bool

        init(_ view: LineTextView) {
            fontSize = view.fontSize
            bold = view.bold
            struck = view.struck
            dimmed = view.dimmed
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: LineTextView
        var lastAttributes: AttributesKey?
        var lastQuery: HashtagQuery?
        /// 変換中の文字があって、まだ `text` に書き込んでいない
        private var hasUnwrittenText = false

        init(_ parent: LineTextView) {
            self.parent = parent
        }

        /// キーボードの上のバーを付ける。付いていれば中身だけ新しくする。
        func attachToolbar(to view: LineUITextView) {
            guard let toolbar = parent.toolbar else { return }
            view.toolbarHost.rootView = toolbar
            guard view.inputAccessoryView == nil else { return }
            view.toolbarHost.view.frame = CGRect(x: 0, y: 0, width: 0, height: 44)
            view.toolbarHost.view.backgroundColor = UIColor(Palette.page)
            view.inputAccessoryView = view.toolbarHost.view
            if view.isFirstResponder { view.reloadInputViews() }
        }

        func textViewDidBeginEditing(_ textView: UITextView) {
            if parent.focusedID != parent.id { parent.focusedID = parent.id }
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            // 変換中のままキーボードを閉じた・ほかの行へ移ったときも、見えている文字を残す
            if hasUnwrittenText { writeText(textView) }
            // ほかの行へ移ったときは、そちらが focusedID を書き換える
            DispatchQueue.main.async { [parent] in
                guard !textView.isFirstResponder else { return }
                if parent.focusedID == parent.id { parent.focusedID = nil }
                parent.onEndEditing?()
            }
        }

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            // 日本語の変換中の確定の改行は、文字の入力として扱わない
            guard textView.markedTextRange == nil else { return true }
            let prefix = (textView.text as NSString).substring(to: range.location)
            // 空白・改行で `#タグ` をチップにする
            if let tagInput = parent.tagInput, range.length == 0, ["\n", " ", "　"].contains(text),
               let query = TagInput.query(in: textView.text, cursor: prefix.count), query.isConvertible {
                lastQuery = nil
                tagInput.onCommit(query)
                return false
            }
            guard text == "\n" else { return true }
            parent.onReturn?(prefix.count)
            return false
        }

        func textViewDidChange(_ textView: UITextView) {
            // 変換中の文字は `text` に入らないので、薄い見本の文字は見えている文字で出し分ける
            (textView as? LineUITextView)?.updatePlaceholder()
            // 変換中の文字は確定してから書き込む
            guard textView.markedTextRange == nil else {
                hasUnwrittenText = true
                return
            }
            writeText(textView)
            updateQuery(textView)
        }

        private func writeText(_ textView: UITextView) {
            hasUnwrittenText = false
            let newText = textView.text.replacingOccurrences(of: "\n", with: " ")
            if parent.text != newText { parent.text = newText }
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            guard textView.markedTextRange == nil else { return }
            updateQuery(textView)
            // 文字が変わらない確定では textViewDidChange が来ないことがあるので、ここでも書き込む。
            // 確定の途中にも呼ばれるので、入力が済む次の回まで待つ
            guard hasUnwrittenText else { return }
            DispatchQueue.main.async { [weak self, weak textView] in
                guard let self, let textView, hasUnwrittenText, textView.markedTextRange == nil else { return }
                writeText(textView)
                updateQuery(textView)
            }
        }

        /// カーソルの前の `#タグ` を調べて、変わっていれば知らせる。
        private func updateQuery(_ textView: UITextView) {
            guard let tagInput = parent.tagInput else { return }
            var query: HashtagQuery?
            if textView.isFirstResponder, textView.selectedRange.length == 0 {
                let location = min(textView.selectedRange.location, (textView.text as NSString).length)
                let cursor = (textView.text as NSString).substring(to: location).count
                query = TagInput.query(in: textView.text, cursor: cursor)
            }
            guard query != lastQuery else { return }
            lastQuery = query
            // 画面の更新中に呼ばれることがあるので、次の回で知らせる
            DispatchQueue.main.async { tagInput.onQuery(query) }
        }
    }
}

/// 先頭での削除を受け取れる UITextView。
final class LineUITextView: UITextView {
    var onBackspaceAtStart: (() -> Void)?
    /// キーボードが出る直前
    var onWillFocus: (() -> Void)?
    let placeholderLabel = UILabel()
    lazy var toolbarHost = UIHostingController(rootView: KeyboardToolbar(current: .paragraph, onPick: { _ in }, onDone: {}))

    override init(frame: CGRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        placeholderLabel.textColor = UIColor(Palette.faint)
        placeholderLabel.isUserInteractionEnabled = false
        placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(placeholderLabel)
        NSLayoutConstraint.activate([
            placeholderLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            placeholderLabel.topAnchor.constraint(equalTo: topAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// 薄い見本の文字は、変換中の文字も含めて何も見えていないときだけ出す。
    func updatePlaceholder() {
        placeholderLabel.isHidden = placeholderLabel.text == nil || !text.isEmpty
    }

    /// カーソルのある行に変換中の文字があれば、確定して書き込む。
    static func commitMarkedTextInFocus() {
        UIApplication.shared.sendAction(#selector(LineUITextView.commitMarkedText), to: nil, from: nil, for: nil)
    }

    @objc func commitMarkedText() {
        guard markedTextRange != nil else { return }
        unmarkText()
        delegate?.textViewDidChange?(self)
    }

    @discardableResult
    override func becomeFirstResponder() -> Bool {
        if !isFirstResponder { onWillFocus?() }
        return super.becomeFirstResponder()
    }

    override func deleteBackward() {
        if selectedRange.location == 0, selectedRange.length == 0, markedTextRange == nil {
            onBackspaceAtStart?()
            return
        }
        super.deleteBackward()
    }
}

/// キーボードの上の細いバー：Aa で行の種類のメニューと、キーボードを閉じる（docs/editing.md 2.2）。
/// `#` に続けて打っている間は、中身がタグの候補に替わる（2.3）。
struct KeyboardToolbar: View {
    var current: EditableBlock.Kind?
    var onPick: (EditableBlock.Kind) -> Void
    var onDone: () -> Void
    /// `#タグ` を打っている間は、種類の切り替えの代わりにタグの候補を出す（docs/editing.md 2.3）
    var tagSuggestions: TagSuggestions?

    struct TagSuggestions {
        var options: [SelectOption]
        /// 同じ名前の選択肢が無いとき「＋ 新しいタグ」
        var newName: String?
        var onPick: (SelectOption) -> Void
    }

    /// Aa のメニューに並べる行の種類と、同じ種類になる行頭の記法（docs/editing.md 2.2）。
    static let kinds: [(kind: EditableBlock.Kind, label: String, mark: String?)] = [
        (.paragraph, "本文", nil),
        (.heading2, "見出し", "## "),
        (.bulletedListItem, "箇条書き", "- "),
        (.numberedListItem, "番号付きリスト", "1. "),
        (.toDo, "ToDo", "[] "),
        (.quote, "引用", "> "),
    ]

    var body: some View {
        if let tagSuggestions {
            suggestionRow(tagSuggestions)
        } else {
            slimBar
        }
    }

    private func suggestionRow(_ suggestions: TagSuggestions) -> some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    if let name = suggestions.newName {
                        Button {
                            suggestions.onPick(SelectOption(id: nil, name: name, color: .default))
                        } label: {
                            Text("＋ 新しいタグ「#\(name)」")
                                .font(.system(size: 14, weight: .medium))
                                .padding(.horizontal, 12)
                                .frame(height: 36)
                                .overlay(Capsule().strokeBorder(Palette.line))
                        }
                        .foregroundStyle(Palette.text)
                    }
                    ForEach(suggestions.options, id: \.name) { option in
                        let colors = TagColors.of(option.color)
                        Button { suggestions.onPick(option) } label: {
                            Text("#\(option.name)")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(colors.foreground)
                                .padding(.horizontal, 12)
                                .frame(height: 36)
                                .background(colors.background, in: Capsule())
                        }
                        .accessibilityLabel("タグ \(option.name) を付ける")
                    }
                    if suggestions.options.isEmpty && suggestions.newName == nil {
                        Text("タグの名前を打つと候補が出ます")
                            .font(.system(size: 13))
                            .foregroundStyle(Palette.sub)
                    }
                }
                .padding(.horizontal, 8)
            }
            Button(action: onDone) {
                Image(systemName: "keyboard.chevron.compact.down")
                    .font(.system(size: 18))
                    .frame(width: 44, height: 36)
            }
            .foregroundStyle(Palette.text)
            .accessibilityLabel("キーボードを閉じる")
            .padding(.trailing, 8)
        }
        .frame(height: 44)
    }

    /// ふだんの細いバー（Google Keep と同じ形）：左に Aa（行の種類のメニュー）、右にキーボードを閉じる。
    /// 種類はふだんは行頭の記法で変えるので、ボタンを並べっぱなしにはしない（issue #24）。
    private var slimBar: some View {
        HStack(spacing: 0) {
            Menu {
                ForEach(Self.kinds, id: \.kind) { item in
                    Button {
                        onPick(item.kind)
                    } label: {
                        if Self.matches(current, item.kind) {
                            Label(item.label, systemImage: "checkmark")
                        } else {
                            Text(item.label)
                        }
                        if let mark = item.mark {
                            Text("行頭に「\(mark)」と打っても変わります")
                        }
                    }
                }
            } label: {
                Text("Aa")
                    .font(.system(size: 17, weight: .bold))
                    .frame(width: 44, height: 40)
                    .contentShape(Rectangle())
            }
            .foregroundStyle(Palette.text)
            .disabled(current == nil)
            .accessibilityLabel("行の種類")
            Spacer()
            Button(action: onDone) {
                Image(systemName: "keyboard.chevron.compact.down")
                    .font(.system(size: 18))
                    .frame(width: 44, height: 40)
            }
            .foregroundStyle(Palette.text)
            .accessibilityLabel("キーボードを閉じる")
        }
        .padding(.horizontal, 4)
        .frame(height: 44)
        .overlay(alignment: .top) {
            Rectangle().fill(Palette.line).frame(height: 0.5)
        }
    }

    /// 見出しは1〜3のどれでも「見出し」を選んでいることにする。
    static func matches(_ current: EditableBlock.Kind?, _ kind: EditableBlock.Kind) -> Bool {
        guard let current else { return false }
        if kind == .heading2 { return [.heading1, .heading2, .heading3].contains(current) }
        return current == kind
    }
}

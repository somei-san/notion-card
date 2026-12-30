import NoteStore
import NotionKit
import SwiftUI
import UIKit

/// 全文画面の中で、そのまま書ける1行（docs/editing.md 2.2）。
///
/// SwiftUIの TextField では「行の先頭での削除」を受け取れないので、UITextView を包む。
/// - 改行（Return）は文字に入れず `onReturn` に渡す（次の行を作る）。枠の中（コールアウト、コード）では文字に入れる
/// - 先頭での削除は `onBackspaceAtStart` に渡す（前の行とつなげる・消す）
/// - キーボードの上に丸いボタン（Aa のメニュー・閉じる）を出す
struct LineTextView: UIViewRepresentable {
    /// この行のID（フォーカスの受け渡しに使う）
    let id: String
    @Binding var text: String
    var fontSize: CGFloat = 16
    var bold = false
    var struck = false
    var dimmed = false
    /// コード：等幅の文字で、打ったままにする（自動の修正や、「"」の置き換えをしない）
    var isCode = false
    var placeholder: String?
    /// 行の上下の余白。欄の外に `padding` で付けると、そこを押しても入力が始まらないので、欄の中に入れる
    var verticalInsets = VerticalInsets()
    /// 今フォーカスがある行のID。ほかの行からこの行へ移すときにも使う。
    @Binding var focusedID: String?
    /// カーソルを置く位置の依頼（行のID、文字数）。受け取ったら nil に戻す。
    @Binding var cursorRequest: CursorRequest?
    /// キーボードの上の道具の行
    var toolbar: KeyboardToolbar?
    var onReturn: ((_ cursor: Int) -> Void)?
    /// 枠の中で、改行を文字として入れるか（false なら `onReturn`）。枠でない行では nil
    var insertsNewline: ((_ text: String, _ cursor: Int) -> Bool)?
    var onBackspaceAtStart: (() -> Void)?
    /// この行からカーソルが離れたとき（見えている文字を書き込んだあと）
    var onEndEditing: (() -> Void)?
    /// `#タグ` の入力（docs/editing.md 2.3）。タグ項目を使わないDBでは nil（`#` はただの文字）。
    var tagInput: TagInputCallbacks?
    /// 書いている行の今の中身。文字の装飾（太字、リンクなど）を出すのに使う。タイトルでは nil
    var currentBlock: (() -> EditableBlock?)?
    /// 選んだ文字の装飾を変えた（docs/editing.md 2.10）。nil なら書式のボタンを出さない
    var onStyle: ((EditableBlock) -> Void)?
    /// 選んだ文字にリンクを付ける・直す（範囲は文字数、今の開く先）
    var onLink: ((Range<Int>, String?) -> Void)?
    /// `@` で日付を入れられるか（docs/editing.md 2.5）。タイトルでは使わない
    var allowsDates = false
    /// 画像を貼り付けた（docs/editing.md 2.14）。nil なら、画像は貼り付けられない
    var onPasteImages: (([NSItemProvider]) -> Void)?
    /// キーボードを出さずにカレンダーだけを開いた・閉じた
    var onCalendarOnly: ((Bool) -> Void)?

    /// 打っている `#タグ` を知らせる・チップに変える。
    struct TagInputCallbacks {
        /// カーソルの前の `#タグ` が変わったとき（無くなったら nil）
        var onQuery: (HashtagQuery?) -> Void
        /// 空白か改行を打って `#タグ` を確定したとき。空白・改行は文字に入れない
        var onCommit: (HashtagQuery) -> Void
    }

    struct VerticalInsets: Equatable {
        var top: CGFloat = 0
        var bottom: CGFloat = 0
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
        view.setVerticalInsets(verticalInsets)
        view.textContainer.lineFragmentPadding = 0
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentHuggingPriority(.defaultHigh, for: .vertical)
        view.onWillFocus = { [weak view] in
            if let view { context.coordinator.attachToolbar(to: view) }
        }
        // 作られたばかりの欄は、まだ画面に載っていない。載ってからカーソルを入れる（改行で行を足したとき、Aa で行の種類を変えたとき）
        view.onMoveToWindow = { [weak view] in
            if let view { context.coordinator.scheduleFocus(view) }
        }
        view.onBackspaceAtStart = { context.coordinator.parent.onBackspaceAtStart?() }
        view.onDateTap = { [weak view] location in
            if let view { context.coordinator.openCalendar(at: location, in: view) }
        }
        view.onLinkTap = { url in
            if let openURL = context.coordinator.openURL { openURL(url) }
        }
        return view
    }

    func updateUIView(_ view: LineUITextView, context: Context) {
        context.coordinator.parent = self
        view.lineID = id
        view.onPasteImages = onPasteImages
        view.setVerticalInsets(verticalInsets)
        view.setTypesAsIs(isCode)
        context.coordinator.isDark = context.environment.colorScheme == .dark
        context.coordinator.openURL = context.environment.openURL
        let attributes = textAttributes
        let isOutdated = context.coordinator.writtenTexts.isOutdated(text)
        // 変換中に入れ直すと、変換中の文字が消える（書いている間も送信が終わるたびに画面が更新される）
        if view.markedTextRange != nil {
            // 確定したら textViewDidChange で書き込まれる
        } else if isOutdated {
            // 続けて打った文字を、遅れて来た前の更新で消さない。新しい更新がすぐあとに来る
            context.coordinator.scheduleCatchUp(view)
        } else if view.textWithDates != text || context.coordinator.lastAttributes != context.coordinator.attributesKey {
            // 同じ文字のまま見た目だけが変わるとき（チェック、行の種類）は、行の動きに合わせて溶けるように変える
            if context.transaction.animation != nil, view.textWithDates == text { SwitchMotion.fade(view) }
            context.coordinator.showWritten(text, in: view)
        } else if context.coordinator.shownRuns != context.coordinator.block(for: text).runs {
            context.coordinator.restyle(view)
        } else {
            context.coordinator.updateTypingAttributes(view)
        }
        view.placeholderLabel.text = placeholder
        view.placeholderLabel.font = attributes[.font] as? UIFont
        view.updatePlaceholder()

        // キーボードの上のバーは、書いている行にだけ用意する（全部の行で作ると、チェック1回ごとに行の数だけ作り直して重い）
        if view.isFirstResponder {
            context.coordinator.updateSelectedStyle(view)
            context.coordinator.attachToolbar(to: view)
        }

        context.coordinator.scheduleFocus(view)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: LineUITextView, context: Context) -> CGSize? {
        let width = proposal.width ?? 300
        let size = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        let lineHeight = (textAttributes[.font] as? UIFont)?.lineHeight ?? 20
        return CGSize(width: width, height: max(size.height, lineHeight + verticalInsets.top + verticalInsets.bottom))
    }

    fileprivate var textAttributes: [NSAttributedString.Key: Any] {
        let size = BodyText.scaled(fontSize)
        let font = isCode ? UIFont.monospacedSystemFont(ofSize: size, weight: .regular)
            : UIFont.systemFont(ofSize: size, weight: bold ? .bold : .regular)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = isCode ? BodyText.codeLineSpacing : BodyText.lineSpacing(for: fontSize)
        var attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: dimmed ? UIColor(Palette.faint) : UIColor(Palette.text),
            .paragraphStyle: paragraph,
        ]
        if struck { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        return attributes
    }

    /// 文字の装飾を付けた見た目。読むだけの行（`RichTextRenderer`）と同じにする。
    fileprivate func styledAttributes(_ style: TextStyle) -> [NSAttributedString.Key: Any] {
        var attributes = textAttributes
        guard !style.isPlain else { return attributes }
        let weight: UIFont.Weight = bold || style.bold ? .bold : .regular
        let font = style.code || isCode
            ? UIFont.monospacedSystemFont(ofSize: BodyText.scaled(isCode ? fontSize : fontSize * 0.88), weight: weight)
            : UIFont.systemFont(ofSize: BodyText.scaled(fontSize), weight: weight)
        attributes[.font] = style.italic ? SlantedFont.italic(font) : font
        if style.italic { attributes[.uprightFont] = font }
        if style.strikethrough { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if style.underline || style.link != nil { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if style.code { attributes[.foregroundColor] = UIColor(Palette.inlineCodeText) }
        let background = RichTextRenderer.backgroundColor(style.color)
        if style.code {
            attributes[.codeBox] = background.map { UIColor($0) } ?? CodeBox.color
        } else if let background {
            attributes[.backgroundColor] = UIColor(background)
        }
        if let link = style.link {
            attributes[.foregroundColor] = UIColor(Color.accentColor)
            attributes[.noteLink] = link
        }
        if let color = RichTextRenderer.textColor(style.color) { attributes[.foregroundColor] = UIColor(color) }
        return attributes
    }

    /// 見た目が変わったときだけ文字を入れ直す（打っている途中にカーソルが動かないように）。
    struct AttributesKey: Equatable {
        let fontSize: CGFloat
        let bold: Bool
        let struck: Bool
        let dimmed: Bool
        let isCode: Bool
        // 日付は画像で描くので、変わったら描き直す
        let dark: Bool
        /// カレンダーを開いている日付の位置
        let selectedDate: Int?
        /// 日が変わったら「今日」「明日」を直す
        let today: Date

        init(_ view: LineTextView, dark: Bool, selectedDate: Int?) {
            fontSize = BodyText.scaled(view.fontSize)
            bold = view.bold
            struck = view.struck
            dimmed = view.dimmed
            isCode = view.isCode
            self.dark = dark
            self.selectedDate = selectedDate
            today = Calendar.current.startOfDay(for: Date())
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: LineTextView
        var lastAttributes: AttributesKey?
        var lastQuery: HashtagQuery?
        /// 書き込んだ文字のうち、画面の更新でまだ返ってきていないもの
        var writtenTexts = WrittenTexts()
        /// 変換中の文字があって、まだ `text` に書き込んでいない
        private var hasUnwrittenText = false
        /// 行の種類を変えて `text` からは消えたのに、入力欄にはまだ見えている記法（「・」など）。
        /// 確定と同時に次の変換が始まると、変換が終わるまで入力欄から消せない
        private var staleShortcut = ""
        var isDark = false
        var openURL: OpenURLAction?
        /// 入力欄に出している文字の装飾
        private(set) var shownRuns: [StyleRun] = []
        /// 打っている途中の `@` と、その候補
        private var dateQuery: DateQuery?
        private(set) var dateCandidates: [DateInput.Candidate] = []
        /// 開いているカレンダー
        private(set) var calendar: OpenCalendar?
        /// 選んでいる文字と、その装飾。選んでいなければ nil
        private(set) var selectedStyle: SelectedStyle?
        /// キーボードの場所に色を出している
        private(set) var isChoosingColor = false

        struct SelectedStyle: Equatable {
            /// 選んでいる範囲（文字数）
            var range: Range<Int>
            var style: TextStyle
        }

        struct OpenCalendar: Equatable {
            /// 日付の位置（文字数）
            var offset: Int
            /// 開いたときにキーボードが出ていた：閉じたらキーボードに戻る
            var returnsToKeyboard: Bool
            /// 開いたときのカーソル。ほかの文字を押して動いたら閉じる
            var selection: NSRange
        }

        init(_ parent: LineTextView) {
            self.parent = parent
        }

        /// キーボードの上のバーを付ける。付いていれば中身だけ新しくする。
        func attachToolbar(to view: LineUITextView) {
            guard var toolbar = parent.toolbar else { return }
            if calendar != nil {
                toolbar.onResumeWriting = { [weak self, weak view] in
                    if let view { self?.closeCalendar(in: view) }
                }
            } else if let selectedStyle {
                toolbar.formatting = .init(
                    style: selectedStyle.style,
                    isChoosingColor: isChoosingColor,
                    onToggle: { [weak self, weak view] key in
                        if let view { self?.toggleStyle(key, in: view) }
                    },
                    onLink: { [weak self] in
                        guard let self, let selected = self.selectedStyle else { return }
                        parent.onLink?(selected.range, selected.style.link)
                    },
                    onColor: { [weak self, weak view] in
                        guard let self, let view else { return }
                        isChoosingColor ? closeColors(in: view) : openColors(in: view)
                    }
                )
            } else if !dateCandidates.isEmpty {
                toolbar.dateSuggestions = .init(
                    options: dateCandidates,
                    onPick: { [weak self, weak view] in
                        if let view { self?.insertDate($0.date, in: view) }
                    },
                    onChoose: { [weak self, weak view] in
                        guard let self, let view,
                              let location = insertDate(DateLabel.mention(on: Date()), in: view) else { return }
                        openCalendar(at: location, in: view)
                    }
                )
            }
            view.toolbarHost.rootView = toolbar
            // カレンダーだけを開いているときは、戻る先のキーボードが無いのでバーを出さない
            view.setBarHeight(calendar?.returnsToKeyboard == false ? 0 : toolbar.height)
            guard view.inputAccessoryView == nil else { return }
            view.toolbarHost.view.backgroundColor = .clear
            view.inputAccessoryView = view.bar
            if view.isFirstResponder { view.reloadInputViews() }
        }

        // MARK: 文字を入れ直す

        var attributesKey: AttributesKey {
            AttributesKey(parent, dark: isDark, selectedDate: calendar?.offset)
        }

        /// 入力欄の文字を入れ直す。カーソルは同じ位置に置く。
        func show(_ text: String, in view: LineUITextView) {
            let selection = view.selectedRange
            let block = block(for: text)
            view.attributedText = DateAttachment.attributed(
                block, attributes: { parent.styledAttributes($0) }, dark: isDark, selectedOffset: calendar?.offset
            )
            slant(view.textStorage)
            CodeBox.addSpacing(to: view.textStorage)
            view.setNeedsLayout()
            let length = view.attributedText.length
            view.selectedRange = NSRange(location: min(selection.location, length), length: 0)
            shownRuns = block.runs
            updateTypingAttributes(view)
            lastAttributes = attributesKey
        }

        /// 書き込んだあとの `text` を出す。消えた記法の分だけカーソルも前へ動かし、打っていた所に残す。
        func showWritten(_ text: String, in view: LineUITextView) {
            let removed = view.textWithDates == staleShortcut + text ? staleShortcut.utf16.count : 0
            let location = max(view.selectedRange.location - removed, 0)
            staleShortcut = ""
            show(text, in: view)
            if removed > 0 { view.selectedRange = NSRange(location: location, length: 0) }
        }

        /// 遅れて来た更新を飛ばしたあと、今の本文と入力欄が違ったままなら合わせる
        /// （打つ前と同じ文字に、入力欄の外から戻されたとき）。
        func scheduleCatchUp(_ view: LineUITextView) {
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self, let view, view.markedTextRange == nil, !hasUnwrittenText,
                      view.textWithDates != parent.text else { return }
                showWritten(parent.text, in: view)
            }
        }

        // MARK: 文字の装飾（issue #18）

        /// 入力欄の文字に、行の装飾を付けたもの。まだ書き込んでいない文字は、書き込んだときと同じ付け方をする。
        func block(for text: String) -> EditableBlock {
            guard let block = parent.currentBlock?() else { return EditableBlock(kind: .paragraph, text: text) }
            return block.text == text ? block : block.replacingText(with: text)
        }

        /// 選んでいる文字を調べて、変わっていればバーを書式のボタンに替える・戻す（docs/editing.md 2.10）。
        fileprivate func updateSelectedStyle(_ textView: UITextView) {
            guard parent.onStyle != nil, let view = textView as? LineUITextView else { return }
            var selected: SelectedStyle?
            let selection = view.selectedRange
            if view.isFirstResponder, calendar == nil, view.markedTextRange == nil, selection.length > 0 {
                let range = view.characterOffset(selection.location) ..< view.characterOffset(NSMaxRange(selection))
                if !range.isEmpty {
                    selected = SelectedStyle(range: range, style: block(for: view.textWithDates).commonStyle(in: range))
                }
            }
            guard selected != selectedStyle else { return }
            selectedStyle = selected
            if selected == nil, isChoosingColor {
                closeColors(in: view)
            } else {
                if isChoosingColor { showColors(in: view) }
                attachToolbar(to: view)
            }
        }

        /// 選んだ文字全部に付いていれば外し、そうでなければ全部に付ける。
        func toggleStyle(_ key: WritableKeyPath<TextStyle, Bool>, in view: LineUITextView) {
            guard let isOn = selectedStyle?.style[keyPath: key] else { return }
            changeStyle(in: view) { $0[keyPath: key] = !isOn }
        }

        func setColor(_ color: NotionColor, in view: LineUITextView) {
            changeStyle(in: view) { $0.color = color }
        }

        private func changeStyle(in view: LineUITextView, _ change: (inout TextStyle) -> Void) {
            guard let range = selectedStyle?.range, view.markedTextRange == nil else { return }
            if hasUnwrittenText { writeText(view) }
            guard let block = parent.currentBlock?(), block.text == view.textWithDates else { return }
            let changed = block.restyled(in: range, change)
            if changed != block { parent.onStyle?(changed) }
            // 文字は入れ直さないので、選んだ範囲はそのまま残る（続けてほかの書式も付けられる）
            SwitchMotion.fade(view)
            restyle(view)
            updateSelectedStyle(view)
        }

        /// キーボードの場所に、文字の色と背景の色を出す。
        func openColors(in view: LineUITextView) {
            guard selectedStyle != nil else { return }
            isChoosingColor = true
            showColors(in: view, isNew: true)
            attachToolbar(to: view)
            view.reloadInputViews()
        }

        private func showColors(in view: LineUITextView, isNew: Bool = false) {
            let bottomInset = view.window?.safeAreaInsets.bottom ?? 0
            view.setInput(
                TextColorPicker(current: selectedStyle?.style.color ?? .default, bottomInset: bottomInset) { [weak self, weak view] in
                    if let view { self?.setColor($0, in: view) }
                },
                height: TextColorPicker.height + bottomInset,
                isNew: isNew
            )
        }

        func closeColors(in view: LineUITextView) {
            guard isChoosingColor else { return }
            isChoosingColor = false
            view.inputView = nil
            attachToolbar(to: view)
            if view.isFirstResponder { view.reloadInputViews() }
        }

        /// これから打つ文字の見た目を、カーソルの前の文字に合わせる（リンクのすぐ後ろでは、リンクにしない）。
        func updateTypingAttributes(_ view: UITextView) {
            guard view.markedTextRange == nil else { return }
            guard !shownRuns.isEmpty, let view = view as? LineUITextView else {
                view.typingAttributes = parent.textAttributes
                return
            }
            let selection = view.selectedRange
            // 選んだ文字を打ち直すときは、選んだ先頭の文字に合わせる
            let position = view.characterOffset(selection.location) + (selection.length > 0 ? 1 : 0)
            view.typingAttributes = parent.styledAttributes(block(for: view.textWithDates).insertionStyle(at: position))
        }

        /// 打ったあとの装飾を、入力欄の文字を入れ直さずに付け直す（カーソルや取り消しの記録をそのままにする）。
        fileprivate func restyle(_ textView: UITextView) {
            guard textView.markedTextRange == nil,
                  let view = textView as? LineUITextView, let block = parent.currentBlock?(),
                  !(block.runs.isEmpty && shownRuns.isEmpty), block.text == view.textWithDates
            else { return }
            let storage = view.textStorage
            let characters = Array(view.text)
            let runs = block.runs.isEmpty ? [StyleRun(length: characters.count, style: .plain)] : block.runs
            var rest = characters[...]
            var location = 0
            storage.beginEditing()
            for run in runs {
                let length = String(rest.prefix(run.length)).utf16.count
                rest = rest.dropFirst(run.length)
                let attributes = parent.styledAttributes(run.style)
                storage.enumerateAttribute(.attachment, in: NSRange(location: location, length: length)) { value, range, _ in
                    var attributes = attributes
                    if let value { attributes[.attachment] = (value as? DateAttachment)?.restyled(attributes) ?? value }
                    storage.setAttributes(attributes, range: range)
                }
                location += length
            }
            slant(storage)
            CodeBox.addSpacing(to: storage)
            storage.endEditing()
            view.setNeedsLayout()
            shownRuns = block.runs
            updateTypingAttributes(view)
        }

        /// 斜体の文字のうち、斜体のフォントが無い日本語などを傾ける。
        private func slant(_ storage: NSTextStorage) {
            storage.enumerateAttribute(.uprightFont, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
                guard let font = value as? UIFont else { return }
                var location = range.location
                for piece in SlantedFont.pieces((storage.string as NSString).substring(with: range), font: font) {
                    let length = (piece.text as NSString).length
                    storage.addAttribute(.font, value: piece.font, range: NSRange(location: location, length: length))
                    location += length
                }
            }
        }

        // MARK: `@` で日付を入れる（docs/editing.md 2.5）

        /// カーソルの前の `@` を調べて、候補が変わればバーを入れ替える。変換中（確定する前）の `@` でも出す。
        private func updateDateQuery(_ textView: UITextView) {
            guard parent.allowsDates, let view = textView as? LineUITextView else { return }
            var query: DateQuery?
            if view.isFirstResponder, calendar == nil, view.selectedRange.length == 0 {
                query = DateInput.query(in: view.textWithDates, cursor: view.characterOffset(view.selectedRange.location))
            }
            let candidates = query.map { DateInput.candidates($0.name) } ?? []
            dateQuery = query
            guard candidates != dateCandidates else { return }
            dateCandidates = candidates
            attachToolbar(to: view)
            view.revealCursor()
        }

        /// 打っている `@…` を日付に替える。入れた日付の位置を返す。
        @discardableResult
        func insertDate(_ date: DateMention, in view: LineUITextView) -> Int? {
            guard let query = dateQuery else { return nil }
            // 変換中の「@」は、先に確定させてから置き換える
            if view.markedTextRange != nil { view.unmarkText() }
            let characters = Array(view.textWithDates)
            guard query.end <= characters.count, "@＠".contains(characters[query.start]) else { return nil }
            let after = characters[query.end...]
            // 続けて書きやすいよう、Notionと同じく後ろに空白を1つ入れる
            let space = after.first?.isWhitespace == true ? "" : " "
            let text = String(characters[..<query.start]) + date.token + space + String(after)
            view.inputDelegate?.textWillChange(view)
            show(text, in: view)
            let location = view.utf16Offset(query.start)
            view.selectedRange = NSRange(location: location + 2, length: 0)
            view.inputDelegate?.textDidChange(view)
            dateQuery = nil
            dateCandidates = []
            view.updatePlaceholder()
            writeText(view)
            attachToolbar(to: view)
            return location
        }

        // MARK: 日付を押したときのカレンダー

        /// - Parameter location: 押した日付の位置（UTF-16）
        func openCalendar(at location: Int, in view: LineUITextView) {
            if view.markedTextRange != nil { view.unmarkText() }
            if hasUnwrittenText { writeText(view) }
            let keepsKeyboard = calendar?.returnsToKeyboard ?? (parent.focusedID != nil || view.isFirstResponder)
            dateQuery = nil
            dateCandidates = []
            selectedStyle = nil
            closeColors(in: view)
            calendar = OpenCalendar(
                offset: view.characterOffset(location), returnsToKeyboard: keepsKeyboard, selection: view.selectedRange
            )
            show(view.textWithDates, in: view)
            showCalendar(in: view, isNew: true)
            attachToolbar(to: view)
            if !keepsKeyboard { parent.onCalendarOnly?(true) }
            if view.isFirstResponder {
                view.reloadInputViews()
            } else {
                view.becomeFirstResponder()
            }
            view.revealCursor()
        }

        /// 開いているカレンダーの中身を、今の日付にそろえる。
        private func showCalendar(in view: LineUITextView, isNew: Bool = false) {
            guard let calendar else { return }
            let characters = Array(view.textWithDates)
            guard calendar.offset < characters.count, let date = DateMention(token: characters[calendar.offset]) else { return }
            view.setCalendar(
                DateCalendarView(
                    date: date,
                    showsGrabber: !calendar.returnsToKeyboard,
                    bottomInset: view.window?.safeAreaInsets.bottom ?? 0,
                    onChange: { [weak self, weak view] in
                        if let view { self?.replaceDate(with: $0.token, in: view) }
                    },
                    onClear: { [weak self, weak view] in
                        guard let self, let view else { return }
                        replaceDate(with: "", in: view)
                        closeCalendar(in: view)
                    },
                    onClose: { [weak self, weak view] in
                        if let view { self?.closeCalendar(in: view) }
                    }
                ),
                isNew: isNew
            )
        }

        private func replaceDate(with replacement: String, in view: LineUITextView) {
            guard let offset = calendar?.offset else { return }
            var characters = Array(view.textWithDates)
            guard offset < characters.count, DateMention(token: characters[offset]) != nil else { return }
            characters.replaceSubrange(offset ... offset, with: Array(replacement))
            let old = view.selectedRange.location
            show(String(characters), in: view)
            if replacement.isEmpty {
                // 消した日付より後ろにあったカーソルは、1つ前へ
                let location = view.utf16Offset(offset)
                view.selectedRange = NSRange(location: old > location ? old - 1 : old, length: 0)
            }
            calendar?.selection = view.selectedRange
            view.updatePlaceholder()
            writeText(view)
            if !replacement.isEmpty { showCalendar(in: view) }
        }

        func closeCalendar(in view: LineUITextView) {
            guard let closing = calendar else { return }
            finishCalendar(in: view)
            if closing.returnsToKeyboard {
                view.reloadInputViews()
                view.revealCursor()
            } else {
                view.resignFirstResponder()
            }
        }

        /// カレンダーを片付ける（キーボードを出すかどうかは呼ぶ側で決める）。
        private func finishCalendar(in view: LineUITextView) {
            guard let closing = calendar else { return }
            calendar = nil
            view.inputView = nil
            show(view.textWithDates, in: view)
            attachToolbar(to: view)
            if !closing.returnsToKeyboard { parent.onCalendarOnly?(false) }
        }

        // MARK: 書き始める・やめる

        /// `cursorRequest` と `focusedID` に合わせて、書き始める・やめる。画面の更新中には変えられないので、次の回で行う。
        func scheduleFocus(_ view: LineUITextView) {
            guard parent.cursorRequest?.id == parent.id || (parent.focusedID == parent.id) != view.isFirstResponder else { return }
            // 待つ間にほかの行へ移っていることがあるので、そのときの状態で決め直す（前の状態のままだと、移った先から入力を奪う）
            DispatchQueue.main.async { [weak self, weak view] in
                if let self, let view { syncFocus(view) }
            }
        }

        private func syncFocus(_ view: LineUITextView) {
            // まだ画面に載っていなければ、載ったときにやり直す
            guard view.window != nil else { return }
            if let request = parent.cursorRequest, request.id == parent.id {
                // 先にカーソルを動かす。書き始めてから動かすと、前に書いていた所にキーボードが空白を足すことがある
                let offset = min(view.utf16Offset(request.offset), (view.text as NSString).length)
                let cursor = NSRange(location: offset, length: 0)
                if view.selectedRange != cursor { view.selectedRange = cursor }
                if !view.isFirstResponder { view.becomeFirstResponder() }
                parent.cursorRequest = nil
            } else if parent.focusedID == parent.id {
                if !view.isFirstResponder { view.becomeFirstResponder() }
            } else if view.isFirstResponder {
                if parent.focusedID == nil {
                    view.resignFirstResponder()
                } else {
                    // ほかの行へ移る途中。先にやめるとキーボードが一度隠れるので、移った先が受け取るのを待つ（issue #95）
                    resignIfNotTakenOver(view)
                }
            }
        }

        /// 移った先の行が無くなっていたときなどに、書いていない行へ入力が続かないようにする。
        private func resignIfNotTakenOver(_ view: LineUITextView) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self, weak view] in
                guard let self, let view, view.isFirstResponder, parent.focusedID != parent.id else { return }
                view.resignFirstResponder()
            }
        }

        func textViewDidBeginEditing(_ textView: UITextView) {
            if parent.focusedID != parent.id { parent.focusedID = parent.id }
            // 入力がいったん途切れて戻ったとき、選んだ文字は残っていても、選び直しの知らせは来ない
            updateSelectedStyle(textView)
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            // 変換中のままキーボードを閉じた・ほかの行へ移ったときも、見えている文字を残す
            if hasUnwrittenText { writeText(textView) }
            if let view = textView as? LineUITextView { finishCalendar(in: view) }
            updateDateQuery(textView)
            updateSelectedStyle(textView)
            // ほかの行へ移ったときは、そちらが focusedID を書き換える
            DispatchQueue.main.async { [parent] in
                guard !textView.isFirstResponder else { return }
                // 行の種類が変わると、同じ行の入力欄が作り直される。新しい欄で書き続けているなら、キーボードを閉じない
                if LineUITextView.focused?.lineID == parent.id { return }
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
            if let insertsNewline = parent.insertsNewline, let view = textView as? LineUITextView,
               range.length > 0 || insertsNewline(view.textWithDates, prefix.count) { return true }
            parent.onReturn?(prefix.count)
            return false
        }

        func textViewDidChange(_ textView: UITextView) {
            // 変換中の文字は `text` に入らないので、薄い見本の文字は見えている文字で出し分ける
            (textView as? LineUITextView)?.updatePlaceholder()
            // 変換中の文字は確定してから書き込む
            guard textView.markedTextRange == nil else {
                hasUnwrittenText = true
                updateDateQuery(textView)
                updateSelectedStyle(textView)
                return
            }
            writeText(textView)
            updateQuery(textView)
            updateDateQuery(textView)
            updateSelectedStyle(textView)
            // 枠は書くほど下へ伸びるので、キーボードの後ろに入らないようにする
            if parent.insertsNewline != nil { (textView as? LineUITextView)?.revealCursor() }
        }

        private func writeText(_ textView: UITextView) {
            hasUnwrittenText = false
            var newText = DateAttachment.text(of: textView.attributedText)
            // 枠の中と、Notionで行の中に改行を入れてある行では、改行を残す
            if parent.insertsNewline == nil, !parent.text.contains("\n") {
                newText = newText.replacingOccurrences(of: "\n", with: " ")
            }
            if newText.hasPrefix(staleShortcut) {
                newText.removeFirst(staleShortcut.count)
            } else {
                staleShortcut = ""
            }
            if parent.text != newText {
                parent.text = newText
                writtenTexts.wrote(parent.text)
                if let shortcut = LineEditing.shortcuts.first(where: { $0.prefix + parent.text == newText }) {
                    staleShortcut = shortcut.prefix
                }
            }
            // 確定の途中に見た目を触らないよう、入力が済む次の回で付け直す
            DispatchQueue.main.async { [weak self, weak textView] in
                guard let self, let view = textView as? LineUITextView else { return }
                // 続けて始めた変換を取り消したときは `text` が変わらず、画面の更新では記法が消えない
                if !staleShortcut.isEmpty, view.markedTextRange == nil { showWritten(parent.text, in: view) }
                restyle(view)
            }
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            guard textView.markedTextRange == nil else { return }
            // 変換を始める・確定する途中にも、変換中の印が無いまま呼ばれる。そこで見た目を触ると、打った文字が消えることがある
            if !hasUnwrittenText, (textView as? LineUITextView)?.textWithDates == parent.text { updateTypingAttributes(textView) }
            updateQuery(textView)
            updateDateQuery(textView)
            updateSelectedStyle(textView)
            // カレンダーを開いたまま、同じ行のほかの文字を押した
            if let calendar, calendar.returnsToKeyboard, textView.isFirstResponder, textView.selectedRange != calendar.selection {
                DispatchQueue.main.async { [weak self, weak textView] in
                    guard let self, let view = textView as? LineUITextView, let open = self.calendar,
                          view.selectedRange != open.selection else { return }
                    closeCalendar(in: view)
                }
            }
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

/// キーボードの上のバーの入れ物。中身に合わせて高さを変える（キーボードを出し直すと変換が切れるので、出し直さない）。
final class InputBarView: UIView {
    /// 画面に出た・大きさが変わった（`KeyboardInset` が余白を測り直す）
    static let didLayout = Notification.Name("InputBarView.didLayout")

    /// このバーを付けている入力欄
    weak var field: LineUITextView?

    /// ボタンの無い所か。そこを押したら、後ろに見えている本文を押したことにする
    var isEmpty: ((CGPoint) -> Bool)?

    var height: CGFloat = KeyboardToolbar.height(rows: 1) {
        didSet { if height != oldValue { invalidateIntrinsicContentSize() } }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        NotificationCenter.default.post(name: Self.didLayout, object: self)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // 同じ大きさのまま出し直されると layoutSubviews が呼ばれない
        if window != nil { setNeedsLayout() }
    }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: height)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        isEmpty?(point) == true ? nil : super.hitTest(point, with: event)
    }
}

extension NSAttributedString.Key {
    /// 書ける行の中のリンクの開く先。`.link` は、書ける入力欄では押しても開かず、見た目も変わるので使わない。
    static let noteLink = NSAttributedString.Key("NotionCardLink")
    /// 斜体の文字の、傾ける前のフォント
    static let uprightFont = NSAttributedString.Key("NotionCardUprightFont")
}

/// 先頭での削除と、日付・リンクのタップを受け取れる UITextView。
final class LineUITextView: UITextView, UIGestureRecognizerDelegate {
    /// 日付を押した（UTF-16 での位置）
    var onDateTap: ((Int) -> Void)?
    /// リンクを押した
    var onLinkTap: ((URL) -> Void)?
    let bar = InputBarView(frame: CGRect(x: 0, y: 0, width: 0, height: KeyboardToolbar.height(rows: 1)))
    private lazy var dateTap = UITapGestureRecognizer(target: self, action: #selector(dateTapped))
    private lazy var linkTap = UITapGestureRecognizer(target: self, action: #selector(linkTapped))
    /// リンクの長押し：開かずに、押した所へカーソルを入れる
    private lazy var linkPress = UILongPressGestureRecognizer(target: self, action: #selector(linkPressed))
    /// 書いていない行のタップ：押した文字の所にカーソルを入れて書き始める。
    /// iOSの標準のタップは、書いていない欄では言葉や行の端にカーソルを寄せるので使わない
    private lazy var focusTap = UITapGestureRecognizer(target: self, action: #selector(focusTapped))
    /// `focusTap` を受け取っている途中。同じタップを標準のタップにも渡すと、カーソルが端へ動かされる
    private var isPlacingCursor = false
    private var inputHost: UIHostingController<AnyView>?
    /// コードの文字の後ろに描く囲み
    var codeBoxes: [CALayer] = []
    var onBackspaceAtStart: (() -> Void)?
    /// どの行の入力欄か
    var lineID: String?
    /// いま書いている入力欄
    static var focused: LineUITextView? { lastFocused.flatMap { $0.isFirstResponder ? $0 : nil } }
    private static weak var lastFocused: LineUITextView?
    /// 画面に載った
    var onMoveToWindow: (() -> Void)?
    /// キーボードが出る直前
    var onWillFocus: (() -> Void)?
    let placeholderLabel = UILabel()
    private lazy var placeholderTop = placeholderLabel.topAnchor.constraint(equalTo: topAnchor)
    lazy var toolbarHost = UIHostingController(rootView: KeyboardToolbar(current: .paragraph, onPick: { _ in }, onDone: {}))

    override init(frame: CGRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        // 行の先頭のコードの囲みは、左へ少しはみ出す
        clipsToBounds = false
        placeholderLabel.textColor = UIColor(Palette.faint)
        placeholderLabel.isUserInteractionEnabled = false
        placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(placeholderLabel)
        NSLayoutConstraint.activate([
            placeholderLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            placeholderTop,
        ])
        bar.autoresizingMask = .flexibleHeight
        bar.field = self
        bar.isEmpty = { [weak self] point in
            guard let self else { return false }
            return toolbarHost.rootView.isEmpty(atX: point.x, width: bar.bounds.width)
        }
        dateTap.delegate = self
        addGestureRecognizer(dateTap)
        linkTap.delegate = self
        addGestureRecognizer(linkTap)
        focusTap.delegate = self
        addGestureRecognizer(focusTap)
        linkPress.delegate = self
        linkPress.minimumPressDuration = 0.4
        addGestureRecognizer(linkPress)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { onMoveToWindow?() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        drawCodeBoxes()
    }

    func setVerticalInsets(_ insets: LineTextView.VerticalInsets) {
        let inset = UIEdgeInsets(top: insets.top, left: 0, bottom: insets.bottom, right: 0)
        guard textContainerInset != inset else { return }
        textContainerInset = inset
        placeholderTop.constant = insets.top
    }

    /// コードを書くとき：打ったままの文字にする。
    func setTypesAsIs(_ asIs: Bool) {
        guard markedTextRange == nil, (autocorrectionType == .no) != asIs else { return }
        autocorrectionType = asIs ? .no : .default
        spellCheckingType = asIs ? .no : .default
        autocapitalizationType = asIs ? .none : .sentences
        smartQuotesType = asIs ? .no : .default
        smartDashesType = asIs ? .no : .default
        // 書いている途中で種類を変えたとき。画面の更新が済んでから
        DispatchQueue.main.async { [weak self] in
            if let self, isFirstResponder { reloadInputViews() }
        }
    }

    // MARK: - 日付

    /// 入力欄の中身。日付は1文字の印（`DateMention.token`）にする。
    var textWithDates: String { DateAttachment.text(of: attributedText) }

    /// 日付は入力欄でも印でも1文字なので、文字数で数えた位置はどちらでも同じ。
    func characterOffset(_ utf16: Int) -> Int {
        let string = text as NSString
        return string.substring(to: min(utf16, string.length)).count
    }

    func utf16Offset(_ characters: Int) -> Int {
        (text.prefix(characters) as Substring).utf16.count
    }

    /// その場所にある日付の位置。指で押しやすいよう、上下と左右に少し広げて見る。
    func dateLocation(at point: CGPoint) -> Int? {
        var found: Int?
        attributedText.enumerateAttribute(.attachment, in: NSRange(location: 0, length: attributedText.length)) { value, range, stop in
            guard value is DateAttachment,
                  let start = position(from: beginningOfDocument, offset: range.location),
                  let end = position(from: start, offset: range.length),
                  let textRange = textRange(from: start, to: end)
            else { return }
            if firstRect(for: textRange).insetBy(dx: -4, dy: -10).contains(point) {
                found = range.location
                stop.pointee = true
            }
        }
        return found
    }

    /// その場所にあるリンクの開く先。文字の右の余白は含めない（そこを押すとカーソルが入る）。
    func link(at point: CGPoint) -> URL? {
        var found: URL?
        attributedText.enumerateAttribute(.noteLink, in: NSRange(location: 0, length: attributedText.length)) { value, range, stop in
            guard let link = value as? String, let url = URL(string: link),
                  let start = position(from: beginningOfDocument, offset: range.location),
                  let end = position(from: start, offset: range.length),
                  let textRange = textRange(from: start, to: end)
            else { return }
            if selectionRects(for: textRange).contains(where: { $0.rect.width > 0 && $0.rect.contains(point) }) {
                found = url
                stop.pointee = true
            }
        }
        return found
    }

    /// 日付やリンクの上のタップは、カーソルを入れずに、日付の操作・リンクを開く操作にする。
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        let point = gestureRecognizer.location(in: self)
        let isOnDate = dateLocation(at: point) != nil
        if gestureRecognizer === dateTap { return isOnDate }
        let isOnLink = !isOnDate && link(at: point) != nil
        if gestureRecognizer === linkTap { return isOnLink }
        // 書いている途中の長押しは、いつもの長押し（カーソルを動かす）に任せる
        if gestureRecognizer === linkPress { return isOnLink && !isFirstResponder }
        if gestureRecognizer === focusTap {
            guard !isOnDate, !isOnLink, !isFirstResponder else { return false }
            isPlacingCursor = true
            DispatchQueue.main.async { [weak self] in self?.isPlacingCursor = false }
            return true
        }
        if isOnDate || isOnLink || !isFirstResponder || isPlacingCursor, gestureRecognizer is UITapGestureRecognizer { return false }
        if isOnLink, !isFirstResponder, gestureRecognizer is UILongPressGestureRecognizer { return false }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    @objc private func dateTapped() {
        if let location = dateLocation(at: dateTap.location(in: self)) { onDateTap?(location) }
    }

    @objc private func linkTapped() {
        if let url = link(at: linkTap.location(in: self)) { onLinkTap?(url) }
    }

    @objc private func focusTapped() {
        placeCursor(at: focusTap.location(in: self))
    }

    @objc private func linkPressed() {
        if linkPress.state == .began { placeCursor(at: linkPress.location(in: self)) }
    }

    /// 押した所にカーソルを入れて、書き始める。
    func placeCursor(at point: CGPoint) {
        let position = closestPosition(to: point)
        // カーソルを先に動かす。前に書いていた所のまま書き始めてから動かすと、キーボードがそこの言葉を確定したと見て、空白を足すことがある
        if let position { selectedTextRange = textRange(from: position, to: position) }
        let selection = selectedRange
        becomeFirstResponder()
        if position != nil, selectedRange != selection { selectedRange = selection }
    }

    /// 読み上げでも日付を変えたりリンクを開いたりできるように、行の操作に足す。
    override var accessibilityCustomActions: [UIAccessibilityCustomAction]? {
        get {
            var actions = super.accessibilityCustomActions ?? []
            attributedText.enumerateAttribute(.attachment, in: NSRange(location: 0, length: attributedText.length)) { value, range, _ in
                guard let date = value as? DateAttachment else { return }
                actions.append(UIAccessibilityCustomAction(name: "\(DateLabel.text(date.mention))を変える") { [weak self] _ in
                    self?.onDateTap?(range.location)
                    return true
                })
            }
            attributedText.enumerateAttribute(.noteLink, in: NSRange(location: 0, length: attributedText.length)) { value, range, _ in
                guard let link = value as? String, let url = URL(string: link) else { return }
                let name = (text as NSString).substring(with: range)
                actions.append(UIAccessibilityCustomAction(name: "リンク「\(name)」を開く") { [weak self] _ in
                    self?.onLinkTap?(url)
                    return true
                })
            }
            return actions
        }
        set { super.accessibilityCustomActions = newValue }
    }

    /// 日付は部品なので、そのまま写すと貼った先で消える。見えている文字にして写す。
    override func copy(_ sender: Any?) {
        let selected = attributedText.attributedSubstring(from: selectedRange)
        super.copy(sender)
        if selected.containsAttachments(in: NSRange(location: 0, length: selected.length)) {
            UIPasteboard.general.string = DateLabel.display(DateAttachment.text(of: selected))
        }
    }

    override func cut(_ sender: Any?) {
        let selected = attributedText.attributedSubstring(from: selectedRange)
        super.cut(sender)
        if selected.containsAttachments(in: NSRange(location: 0, length: selected.length)) {
            UIPasteboard.general.string = DateLabel.display(DateAttachment.text(of: selected))
        }
    }

    /// コピーした画像を貼り付けた
    var onPasteImages: (([NSItemProvider]) -> Void)?

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(paste(_:)), onPasteImages != nil, UIPasteboard.general.hasImages { return true }
        return super.canPerformAction(action, withSender: sender)
    }

    override func paste(_ sender: Any?) {
        if let onPasteImages, UIPasteboard.general.hasImages, !Self.hasText(UIPasteboard.general) {
            onPasteImages(UIPasteboard.general.itemProviders)
        } else {
            super.paste(sender)
        }
    }

    /// 画像と一緒に、貼り付ける文章もあるか。Safariで画像をコピーすると付いてくる画像のURLは数えない。
    static func hasText(_ pasteboard: UIPasteboard) -> Bool {
        guard pasteboard.hasStrings, let text = pasteboard.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty
        else { return false }
        let isURL = !text.contains(where: \.isWhitespace) && URL(string: text)?.scheme?.hasPrefix("http") == true
        return !isURL
    }

    func setBarHeight(_ height: CGFloat) {
        if toolbarHost.view.superview == nil {
            // ホームバーの余白（34pt）を中身に足させない。足すと中身が半分の17pt上へずれて、上側が切れる
            toolbarHost.safeAreaRegions = []
            toolbarHost.view.frame = bar.bounds
            toolbarHost.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            bar.addSubview(toolbarHost.view)
        }
        bar.height = height
        // 高さ0のときは中身も見せない。出ているときは、下地の影が切れないようにする
        bar.clipsToBounds = height == 0
    }

    /// キーボードの代わりにカレンダーを出す。
    func setCalendar(_ calendar: DateCalendarView, isNew: Bool) {
        setInput(calendar, height: DateCalendarView.height(showsGrabber: calendar.showsGrabber) + calendar.bottomInset, isNew: isNew)
    }

    /// キーボードの代わりに出すもの（カレンダー、文字の色）。`isNew` でなければ中身だけ替える。
    func setInput(_ content: some View, height: CGFloat, isNew: Bool) {
        if isNew || inputHost == nil {
            let host = UIHostingController(rootView: AnyView(content.inputPanelBackground()))
            host.safeAreaRegions = []
            host.view.backgroundColor = .clear
            host.view.frame = CGRect(x: 0, y: 0, width: window?.bounds.width ?? 390, height: height)
            host.view.autoresizingMask = .flexibleWidth
            inputHost = host
            inputView = host.view
        } else {
            inputHost?.rootView = AnyView(content.inputPanelBackground())
        }
    }

    var enclosingScroll: UIScrollView? {
        var view = superview
        while let current = view, !(current is UIScrollView) { view = current.superview }
        return view as? UIScrollView
    }

    /// バーやカレンダーで見える範囲が狭くなったとき、書いている行が隠れないようにスクロールする。
    @objc func revealCursor() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            // 指でスクロールしている間（下へスワイプしてキーボードを閉じる途中など）と、指を離して流れている間は動かさない
            guard let self, isFirstResponder, let scroll = enclosingScroll, !scroll.isDragging, !scroll.isDecelerating else { return }
            let rect = bounds.height < 200 ? bounds : (selectedTextRange.map { self.caretRect(for: $0.end) } ?? bounds)
            scroll.scrollRectToVisible(convert(rect.insetBy(dx: 0, dy: -12), to: scroll), animated: true)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// 薄い見本の文字は、変換中の文字も含めて何も見えていないときだけ出す。
    func updatePlaceholder() {
        placeholderLabel.isHidden = placeholderLabel.text == nil || !text.isEmpty
    }

    /// 書いている行のカーソルの位置（文字数）。書いていなければ nil
    static var cursorInFocus: Int? {
        focused.map { $0.characterOffset($0.selectedRange.location) }
    }

    /// カーソルのある行に変換中の文字があれば、確定して書き込む。
    static func commitMarkedTextInFocus() {
        UIApplication.shared.sendAction(#selector(LineUITextView.commitMarkedText), to: nil, from: nil, for: nil)
    }

    /// 書いている行から `lineID` の行へ、その場でカーソルを移す。書いていなければ何もしない。
    /// 書いている行を消すときに使う。画面の更新で行が消えてから移ると、その間にキーボードが一度隠れる。
    static func moveFocus(to lineID: String, offset: Int) {
        guard let window = focused?.window, let next = find(lineID, in: window) else { return }
        // 先にカーソルを動かす（`syncFocus` と同じ理由）
        next.selectedRange = NSRange(location: min(next.utf16Offset(offset), (next.text as NSString).length), length: 0)
        next.becomeFirstResponder()
    }

    /// 下から出る画面に隠れないよう、`lineID` の行までスクロールする。余白が広がり終わってから。
    static func reveal(_ lineID: String) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
            guard let field = windows.lazy.compactMap({ find(lineID, in: $0) }).first, let scroll = field.enclosingScroll else { return }
            scroll.scrollRectToVisible(field.convert(field.bounds.insetBy(dx: 0, dy: -12), to: scroll), animated: true)
        }
    }

    private static func find(_ lineID: String, in view: UIView) -> LineUITextView? {
        if let field = view as? LineUITextView { return field.lineID == lineID ? field : nil }
        return view.subviews.lazy.compactMap { find(lineID, in: $0) }.first
    }

    /// カーソルのある行が、下の帯などに隠れないようにスクロールする。
    static func revealCursorInFocus() {
        UIApplication.shared.sendAction(#selector(LineUITextView.revealCursor), to: nil, from: nil, for: nil)
    }

    @objc func commitMarkedText() {
        guard markedTextRange != nil else { return }
        unmarkText()
        delegate?.textViewDidChange?(self)
    }

    @discardableResult
    override func becomeFirstResponder() -> Bool {
        if !isFirstResponder { onWillFocus?() }
        let isFocused = super.becomeFirstResponder()
        if isFocused { Self.lastFocused = self }
        return isFocused
    }

    override func deleteBackward() {
        if selectedRange.location == 0, selectedRange.length == 0, markedTextRange == nil {
            onBackspaceAtStart?()
            return
        }
        super.deleteBackward()
    }
}

/// キーボードの上に浮かぶ丸いボタン：左の Aa で行の種類のメニュー、右でキーボードを閉じる（docs/editing.md 2.2）。
/// 間には何も無く、後ろの本文が見える。文字を選ぶと、つながって横長の書式のバーになる（2.10）。
/// `#` に続けて打っている間は、中身がタグの候補に替わる（2.3）。
struct KeyboardToolbar: View {
    var current: EditableBlock.Kind?
    var onPick: (EditableBlock.Kind) -> Void
    var onDone: () -> Void
    /// 「Aa」のメニューの「画像」（2.14）
    var onPickImages: (() -> Void)?
    /// 「Aa」のメニューの「絵文字と色」。コールアウトを書いているときだけ（2.16）
    var onLook: (() -> Void)?
    /// `#タグ` を打っている間は、種類の切り替えの代わりにタグの候補を出す（docs/editing.md 2.3）
    var tagSuggestions: TagSuggestions?
    /// `@` を打っている間は、日付の候補を縦に積んで出す（2.5）
    var dateSuggestions: DateSuggestions?
    /// 箇条書き・番号付きリスト・ToDoを書いている間だけ出す、字下げのボタン（2.12）
    var indent: IndentButtons?
    /// 日付のカレンダーを開いている間は「続きを書く」だけを出す（2.5）
    var onResumeWriting: (() -> Void)?
    /// 文字を選んでいる間は、書式のボタンを出す（2.10）
    var formatting: Formatting?

    struct Formatting {
        /// 選んでいる文字に共通する装飾
        var style: TextStyle
        var isChoosingColor: Bool
        var onToggle: (WritableKeyPath<TextStyle, Bool>) -> Void
        var onLink: () -> Void
        var onColor: () -> Void
    }

    /// 動かせない向きは nil（薄くして、押せなくする）
    struct IndentButtons {
        var onShallower: (() -> Void)?
        var onDeeper: (() -> Void)?
    }

    struct DateSuggestions {
        var options: [DateInput.Candidate]
        var onPick: (DateInput.Candidate) -> Void
        /// 「日付を選ぶ」
        var onChoose: () -> Void
    }

    static let rowHeight: CGFloat = 44
    /// 画面の左右の端との間
    static let sideMargin: CGFloat = 12
    /// 書いている行との間と、キーボードとの間
    static let topMargin: CGFloat = 4
    static let bottomMargin: CGFloat = 8
    private static let resumeWidth: CGFloat = 136
    /// 「Aa」と字下げのボタンの間
    private static let indentGap: CGFloat = 8

    @Namespace private var glass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func height(rows: Int) -> CGFloat {
        topMargin + rowHeight * CGFloat(rows) + bottomMargin
    }

    var height: CGFloat {
        guard onResumeWriting == nil, formatting == nil, let dateSuggestions else { return Self.height(rows: 1) }
        return Self.height(rows: dateSuggestions.options.count + 1)
    }

    /// 左から `x` の所に、押せるものが何も無いか。ボタンのすぐ脇は、押しそこねで本文のカーソルが動かないよう、有ることにする。
    func isEmpty(atX x: CGFloat, width: CGFloat) -> Bool {
        let slop: CGFloat = 8
        if onResumeWriting != nil { return x < width - Self.sideMargin - Self.resumeWidth - slop }
        guard formatting == nil, dateSuggestions == nil, tagSuggestions == nil else { return false }
        let right = Self.sideMargin + Self.rowHeight + slop
        let left = right + (indent == nil ? 0 : Self.indentGap + Self.rowHeight * 2)
        return x > left && x < width - right
    }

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
        (.callout, "コールアウト", nil),
        (.code, "コード", "```"),
    ]

    var body: some View {
        BarGlassGroup {
            if let onResumeWriting {
                resumeRow(onResumeWriting)
            } else if let formatting {
                TextFormatBar(formatting: formatting, onDone: onDone)
                    .barGlass(Capsule(), id: "left", in: glass)
            } else if let dateSuggestions {
                dateList(dateSuggestions)
            } else if let tagSuggestions {
                suggestionRow(tagSuggestions)
            } else {
                roundButtons
            }
        }
        .animation(SwitchMotion.animation(reduceMotion: reduceMotion), value: formatting != nil)
        .padding(.horizontal, Self.sideMargin)
        .padding(.bottom, Self.bottomMargin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        // iOSがキーボードの上のボタンに足す丸い下地を付けない。付くと44ptに収まらず切れる。Menu にも効くよう両方指定する
        .menuStyle(.button)
        .buttonStyle(.plain)
    }

    private func resumeRow(_ action: @escaping () -> Void) -> some View {
        HStack {
            Spacer()
            Button(action: action) {
                Label("続きを書く", systemImage: "keyboard")
                    .font(.system(size: 14))
                    .frame(width: Self.resumeWidth, height: Self.rowHeight)
                    .contentShape(Capsule())
            }
            .foregroundStyle(Palette.text)
            .barGlass(Capsule(), id: "right", in: glass)
        }
    }

    /// 日付の候補：横に並べると、すぐ下のキーボードの変換候補と見分けにくいので縦に積む。
    private func dateList(_ suggestions: DateSuggestions) -> some View {
        VStack(spacing: 0) {
            ForEach(suggestions.options) { option in
                dateRow(isFirst: option.id == suggestions.options.first?.id, action: { suggestions.onPick(option) }) {
                    Text(option.title).font(.system(size: 16)).foregroundStyle(Palette.text)
                    Spacer()
                    Text(option.detail).font(.system(size: 14)).foregroundStyle(Palette.faint)
                }
            }
            dateRow(action: suggestions.onChoose) {
                Text("日付を選ぶ").font(.system(size: 16)).foregroundStyle(Palette.text)
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 13)).foregroundStyle(Palette.faint)
            }
        }
        .barGlass(RoundedRectangle(cornerRadius: Self.rowHeight / 2, style: .continuous), in: glass)
    }

    private func dateRow(isFirst: Bool = false, action: @escaping () -> Void, @ViewBuilder label: () -> some View) -> some View {
        Button(action: action) {
            HStack { label() }
                .padding(.horizontal, 22)
                .frame(height: Self.rowHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .top) {
            if !isFirst { Rectangle().fill(Palette.line).frame(height: 0.5) }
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
                                .contentShape(Capsule())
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
                // 左端の候補の丸みを、外側の丸みにそろえる
                .padding(.horizontal, 4)
            }
            closeButton
        }
        .frame(height: Self.rowHeight)
        .clipShape(Capsule())
        .barGlass(Capsule(), id: "right", in: glass)
    }

    private func indentPair(_ indent: IndentButtons) -> some View {
        HStack(spacing: 0) {
            indentButton("decrease.indent", label: "字下げを戻す", action: indent.onShallower)
            indentButton("increase.indent", label: "字下げする", action: indent.onDeeper)
        }
    }

    private func indentButton(_ image: String, label: String, action: (() -> Void)?) -> some View {
        Button { action?() } label: {
            Image(systemName: image)
                .font(.system(size: 17))
                .frame(width: Self.rowHeight, height: Self.rowHeight)
                .contentShape(Rectangle())
        }
        .foregroundStyle(action == nil ? Palette.faint.opacity(0.5) : Palette.text)
        .disabled(action == nil)
        .accessibilityLabel(label)
    }

    private var closeButton: some View {
        Button(action: onDone) {
            Image(systemName: "keyboard.chevron.compact.down")
                .font(.system(size: 18))
                .frame(width: Self.rowHeight, height: Self.rowHeight)
                .contentShape(Rectangle())
        }
        .foregroundStyle(Palette.text)
        .accessibilityLabel("キーボードを閉じる")
    }

    /// ふだんの丸いボタン：左に Aa（行の種類のメニュー）、右にキーボードを閉じる。
    /// 種類はふだんは行頭の記法で変えるので、ボタンを並べっぱなしにはしない（issue #24）。
    private var roundButtons: some View {
        HStack(spacing: 0) {
            Menu {
                if let onPickImages {
                    Button(action: onPickImages) { Label("画像", systemImage: "photo") }
                }
                if let onLook {
                    Button(action: onLook) { Label("絵文字と色", systemImage: "paintpalette") }
                }
                if onPickImages != nil || onLook != nil {
                    Divider()
                }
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
                    .frame(width: Self.rowHeight, height: Self.rowHeight)
                    .contentShape(Circle())
            }
            .foregroundStyle(Palette.text)
            .disabled(current == nil)
            .accessibilityLabel("行の種類")
            // Circle だと、横長のバーから戻るときに、枠の中央に丸が現れて滑る
            .barGlass(Capsule(), id: "left", in: glass)
            if let indent {
                indentPair(indent)
                    .barGlass(Capsule(), id: "indent", in: glass)
                    .padding(.leading, Self.indentGap)
            }
            Spacer()
            closeButton.barGlass(Capsule(), id: "right", in: glass)
        }
    }

    /// 見出しは1〜3のどれでも「見出し」を選んでいることにする。
    static func matches(_ current: EditableBlock.Kind?, _ kind: EditableBlock.Kind) -> Bool {
        guard let current else { return false }
        if kind == .heading2 { return [.heading1, .heading2, .heading3].contains(current) }
        return current == kind
    }
}

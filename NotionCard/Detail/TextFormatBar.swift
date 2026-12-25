import NoteStore
import NotionKit
import SwiftUI

/// 文字を選んでいる間、キーボードの上に出す書式のボタン（docs/editing.md 2.10、issue #45）。
struct TextFormatBar: View {
    let formatting: KeyboardToolbar.Formatting
    let onDone: () -> Void

    static let toggles: [(key: WritableKeyPath<TextStyle, Bool>, symbol: String, label: String)] = [
        (\.bold, "bold", "太字"),
        (\.italic, "italic", "斜体"),
        (\.strikethrough, "strikethrough", "取り消し線"),
        (\.underline, "underline", "下線"),
        (\.code, "chevron.left.forwardslash.chevron.right", "コード"),
    ]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Self.toggles, id: \.symbol) { item in
                button(item.label, isOn: formatting.style[keyPath: item.key], action: { formatting.onToggle(item.key) }) {
                    Image(systemName: item.symbol)
                }
            }
            button("リンク", isOn: formatting.style.link != nil, action: formatting.onLink) {
                Image(systemName: "link")
            }
            button("文字の色", isOn: formatting.isChoosingColor, action: formatting.onColor) {
                TextColorPicker.sample(formatting.style.color == .default ? .red : formatting.style.color)
            }
            button("キーボードを閉じる", isOn: false, action: onDone) {
                Image(systemName: "keyboard.chevron.compact.down")
            }
        }
        .padding(.horizontal, 6)
        .frame(height: KeyboardToolbar.rowHeight)
        .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 0.5) }
    }

    private func button(
        _ label: String, isOn: Bool, action: @escaping () -> Void, @ViewBuilder icon: () -> some View
    ) -> some View {
        Button(action: action) {
            icon()
                .font(.system(size: 17))
                .foregroundStyle(isOn ? Palette.infoAccent : Palette.text)
                .frame(maxWidth: .infinity)
                .frame(height: 34)
                .background(isOn ? Palette.infoBackground : .clear, in: RoundedRectangle(cornerRadius: 8))
                .frame(height: 42)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// キーボードの場所に出す、文字の色と背景の色。Notionと同じ9色ずつで、どちらか1つだけ選べる。
struct TextColorPicker: View {
    let current: NotionColor
    var bottomInset: CGFloat = 0
    let onPick: (NotionColor) -> Void

    static let height: CGFloat = 164
    static let textColors: [(color: NotionColor, name: String)] = [
        (.default, "既定"), (.gray, "グレー"), (.brown, "茶"), (.orange, "オレンジ"), (.yellow, "黄"),
        (.green, "緑"), (.blue, "青"), (.purple, "紫"), (.pink, "ピンク"), (.red, "赤"),
    ]
    static let backgroundColors: [(color: NotionColor, name: String)] = [
        (.default, "無し"), (.grayBackground, "グレー"), (.brownBackground, "茶"), (.orangeBackground, "オレンジ"),
        (.yellowBackground, "黄"), (.greenBackground, "緑"), (.blueBackground, "青"), (.purpleBackground, "紫"),
        (.pinkBackground, "ピンク"), (.redBackground, "赤"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            row("文字の色", Self.textColors)
            row("背景の色", Self.backgroundColors)
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 8 + bottomInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func row(_ title: String, _ colors: [(color: NotionColor, name: String)]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(Palette.sub)
                .frame(height: 24)
            HStack(spacing: 0) {
                ForEach(colors, id: \.color) { item in
                    Button { onPick(item.color) } label: {
                        Self.sample(item.color)
                            .font(.system(size: 17))
                            .frame(width: 30, height: 30)
                            .overlay(
                                RoundedRectangle(cornerRadius: 7)
                                    .strokeBorder(item.color == current ? Palette.infoAccent : Palette.line,
                                                  lineWidth: item.color == current ? 2 : 1)
                            )
                            .frame(maxWidth: .infinity)
                            .frame(height: 50)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(title) \(item.name)")
                    .accessibilityAddTraits(item.color == current ? .isSelected : [])
                }
            }
        }
    }

    /// その色の「A」。
    static func sample(_ color: NotionColor) -> some View {
        Text("A")
            .bold()
            .foregroundStyle(RichTextRenderer.textColor(color) ?? Palette.text)
            .frame(width: 26, height: 26)
            .background(RichTextRenderer.backgroundColor(color) ?? .clear, in: RoundedRectangle(cornerRadius: 6))
    }
}

/// リンクを付ける文字と、今の開く先。
struct LinkEdit: Equatable {
    let lineID: String
    /// 押したときの行の中身
    let block: EditableBlock
    /// 選んでいた範囲（文字数）
    let range: Range<Int>
    let url: String?

    /// 入力欄に最初から入れておく文字：今の開く先。無ければ、選んだ文字がURLのときだけその文字。
    var initialText: String {
        if let url { return url }
        let selected = block.slice(range).text
        return selected.hasPrefix("http") ? LinkText.url(from: selected) ?? "" : ""
    }
}

/// リンクの開く先を聞く。
struct LinkAlert: ViewModifier {
    @Binding var edit: LinkEdit?
    /// 開く先が nil なら、リンクを外す
    let onSave: (LinkEdit, String?) -> Void
    let onCancel: (LinkEdit) -> Void
    @State private var text = ""

    func body(content: Content) -> some View {
        content
            .onChange(of: edit) { _, new in
                if let new { text = new.initialText }
            }
            .alert("リンク", isPresented: Binding(get: { edit != nil }, set: { if !$0 { edit = nil } }), presenting: edit) { edit in
                TextField("https://", text: $text)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button(edit.url == nil ? "付ける" : "変える") {
                    if let link = LinkText.url(from: text) { onSave(edit, link) } else { onCancel(edit) }
                }
                    .disabled(LinkText.url(from: text) == nil)
                if edit.url != nil {
                    Button("リンクを外す", role: .destructive) { onSave(edit, nil) }
                }
                Button("キャンセル", role: .cancel) { onCancel(edit) }
            }
    }
}

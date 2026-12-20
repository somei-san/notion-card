import NotionKit
import SwiftUI

/// タグ画面（Google Keep の「ラベル」と同じ形。issue #29）。
///
/// 全文画面でタグのチップ（タグが無ければ「# タグ」）を押すと開く。
/// 上の欄で探し、無ければ「＋「#xx」を作る」。チェックで付ける・外す。押したらすぐ端末に残す（保存ボタンはない）。
struct TagPickerView: View {
    /// このDBのタグの選択肢（Notionの順）
    let options: [SelectOption]
    /// 開いたときに付いていたタグの名前
    let initiallyAttached: Set<String>
    var onChange: (SelectOption, Bool) -> Void

    @State private var attached: Set<String> = []
    /// 作ったばかりで、まだNotionの選択肢に無いタグ
    @State private var created: [SelectOption] = []
    @State private var search = ""
    @State private var didLoad = false
    @FocusState private var searchFocused: Bool

    private var allOptions: [SelectOption] {
        created.filter { new in !options.contains { $0.name == new.name } } + options
    }

    var body: some View {
        let rows = TagInput.pickerRows(allOptions, attached: attached, search: search)
        List {
            if let name = TagInput.newTagName(search: search, options: allOptions) {
                Button {
                    let option = SelectOption(id: nil, name: name, color: .default)
                    created.insert(option, at: 0)
                    set(option, on: true)
                    search = ""
                } label: {
                    Label("「#\(name)」を作る", systemImage: "plus")
                        .font(.system(size: 16))
                }
                .foregroundStyle(Color.accentColor)
            }
            ForEach(rows, id: \.name) { option in
                let on = attached.contains(option.name)
                Button {
                    set(option, on: !on)
                } label: {
                    HStack(spacing: 12) {
                        Circle()
                            .fill(TagColors.of(option.color).dot)
                            .frame(width: 10, height: 10)
                        Text("#\(option.name)")
                            .font(.system(size: 16))
                            .foregroundStyle(Palette.text)
                        Spacer()
                        Image(systemName: on ? "checkmark.square.fill" : "square")
                            .font(.system(size: 20))
                            .foregroundStyle(on ? Palette.text : Palette.faint)
                    }
                    .frame(minHeight: 36)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("#\(option.name)")
                .accessibilityValue(on ? "付いている" : "付いていない")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
            if rows.isEmpty, TagInput.newTagName(search: search, options: allOptions) == nil {
                Text("タグはまだありません。上の欄に名前を打つと作れます。")
                    .font(.system(size: 14))
                    .foregroundStyle(Palette.sub)
            }
        }
        .listStyle(.plain)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .top) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Palette.faint)
                TextField("タグを探す・作る", text: $search)
                    .focused($searchFocused)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit {
                        if let name = TagInput.newTagName(search: search, options: allOptions) {
                            let option = SelectOption(id: nil, name: name, color: .default)
                            created.insert(option, at: 0)
                            set(option, on: true)
                            search = ""
                        }
                    }
            }
            .padding(.horizontal, 12)
            .frame(height: 40)
            .background(Palette.banner, in: RoundedRectangle(cornerRadius: 10))
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Palette.page)
        }
        .background(Palette.page)
        .navigationTitle("タグ")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !didLoad else { return }
            didLoad = true
            attached = initiallyAttached
        }
    }

    private func set(_ option: SelectOption, on: Bool) {
        if on { attached.insert(option.name) } else { attached.remove(option.name) }
        onChange(option, on)
    }
}

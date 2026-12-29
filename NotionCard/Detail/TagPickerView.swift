import NotionKit
import SwiftUI

/// タグ画面（Google Keep の「ラベル」と同じ形。issue #29）。
///
/// 全文画面でタグのチップ（タグが無ければ「# タグ」）を押すと開く。
/// 上の欄で探し、無ければ「＋「#xx」を作る」。右の四角で付ける・外す。押したらすぐ端末に残す（保存ボタンはない）。
/// 続けて押しても隣のタグに当たらないように、開いている間は行の並びを変えない（issue #147）。
struct TagPickerView: View {
    /// このDBのタグの選択肢（Notionの順）
    let options: [SelectOption]
    /// 開いたときに付いていたタグの名前
    let initiallyAttached: Set<String>
    var onChange: (SelectOption, Bool) -> Void

    @State private var attached: Set<String> = []
    /// 開いたときに付いていたタグ。`initiallyAttached` は付け外しで変わるので、覚えておく
    @State private var original: Set<String> = []
    /// 作ったばかりで、まだNotionの選択肢に無いタグ
    @State private var created: [SelectOption] = []
    @State private var search = ""
    @State private var didLoad = false
    @FocusState private var searchFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var allOptions: [SelectOption] {
        created.filter { new in !options.contains { $0.name == new.name } } + options
    }

    var body: some View {
        let rows = TagInput.pickerRows(allOptions, attached: original.union(created.map(\.name)), search: search)
        List {
            if let name = TagInput.newTagName(search: search, options: allOptions) {
                Button {
                    let option = SelectOption(id: nil, name: name, color: .default)
                    created.insert(option, at: 0)
                    set(option, on: true)
                    search = ""
                } label: {
                    Label("「#\(name)」を作る", systemImage: "plus")
                        .listFont(16)
                }
                .foregroundStyle(Color.accentColor)
            }
            ForEach(rows, id: \.name) { option in
                row(option)
            }
            if rows.isEmpty, TagInput.newTagName(search: search, options: allOptions) == nil {
                Text("タグはまだありません。上の欄に名前を打つと作れます。")
                    .listFont(14)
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
            original = initiallyAttached
        }
    }

    /// 名前の所に触れても変わらないように、押せるのは右の四角だけにする。
    private func row(_ option: SelectOption) -> some View {
        let on = attached.contains(option.name)
        let change = TagInput.pickerChange(option.name, original: original, attached: attached)
        return HStack(spacing: 12) {
            HStack(spacing: 12) {
                Circle()
                    .fill(TagColors.of(option.color).dot)
                    .frame(width: 10, height: 10)
                Text("#\(option.name)")
                    .listFont(16)
                    .foregroundStyle(Palette.text)
                Spacer(minLength: 0)
                if let change {
                    Text(change.rawValue)
                        .listFont(13, weight: .semibold)
                        .foregroundStyle(colors(of: change).foreground)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .accessibilityHidden(true)
            Button {
                set(option, on: !on)
            } label: {
                Image(systemName: on ? "checkmark.square.fill" : "square")
                    .font(.system(size: 20))
                    .foregroundStyle(on ? Palette.text : Palette.faint)
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                    .symbolEffect(.bounce, value: reduceMotion ? false : on)
                    .frame(width: Self.checkWidth)
                    .frame(minHeight: 52)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("#\(option.name)")
            .accessibilityValue((on ? "付いている" : "付いていない") + (change.map { "、今\($0.rawValue)" } ?? ""))
            .accessibilityAddTraits(on ? .isSelected : [])
        }
        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 0))
        .alignmentGuide(.listRowSeparatorTrailing) { $0.width - 16 }
        .listRowBackground(
            (change.map { colors(of: $0).background } ?? Palette.page)
                .animation(SwitchMotion.animation(reduceMotion: reduceMotion), value: change)
        )
    }

    /// 四角のまわりの、押せる幅
    private static let checkWidth: CGFloat = 56

    private func colors(of change: TagInput.PickerChange) -> TagColors {
        TagColors.of(change == .added ? .green : .orange)
    }

    private func set(_ option: SelectOption, on: Bool) {
        withAnimation(SwitchMotion.animation(reduceMotion: reduceMotion)) {
            if on { _ = attached.insert(option.name) } else { _ = attached.remove(option.name) }
        }
        onChange(option, on)
    }
}

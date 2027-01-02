import NotionKit
import SwiftUI

/// S12 タグの一覧（issue #40・#62）。全部のタグを折り返して並べ、押したタグで絞り込む。
/// 左上の鉛筆で、Notionのタグの並び（issue #64）と色も変えられる。名前を変える操作はNotionのAPIに無いので、Notionを開く。
struct TagListSheet: View {
    let tags: TagLineup
    /// タグごとのノートの数
    let counts: [String: Int]
    let totalCount: Int
    let selected: String?
    /// Notionの並びのタグ。`tags` は「最近選んだ順」のことがあるので分ける
    let notionOrder: [SelectOption]
    /// Notionでデータベースを開くリンク
    let notionURL: URL?
    let onSelect: (String?) -> Void
    /// 「すべて」より前に置くタグを変えたとき
    let onChangeFirst: (SelectOption?) -> Void
    /// 新しい並び（変えていなければ空）と、色を変えたタグ
    let onEdit: ([String], [String: NotionColor]) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 編集している途中のタグ。nil は編集していないとき
    @State private var editing: TagLineup?
    /// 色の一覧を開いているタグの行
    @State private var coloringID: String?

    var body: some View {
        NavigationStack {
            Group {
                if editing != nil { editList } else { chips }
            }
            .background(Palette.ground)
            .navigationTitle(editing == nil ? "タグ" : "タグを編集")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
        }
        .presentationDetents(editing == nil ? [.medium, .large] : [.large])
        // 編集の途中で、下に払ってうっかり捨てないようにする
        .interactiveDismissDisabled(editing != nil)
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if let editing {
            ToolbarItem(placement: .cancellationAction) {
                BarSymbolButton("キャンセル", .close) {
                    self.editing = nil
                    coloringID = nil
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                BarSymbolButton("完了", .done) {
                    if editing.first?.name != tags.first?.name { onChangeFirst(editing.first) }
                    let names = editing.changedNotionOrder(from: notionOrder) ?? []
                    let colors = editing.changedColors(from: notionOrder)
                    if !names.isEmpty || !colors.isEmpty { onEdit(names, colors) }
                    dismiss()
                }
            }
        } else {
            if !notionOrder.isEmpty {
                ToolbarItem(placement: .cancellationAction) {
                    BarSymbolButton("タグを編集", .edit) { editing = TagLineup(notionOrder, first: tags.first.map(FirstTag.init)) }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                BarSymbolButton("閉じる", .close) { dismiss() }
            }
        }
    }

    /// 「完了」でまとめてNotionへ送る。
    private var editList: some View {
        ReorderList(
            items: Binding(
                get: { editing?.rows ?? [] },
                // 「キャンセル」のあとに届いた変更で、編集に戻らないようにする
                set: { editing?.move(to: $0, notionOrder: notionOrder) }
            ),
            rowHeight: 52,
            label: \.label,
            accessory: colorAccessory,
            row: { row in
                Text(row.label)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(color(of: row))
                    .lineLimit(1)
            },
            footer: {
                VStack(alignment: .leading, spacing: 16) {
                    Text("「すべて」の上に1つ置くと、アプリを開いたときにそのタグから始まります。下の並びと色は、Notionのタグにも反映します。")
                    if let notionURL {
                        Link(destination: notionURL) {
                            Label("名前はNotionで変える", systemImage: "arrow.up.right.square")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(Palette.infoAccent)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 14)
                                .frame(height: 48)
                                .background(Palette.card, in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                }
            }
        )
    }

    /// 右端の丸と、押すと行の下に出る9色。
    private var colorAccessory: ReorderAccessory<TagLineup.Row> {
        ReorderAccessory(
            width: 62,
            button: { row in
                guard case let .tag(option) = row else { return AnyView(EmptyView()) }
                return AnyView(colorButton(option, rowID: row.id))
            },
            openID: coloringID,
            detailHeight: TagColorPicker.height,
            detail: { row in
                guard case let .tag(option) = row else { return AnyView(EmptyView()) }
                return AnyView(TagColorPicker(current: option.color) { editing?.setColor($0, of: option.name) })
            }
        )
    }

    private func colorButton(_ option: SelectOption, rowID: String) -> some View {
        Button {
            withAnimation(SwitchMotion.animation(reduceMotion: reduceMotion)) {
                coloringID = coloringID == rowID ? nil : rowID
            }
        } label: {
            Circle()
                .fill(TagColors.of(option.color).dot)
                .frame(width: 26, height: 26)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("#\(option.name) の色")
        .accessibilityValue(TagColorPicker.name(of: option.color))
    }

    private func color(of row: TagLineup.Row) -> Color {
        switch row {
        case .all: return Palette.text
        case let .tag(option): return TagColors.of(option.color).foreground
        }
    }

    private var chips: some View {
        ScrollView {
            FlowLayout(spacing: 10) {
                if let first = tags.first { chip(first) }
                chip("すべて", count: totalCount, colors: TagColors.of(.default), isSelected: selected == nil) {
                    onSelect(nil)
                }
                ForEach(tags.others, id: \.name) { chip($0) }
            }
            .padding(20)
        }
    }

    private func chip(_ option: SelectOption) -> some View {
        chip(
            "#\(option.name)", count: counts[option.name] ?? 0,
            colors: TagColors.of(option.color), isSelected: selected == option.name
        ) {
            onSelect(option.name)
        }
    }

    private func chip(
        _ label: String, count: Int, colors: TagColors, isSelected: Bool, action: @escaping () -> Void
    ) -> some View {
        Button {
            action()
            dismiss()
        } label: {
            HStack(spacing: 8) {
                Text(label)
                    .font(.system(size: 16, weight: .medium))
                    .lineLimit(1)
                    // 長い名前でも画面からはみ出さないようにする
                    .frame(maxWidth: 220)
                Text(count.formatted())
                    .font(.system(size: 13))
                    .monospacedDigit()
                    .opacity(0.7)
            }
            .foregroundStyle(isSelected ? Palette.ground : colors.foreground)
            .padding(.horizontal, 16)
            .frame(height: 44)
            .background(isSelected ? Palette.text : colors.background, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label)、\(count)件")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

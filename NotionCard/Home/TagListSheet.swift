import NotionKit
import SwiftUI

/// S12 タグの一覧（issue #40・#62）。全部のタグを折り返して並べ、押したタグで絞り込む。
/// 「並べ替え」で、Notionのタグの並びも変えられる（issue #64）。
struct TagListSheet: View {
    let tags: TagLineup
    /// タグごとのノートの数
    let counts: [String: Int]
    let totalCount: Int
    let selected: String?
    /// Notionの並びのタグ。`tags` は「最近選んだ順」のことがあるので分ける
    let notionOrder: [SelectOption]
    let onSelect: (String?) -> Void
    /// 「すべて」より前に置くタグを変えたとき
    let onChangeFirst: (SelectOption?) -> Void
    let onReorder: ([String]) -> Void

    @Environment(\.dismiss) private var dismiss
    /// 並べ替えている途中のタグ。nil は並べ替えていないとき
    @State private var reordering: TagLineup?

    var body: some View {
        NavigationStack {
            Group {
                if reordering != nil { reorderList } else { chips }
            }
            .background(Palette.ground)
            .navigationTitle(reordering == nil ? "タグ" : "タグを並べる")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
        }
        .presentationDetents(reordering == nil ? [.medium, .large] : [.large])
        // 並べ替えの途中で、下に払ってうっかり捨てないようにする
        .interactiveDismissDisabled(reordering != nil)
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if let reordering {
            ToolbarItem(placement: .cancellationAction) {
                BarSymbolButton("キャンセル", .close) { self.reordering = nil }
            }
            ToolbarItem(placement: .confirmationAction) {
                BarSymbolButton("完了", .done) {
                    if reordering.first?.name != tags.first?.name { onChangeFirst(reordering.first) }
                    if let names = reordering.changedNotionOrder(from: notionOrder) { onReorder(names) }
                    dismiss()
                }
            }
        } else {
            if !notionOrder.isEmpty {
                ToolbarItem(placement: .cancellationAction) {
                    BarSymbolButton("並べ替え", .reorder) { reordering = TagLineup(notionOrder, first: tags.first.map(FirstTag.init)) }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                BarSymbolButton("閉じる", .close) { dismiss() }
            }
        }
    }

    /// 「完了」でまとめてNotionへ送る。
    private var reorderList: some View {
        ReorderList(
            items: Binding(
                get: { reordering?.rows ?? [] },
                // 「キャンセル」のあとに届いた変更で、並べ替えに戻らないようにする
                set: { reordering?.move(to: $0, notionOrder: notionOrder) }
            ),
            rowHeight: 52,
            label: \.label,
            row: { row in
                Text(row.label)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(color(of: row))
                    .lineLimit(1)
            },
            footer: { Text("「すべて」の上に1つ置くと、アプリを開いたときにそのタグから始まります。下の並びは、Notionのタグの並びにもなります。") }
        )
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

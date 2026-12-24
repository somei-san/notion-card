import NotionKit
import SwiftUI

/// タグの一覧（仕様4.2、issue #40・#62）。チップを折り返して並べ、全体を一目で見て1つ選ぶ。
struct TagBoardView: View {
    /// 並べ替え済みのタグ
    let options: [SelectOption]
    /// タグごとのノートの数
    let counts: [String: Int]
    let totalCount: Int
    let selected: String?
    let order: TagOrder
    let onOrder: (TagOrder) -> Void
    let onSelect: (String?) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                FlowLayout(spacing: 10) {
                    chip("すべて", count: totalCount, color: .default, isSelected: selected == nil) {
                        choose(nil)
                    }
                    ForEach(options, id: \.name) { option in
                        chip("#\(option.name)", count: counts[option.name] ?? 0, color: option.color,
                             isSelected: selected == option.name) {
                            choose(option.name)
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
            .background(Palette.ground)
            .navigationTitle("タグ")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Picker("並び順", selection: Binding(get: { order }, set: onOrder)) {
                            ForEach(TagOrder.allCases) { Text($0.label).tag($0) }
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                    }
                    .accessibilityLabel("タグの並び順：\(order.label)")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("閉じる") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func choose(_ tag: String?) {
        onSelect(tag)
        dismiss()
    }

    private func chip(
        _ label: String, count: Int, color: NotionColor, isSelected: Bool, action: @escaping () -> Void
    ) -> some View {
        let colors = TagColors.of(color)
        return Button(action: action) {
            HStack(spacing: 8) {
                Text(label)
                    .font(.system(size: 16, weight: .medium))
                    .lineLimit(1)
                Text(count.formatted())
                    .font(.system(size: 13))
                    .monospacedDigit()
                    .opacity(0.75)
                    .fixedSize()
            }
            .foregroundStyle(isSelected ? Palette.ground : colors.foreground)
            .padding(.horizontal, 16)
            .frame(height: 44)
            .background(isSelected ? Palette.text : colors.background, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(label)、\(count)件")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

import NotionKit
import SwiftUI

/// S12 タグの一覧（issue #40・#62）。全部のタグを折り返して並べ、押したタグで絞り込む。
struct TagListSheet: View {
    let options: [SelectOption]
    /// タグごとのノートの数
    let counts: [String: Int]
    let totalCount: Int
    let selected: String?
    let onSelect: (String?) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                FlowLayout(spacing: 10) {
                    chip("すべて", count: totalCount, colors: TagColors.of(.default), isSelected: selected == nil) {
                        onSelect(nil)
                    }
                    ForEach(options, id: \.name) { option in
                        chip(
                            "#\(option.name)", count: counts[option.name] ?? 0,
                            colors: TagColors.of(option.color), isSelected: selected == option.name
                        ) {
                            onSelect(option.name)
                        }
                    }
                }
                .padding(20)
            }
            .background(Palette.ground)
            .navigationTitle("タグ")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("閉じる") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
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

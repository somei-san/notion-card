import NotionKit
import SwiftUI

/// 一覧の上のタグ（仕様4.2）。先頭は「すべて」。1つだけ選べる。
struct TagChipsBar: View {
    let options: [SelectOption]
    let selected: String?
    let onSelect: (String?) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(label: "すべて", dot: Palette.text, isSelected: selected == nil) {
                    onSelect(nil)
                }
                ForEach(options, id: \.name) { option in
                    chip(label: "#\(option.name)", dot: TagColors.of(option.color).dot, isSelected: selected == option.name) {
                        // もう一度タップで解除
                        onSelect(selected == option.name ? nil : option.name)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 6)
        }
    }

    private func chip(label: String, dot: Color, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Circle().fill(dot).frame(width: 8, height: 8)
                Text(label)
                    .font(.system(size: 14, weight: .medium))
                    .lineLimit(1)
            }
            .padding(.horizontal, 14)
            .frame(height: 36)
            .foregroundStyle(isSelected ? Palette.ground : Palette.text)
            .background(isSelected ? Palette.text : Palette.card, in: Capsule())
            .overlay(Capsule().strokeBorder(isSelected ? Color.clear : Palette.cardBorder))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

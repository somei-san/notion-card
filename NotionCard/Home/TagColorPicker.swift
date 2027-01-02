import NotionKit
import SwiftUI

/// タグの色を選ぶ1行。Notionのタグの色と同じ9色。
/// Notionの「既定」はアプリではグレーと同じ見た目なので、分けて出さない。
struct TagColorPicker: View {
    let current: NotionColor
    let onPick: (NotionColor) -> Void

    static let height: CGFloat = 52
    private static let colors = TextColorPicker.textColors.filter { $0.color != .default }

    static func name(of color: NotionColor) -> String {
        colors.first { $0.color == shown(color) }?.name ?? ""
    }

    private static func shown(_ color: NotionColor) -> NotionColor {
        color == .default ? .gray : color
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Self.colors, id: \.color) { item in
                let isCurrent = item.color == Self.shown(current)
                Button {
                    if !isCurrent { onPick(item.color) }
                } label: {
                    Circle()
                        .fill(TagColors.of(item.color).dot)
                        .frame(width: 26, height: 26)
                        .padding(4)
                        .overlay { Circle().strokeBorder(isCurrent ? Palette.text : .clear, lineWidth: 2) }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("色 \(item.name)")
                .accessibilityAddTraits(isCurrent ? .isSelected : [])
            }
        }
        .padding(.horizontal, 12)
    }
}

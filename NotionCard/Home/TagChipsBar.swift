import NotionKit
import SwiftUI

/// 一覧の上のタグ（仕様4.2）。先頭は「すべて」。1つだけ選べる。
struct TagChipsBar: View {
    let options: [SelectOption]
    let selected: String?
    let onSelect: (String?) -> Void
    let onShowAll: () -> Void

    var body: some View {
        ScrollViewReader { proxy in
            chips
                .onChange(of: selected) { _, tag in
                    // タグの一覧で選んだとき、最近選んだ順で前へ動いたときも、選んだタグが見えるようにする
                    withAnimation { proxy.scrollTo(tag ?? Self.allID) }
                }
        }
    }

    /// 「すべて」のチップのID。タグの名前と重ならないように、Notionのタグに使えないコンマを入れる
    private static let allID = ",all"

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if !options.isEmpty {
                    showAllButton
                }
                chip(label: "すべて", dot: nil, isSelected: selected == nil) {
                    onSelect(nil)
                }
                .id(Self.allID)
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

    private var showAllButton: some View {
        Button(action: onShowAll) {
            Image(systemName: "number")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Palette.text)
                .frame(width: 36, height: 36)
                .background(Palette.card, in: Circle())
                .overlay(Circle().strokeBorder(Palette.cardBorder))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("タグの一覧")
    }

    private func chip(label: String, dot: Color?, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let dot {
                    Circle().fill(dot).frame(width: 8, height: 8)
                }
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

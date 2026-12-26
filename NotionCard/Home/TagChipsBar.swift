import NotionKit
import SwiftUI

/// 一覧の上のタグ（仕様4.2）。「すべて」の前に、選んだタグを1つ置ける。1つだけ選べる。
/// 左端の「#」は動かさず、その右でチップだけを横に送る。
struct TagChipsBar: View {
    let tags: TagLineup
    let selected: String?
    let onSelect: (String?) -> Void
    let onShowAll: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            if hasTags {
                showAllButton
                    .padding(.leading, 20)
            }
            ScrollViewReader { proxy in
                chips
                    .onChange(of: selected) { _, tag in
                        // タグの一覧で選んだとき、最近選んだ順で前へ動いたときも、選んだタグが見えるようにする
                        withAnimation { proxy.scrollTo(tag ?? Self.allID) }
                    }
            }
        }
    }

    private var hasTags: Bool { tags.first != nil || !tags.others.isEmpty }

    /// 「#」とチップの間。送ったチップは、ここで薄れて消える
    private static let gap: CGFloat = 8

    /// 「すべて」のチップのID。タグの名前と重ならないように、Notionのタグに使えないコンマを入れる
    private static let allID = ",all"

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if let first = tags.first { chip(first) }
                chip(label: "すべて", dot: nil, isSelected: selected == nil) {
                    onSelect(nil)
                }
                .id(Self.allID)
                ForEach(tags.others, id: \.name) { chip($0) }
            }
            // 外側に付けると、チップの上下の線がスクロールの枠で切れる
            .padding(.vertical, 6)
        }
        // 余白ではなくマージンにして、選んだチップまで送ったときも、薄れる所にかからないようにする
        .contentMargins(.leading, hasTags ? Self.gap : 20, for: .scrollContent)
        .contentMargins(.trailing, 20, for: .scrollContent)
        .mask {
            HStack(spacing: 0) {
                LinearGradient(colors: [hasTags ? .clear : .black, .black], startPoint: .leading, endPoint: .trailing)
                    .frame(width: Self.gap)
                Color.black
            }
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

    private func chip(_ option: SelectOption) -> some View {
        chip(label: "#\(option.name)", dot: TagColors.of(option.color).dot, isSelected: selected == option.name) {
            // もう一度タップで解除
            onSelect(selected == option.name ? nil : option.name)
        }
        .id(option.name)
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

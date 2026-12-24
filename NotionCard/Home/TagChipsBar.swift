import NotionKit
import SwiftUI

/// 一覧の上のタグ（仕様4.2）。先頭は「すべて」。1つだけ選べる。右端のボタンでタグの一覧を開く。
struct TagChipsBar: View {
    let options: [SelectOption]
    let selected: String?
    let onSelect: (String?) -> Void
    let onShowAll: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            chips
            // 横に送っても動かない場所に置く
            Button(action: onShowAll) {
                Image(systemName: "square.grid.2x2")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Palette.text)
                    .frame(width: 48, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("タグの一覧")
        }
        .padding(.trailing, 6)
    }

    private var chips: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    chip(label: "すべて", dot: Palette.text, isSelected: selected == nil) {
                        onSelect(nil)
                    }
                    .id(Self.allID)
                    ForEach(options, id: \.name) { option in
                        chip(label: "#\(option.name)", dot: TagColors.of(option.color).dot, isSelected: selected == option.name) {
                            // もう一度タップで解除
                            onSelect(selected == option.name ? nil : option.name)
                        }
                        .id(Self.chipID(option.name))
                    }
                }
                .padding(.leading, 20)
                .padding(.trailing, 8)
                .padding(.vertical, 6)
            }
            // タグの一覧から選んだときや起動したときに、選んでいるチップが隠れたままにならないように
            .onChange(of: selected) { _, tag in
                withAnimation { proxy.scrollTo(Self.scrollID(tag)) }
            }
            .onChange(of: options.map(\.name)) {
                if selected != nil { proxy.scrollTo(Self.scrollID(selected)) }
            }
            .onAppear {
                if selected != nil { proxy.scrollTo(Self.scrollID(selected)) }
            }
        }
    }

    // タグ名が「すべて」でも重ならないように、頭に印を付ける
    private static let allID = "all"
    private static func chipID(_ name: String) -> String { "tag:" + name }
    private static func scrollID(_ tag: String?) -> String { tag.map(chipID) ?? allID }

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

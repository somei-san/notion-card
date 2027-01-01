import NoteStore
import NotionKit
import SwiftUI

/// コールアウトの絵文字と色を選ぶ画面（docs/editing.md 2.16）。押すとすぐ変わり、開いたまま続けて選べる。
struct CalloutLookPicker: View {
    let look: EditableBlock.Box
    let onPick: (EditableBlock.Box) -> Void

    /// 1行に7個。数を変えたら、`height` も1行につき48ずつ変える。
    static let emojis = [
        "💡", "📌", "⚠️", "✅", "❓", "📝", "🔥",
        "⭐️", "📅", "🛒", "🍳", "🔑", "💬", "😀",
        "❗️", "❌", "🚫", "🎯", "🏁", "⏰", "🔔",
        "📞", "✉️", "🔗", "📎", "📍", "🏠", "🏢",
        "🚃", "✈️", "💰", "💳", "🎁", "🎉", "💊",
        "🏥", "📚", "💻", "🔧", "🍜", "☕️", "❤️",
    ]
    static let colors: [(color: NotionColor, name: String)] =
        [(color: NotionColor.default, name: "既定")] + Array(TextColorPicker.backgroundColors.dropFirst())

    /// 画像のアイコンや、アイコンの無いコールアウトでは、色だけを選ぶ（画像を消すと、アプリでは戻せないため）
    static func height(showsEmoji: Bool) -> CGFloat { showsEmoji ? 482 : 176 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let emoji = look.emoji {
                title("絵文字")
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 2) {
                    ForEach(Self.emojis, id: \.self) { emojiButton($0, isSelected: Self.isSame($0, emoji)) }
                }
                .padding(.bottom, 12)
            }
            title("色")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 5), spacing: 10) {
                ForEach(Self.colors, id: \.color) { colorButton($0.color, name: $0.name) }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 28)
        .frame(maxWidth: 480, maxHeight: .infinity, alignment: .top)
        .frame(maxWidth: .infinity)
        .foregroundStyle(Palette.text)
    }

    /// 絵文字の見た目を指定する印（U+FE0F）は、付いたり付かなかったりする。
    static func isSame(_ a: String, _ b: String) -> Bool {
        a.replacingOccurrences(of: "\u{FE0F}", with: "") == b.replacingOccurrences(of: "\u{FE0F}", with: "")
    }

    private func title(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(Palette.sub)
            .padding(.bottom, 8)
    }

    private func emojiButton(_ emoji: String, isSelected: Bool) -> some View {
        Button {
            var look = look
            look.emoji = emoji
            onPick(look)
        } label: {
            Text(emoji)
                .font(.system(size: 28))
                .frame(maxWidth: .infinity, minHeight: 46)
                .overlay {
                    if isSelected { RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.infoAccent, lineWidth: 2) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func colorButton(_ color: NotionColor, name: String) -> some View {
        let isSelected = color == (look.color ?? .default)
        let shape = RoundedRectangle(cornerRadius: 10)
        return Button {
            var look = look
            look.color = color
            onPick(look)
        } label: {
            CalloutBlockView.background(color)
                .frame(height: 44)
                .clipShape(shape)
                .overlay(shape.strokeBorder(isSelected ? Palette.infoAccent : Palette.line, lineWidth: isSelected ? 2 : 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("色 \(name)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

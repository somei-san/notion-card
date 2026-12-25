import NoteStore
import NotionKit
import SwiftUI
import UIKit

/// 書いている行の中の日付（「@6月21日」）。1文字の部品として置くので、⌫1回で丸ごと消える（docs/editing.md 2.5）。
final class DateAttachment: NSTextAttachment {
    let mention: DateMention
    let style: Style

    struct Style: Equatable {
        var font: UIFont
        var struck: Bool
        /// カレンダーを開いている日付
        var selected: Bool
        var dark: Bool
    }

    init(_ mention: DateMention, style: Style) {
        self.mention = mention
        self.style = style
        super.init(data: nil, ofType: nil)
        let traits = UITraitCollection(userInterfaceStyle: style.dark ? .dark : .light)
        func color(_ color: Color) -> UIColor { UIColor(color).resolvedColor(with: traits) }

        let label = DateLabel.text(mention)
        var attributes: [NSAttributedString.Key: Any] = [
            .font: style.font,
            .foregroundColor: color(style.selected ? Palette.infoAccent : Palette.faint),
        ]
        if style.struck { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        let text = NSMutableAttributedString(string: "@" + label, attributes: attributes)
        if !style.selected {
            text.addAttribute(.foregroundColor, value: color(Palette.dateMark), range: NSRange(location: 0, length: 1))
        }

        let size = CGSize(width: ceil(text.size().width), height: ceil(style.font.lineHeight))
        image = UIGraphicsImageRenderer(size: size).image { _ in
            if style.selected {
                color(Palette.infoBackground).setFill()
                UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 4).fill()
            }
            text.draw(at: .zero)
        }
        bounds = CGRect(origin: CGPoint(x: 0, y: style.font.descender), size: size)
        accessibilityLabel = "日付 \(label)"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// 前後の装飾に合わせて描き直したもの。変わらなければ自分をそのまま返す。
    func restyled(_ attributes: [NSAttributedString.Key: Any]) -> DateAttachment {
        var style = style
        style.font = attributes[.font] as? UIFont ?? style.font
        style.struck = attributes[.strikethroughStyle] != nil
        return style == self.style ? self : DateAttachment(mention, style: style)
    }

    // MARK: - 文字列との行き来

    /// 行の中身（日付と文字の装飾）を、入力欄に出す形にする。
    static func attributed(
        _ block: EditableBlock, attributes: (TextStyle) -> [NSAttributedString.Key: Any], dark: Bool, selectedOffset: Int?
    ) -> NSAttributedString {
        let result = NSMutableAttributedString()
        var offset = 0
        for (segment, style) in block.pieces() {
            let attributes = attributes(style)
            switch segment {
            case let .text(text):
                result.append(NSAttributedString(string: text, attributes: attributes))
                offset += text.count
            case let .date(date):
                let font = attributes[.font] as? UIFont ?? .systemFont(ofSize: 16)
                let struck = attributes[.strikethroughStyle] != nil
                let style = Style(font: font, struck: struck, selected: offset == selectedOffset, dark: dark)
                let piece = NSMutableAttributedString(attachment: DateAttachment(date, style: style))
                piece.addAttributes(attributes, range: NSRange(location: 0, length: piece.length))
                result.append(piece)
                offset += 1
            }
        }
        return result
    }

    /// 入力欄の中身を、日付の印が入った文字列に戻す。
    static func text(of string: NSAttributedString) -> String {
        var result = ""
        string.enumerateAttribute(.attachment, in: NSRange(location: 0, length: string.length)) { value, range, _ in
            for character in (string.string as NSString).substring(with: range) {
                if character != "\u{FFFC}" {
                    result.append(character)
                } else if let date = value as? DateAttachment {
                    result += date.mention.token
                }
            }
        }
        return result
    }
}

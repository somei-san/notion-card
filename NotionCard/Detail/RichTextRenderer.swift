import NotionKit
import SwiftUI

/// Notionのリッチテキストを、SwiftUIで表示できる文字列にする（仕様4.6の文字装飾）。
enum RichTextRenderer {
    static func attributed(_ texts: [RichText], baseSize: CGFloat = 16, bold: Bool = false) -> AttributedString {
        var result = AttributedString()
        for text in texts {
            if let date = text.date {
                result += dateText(date, font: .system(size: baseSize, weight: bold || text.annotations.bold ? .bold : .regular))
                continue
            }
            if text.isUserMention {
                result += userText(text.plainText, font: .system(size: baseSize, weight: bold || text.annotations.bold ? .bold : .regular))
                continue
            }
            var piece = AttributedString(text.plainText)
            let a = text.annotations
            var font = Font.system(size: baseSize)
            if a.code {
                font = .system(size: baseSize * 0.88, design: .monospaced)
                // 読むだけの行では角丸にできないので、四角く塗る
                piece.backgroundColor = Palette.inlineCodeBackground
                piece.foregroundColor = Palette.inlineCodeText
            }
            if a.bold || bold { font = font.bold() }
            piece.font = font
            if a.italic { piece = slanted(text.plainText, code: a.code, bold: a.bold || bold, baseSize: baseSize, in: piece) }
            if a.strikethrough { piece.strikethroughStyle = .single }
            if a.underline { piece.underlineStyle = .single }
            if let color = textColor(a.color) { piece.foregroundColor = color }
            if let background = backgroundColor(a.color) { piece.backgroundColor = background }
            if let href = text.href, let url = URL(string: href) {
                piece.link = url
                piece.underlineStyle = .single
            }
            result += piece
        }
        return result
    }

    /// 斜体。日本語などは、文字ごとに傾けたフォントを付ける。
    private static func slanted(_ text: String, code: Bool, bold: Bool, baseSize: CGFloat, in piece: AttributedString) -> AttributedString {
        let weight: UIFont.Weight = bold ? .bold : .regular
        let font = code
            ? UIFont.monospacedSystemFont(ofSize: baseSize * 0.88, weight: weight)
            : UIFont.systemFont(ofSize: baseSize, weight: weight)
        var result = AttributedString()
        for part in SlantedFont.pieces(text, font: font) {
            var slanted = AttributedString(part.text)
            slanted.mergeAttributes(piece.runs.first?.attributes ?? AttributeContainer())
            slanted.font = Font(part.font as CTFont)
            result += slanted
        }
        return result
    }

    /// `@` で入れた日付：灰色の「@6月21日」（issue #51）。
    static func dateText(_ date: DateMention, font: Font) -> AttributedString {
        mentionText(DateLabel.text(date), font: font)
    }

    /// `@` で入れた人：日付と同じ灰色の「@名前」（issue #52）。Notionが返す文字には、はじめから `@` が付いている。
    static func userText(_ plainText: String, font: Font) -> AttributedString {
        mentionText(plainText.hasPrefix("@") ? String(plainText.dropFirst()) : plainText, font: font)
    }

    private static func mentionText(_ text: String, font: Font) -> AttributedString {
        var at = AttributedString("@")
        at.foregroundColor = Palette.dateMark
        var label = AttributedString(text)
        label.foregroundColor = Palette.faint
        var result = at + label
        result.font = font
        return result
    }

    /// 日付の印（`DateMention.token`）が入った文字列。カードの冒頭に使う。
    static func attributed(_ text: String, font: Font) -> AttributedString {
        var result = AttributedString()
        for segment in DateMention.segments(of: text) {
            switch segment {
            case let .text(text): result += AttributedString(text)
            case let .date(date): result += dateText(date, font: font)
            }
        }
        return result
    }

    /// 文字色（`blue` など）。既定と背景色は nil。
    static func textColor(_ color: NotionColor) -> Color? {
        switch color {
        case .default, .grayBackground, .brownBackground, .orangeBackground, .yellowBackground,
             .greenBackground, .blueBackground, .purpleBackground, .pinkBackground, .redBackground:
            return nil
        default:
            return TagColors.of(color).foreground
        }
    }

    /// 背景色（`blue_background` など）。
    static func backgroundColor(_ color: NotionColor) -> Color? {
        switch color {
        case .grayBackground, .brownBackground, .orangeBackground, .yellowBackground,
             .greenBackground, .blueBackground, .purpleBackground, .pinkBackground, .redBackground:
            return TagColors.of(color).background
        default:
            return nil
        }
    }
}

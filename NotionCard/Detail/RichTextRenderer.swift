import NotionKit
import SwiftUI

/// Notionのリッチテキストを、SwiftUIで表示できる文字列にする（仕様4.6の文字装飾）。
enum RichTextRenderer {
    static func attributed(_ texts: [RichText], baseSize: CGFloat = 16, bold: Bool = false) -> AttributedString {
        var result = AttributedString()
        for text in texts {
            var piece = AttributedString(text.plainText)
            let a = text.annotations
            var font = Font.system(size: baseSize)
            if a.code {
                font = .system(size: baseSize * 0.88, design: .monospaced)
                piece.backgroundColor = Palette.codeBackground
            }
            if a.bold || bold { font = font.bold() }
            if a.italic { font = font.italic() }
            piece.font = font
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

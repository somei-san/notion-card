import CoreText
import SwiftUI
import UIKit

/// 斜体。英数字はフォントの斜体を使う。日本語のフォントには斜体が無いので、同じくらい傾けて描く。
enum SlantedFont {
    /// 英数字の斜体と同じくらいの傾き（約11度）
    private static let slant = CGAffineTransform(a: 1, b: 0, c: 0.2, d: 1, tx: 0, ty: 0)

    /// 斜体のあるフォントにしたもの。
    static func italic(_ font: UIFont) -> UIFont {
        let descriptor = font.fontDescriptor
        guard let italic = descriptor.withSymbolicTraits(descriptor.symbolicTraits.union(.traitItalic)) else { return font }
        return UIFont(descriptor: italic, size: font.pointSize)
    }

    /// 文字ごとの斜体のフォント。`font` は傾けていないフォント。
    static func pieces(_ text: String, font: UIFont) -> [(text: String, font: UIFont)] {
        var result: [(text: String, font: UIFont)] = []
        for character in text {
            let needsSlant = needsSlant(character)
            let isSame = result.last.map { last in last.text.last.map(Self.needsSlant) == needsSlant } ?? false
            if isSame {
                result[result.count - 1].text.append(character)
            } else {
                result.append((String(character), font))
            }
        }
        return result.map { piece in
            guard piece.text.first.map(needsSlant) == true else { return (piece.text, italic(font)) }
            return (piece.text, slanted(font, for: piece.text))
        }
    }

    /// その文字を出すフォント（日本語ならヒラギノなど）を選んで、傾けたもの。
    private static func slanted(_ font: UIFont, for text: String) -> UIFont {
        let base = font as CTFont
        let actual = CTFontCreateForString(base, text as CFString, CFRange(location: 0, length: (text as NSString).length))
        var matrix = slant
        return CTFontCreateCopyWithAttributes(actual, font.pointSize, &matrix, nil) as UIFont
    }

    /// 斜体のフォントが無い文字か。絵文字は傾けない。
    private static func needsSlant(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else { return false }
        return scalar.value >= 0x2E80 && scalar.value != 0xFFFC && !scalar.properties.isEmojiPresentation
    }
}

import SwiftUI

/// 検索の結果で、見つかった言葉を目立たせる（issue #42）。
enum SearchHighlight {
    /// - Parameter hits: 見つかった所（UTF-16の位置）。読みで見つけたときなど、打った言葉と同じ文字とは限らない。
    static func attributed(_ text: String, hits: [Range<Int>]) -> AttributedString {
        var result = AttributedString(text)
        let length = text.utf16.count
        for hit in hits where hit.upperBound <= length {
            guard let lower = AttributedString.Index(String.Index(utf16Offset: hit.lowerBound, in: text), within: result),
                  let upper = AttributedString.Index(String.Index(utf16Offset: hit.upperBound, in: text), within: result)
            else { continue }
            result[lower..<upper].backgroundColor = Palette.searchHit
            result[lower..<upper].foregroundColor = Palette.text
        }
        return result
    }
}

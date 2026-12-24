import SwiftUI

/// 検索の結果で、見つかった言葉を目立たせる（issue #42）。
enum SearchHighlight {
    static func attributed(_ text: String, query: String) -> AttributedString {
        var result = AttributedString(text)
        for range in ranges(in: text, query: query) {
            guard let lower = AttributedString.Index(range.lowerBound, within: result),
                  let upper = AttributedString.Index(range.upperBound, within: result) else { continue }
            result[lower..<upper].backgroundColor = Palette.searchHit
            result[lower..<upper].foregroundColor = Palette.text
        }
        return result
    }

    /// 空白で区切った語ごとに、見つかった所を全部返す。大文字と小文字、全角と半角は区別しない。
    static func ranges(in text: String, query: String) -> [Range<String.Index>] {
        query.split(whereSeparator: \.isWhitespace).flatMap { term -> [Range<String.Index>] in
            var found: [Range<String.Index>] = []
            var start = text.startIndex
            while let range = text.range(
                of: term, options: [.caseInsensitive, .widthInsensitive], range: start..<text.endIndex
            ), !range.isEmpty {
                found.append(range)
                start = range.upperBound
            }
            return found
        }
    }
}

import Foundation
import NoteStore

/// 検索画面の判定（仕様4.10、issue #42）。画面から切り離してテストする。
enum SearchLogic {
    static let maxRecentSearches = 8

    /// 空白（全角も）で区切った語。
    static func terms(_ query: String) -> [String] {
        query.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// 文字の中で、検索した語に当たる範囲。前から順に、重ならないようにまとめる。
    static func matches(in text: String, query: String) -> [Range<String.Index>] {
        var found: [Range<String.Index>] = []
        for term in terms(query) {
            var start = text.startIndex
            while start < text.endIndex,
                  let range = text.range(of: term, options: [.caseInsensitive, .widthInsensitive], range: start..<text.endIndex),
                  !range.isEmpty {
                found.append(range)
                start = range.upperBound
            }
        }
        var merged: [Range<String.Index>] = []
        for range in found.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = merged.last, range.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else {
                merged.append(range)
            }
        }
        return merged
    }

    /// 最近の検索に足す。新しい順で、同じ語は1つにまとめる。
    static func remembering(_ query: String, in recent: [String]) -> [String] {
        let query = terms(query).joined(separator: " ")
        guard !query.isEmpty else { return recent }
        let others = recent.filter { $0.caseInsensitiveCompare(query) != .orderedSame }
        return Array(([query] + others).prefix(maxRecentSearches))
    }
}

import Foundation

/// 検索の1件。
public struct SearchResult: Identifiable, Hashable, Sendable {
    public var id: String { note.id }
    public let note: NoteSummary
    /// 本文の中で見つかった行（タイトルだけに見つかったときは nil）。
    public let snippet: String?

    public init(note: NoteSummary, snippet: String?) {
        self.note = note
        self.snippet = snippet
    }
}

/// 検索語の扱い。
enum SearchQuery {
    /// 空白（全角も）で区切る。
    static func terms(_ query: String) -> [String] {
        query.split(whereSeparator: { $0.isWhitespace }).map(String.init).filter { !$0.isEmpty }
    }

    /// FTS5 の式。各語を "…" で囲んで AND でつなぐ（記号をそのまま探せるように）。
    static func ftsExpression(_ terms: [String]) -> String {
        terms.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }.joined(separator: " AND ")
    }

    /// LIKE の型。% と _ と \ はそのまま探す。
    static func likePattern(_ term: String) -> String {
        let escaped = term
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
        return "%" + escaped + "%"
    }

    /// 本文の中で最初の語を含む行を、前後を詰めて返す。
    static func snippet(in body: String, terms: [String], maxLength: Int = 60) -> String? {
        guard let first = terms.first else { return nil }
        for line in body.split(separator: "\n") {
            guard let range = line.range(of: first, options: [.caseInsensitive, .widthInsensitive]) else { continue }
            let text = String(line)
            guard text.count > maxLength else { return text }
            let start = line.distance(from: line.startIndex, to: range.lowerBound)
            let from = max(0, start - maxLength / 3)
            let begin = text.index(text.startIndex, offsetBy: from)
            let end = text.index(begin, offsetBy: min(maxLength, text.distance(from: begin, to: text.endIndex)))
            return (from > 0 ? "…" : "") + String(text[begin..<end]) + (end < text.endIndex ? "…" : "")
        }
        return nil
    }
}

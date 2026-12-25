import Foundation

/// 本文に `@` で入れる日付（issue #51）。値はNotionが返した文字のまま持つ（書き戻すときに変えないため）。
public struct DateMention: Codable, Equatable, Hashable, Sendable {
    /// `2026-12-25` か `2026-12-25T09:00:00.000+09:00`
    public var start: String
    /// 期間の終わり。無ければ nil
    public var end: String?
    public var timeZone: String?

    enum CodingKeys: String, CodingKey {
        case start, end
        case timeZone = "time_zone"
    }

    public init(start: String, end: String? = nil, timeZone: String? = nil) {
        self.start = start
        self.end = end
        self.timeZone = timeZone
    }

    /// 時刻が付いているか。
    public var hasTime: Bool { start.contains("T") }

    // MARK: - 文字列の中での持ち方

    // 書いている文章は普通の文字列（String）で扱い、日付はその中の「1文字」として置く。
    // U+FFFC（文字の代わりに置く記号）に、値をタグ文字（U+E0020〜E007F。前の文字にくっつく見えない文字）で続けると、
    // Swiftでは全体で1文字（Character）になる。行を分ける・つなげる・カーソルの位置を数える処理が、そのまま使える。

    private static let base: Unicode.Scalar = "\u{FFFC}"
    private static let tagOffset: UInt32 = 0xE0000

    /// 文字列の中に置く1文字。
    public var token: String {
        var scalars = String.UnicodeScalarView()
        scalars.append(Self.base)
        for scalar in [start, end ?? "", timeZone ?? ""].joined(separator: "|").unicodeScalars {
            guard (0x20 ... 0x7E).contains(scalar.value), let tag = Unicode.Scalar(scalar.value + Self.tagOffset) else { continue }
            scalars.append(tag)
        }
        return String(scalars)
    }

    /// `token` で作った1文字を読む。ほかの文字なら nil。
    public init?(token: Character) {
        let scalars = token.unicodeScalars
        guard scalars.first == Self.base, scalars.count > 1 else { return nil }
        var value = String.UnicodeScalarView()
        for scalar in scalars.dropFirst() {
            guard (Self.tagOffset + 0x20 ... Self.tagOffset + 0x7E).contains(scalar.value),
                  let ascii = Unicode.Scalar(scalar.value - Self.tagOffset)
            else { return nil }
            value.append(ascii)
        }
        let parts = String(value).split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, !parts[0].isEmpty else { return nil }
        self.init(start: parts[0], end: parts[1].isEmpty ? nil : parts[1], timeZone: parts[2].isEmpty ? nil : parts[2])
    }

    public enum Segment: Equatable, Sendable {
        case text(String)
        case date(DateMention)
    }

    /// 文字列を、普通の文字と日付に分ける。
    public static func segments(of text: String) -> [Segment] {
        var result: [Segment] = []
        var current = ""
        for character in text {
            if let date = DateMention(token: character) {
                if !current.isEmpty { result.append(.text(current)) }
                current = ""
                result.append(.date(date))
            } else {
                current.append(character)
            }
        }
        if !current.isEmpty { result.append(.text(current)) }
        return result
    }

    /// 日付をNotionの `plain_text` と同じ書き方の文字にした文字列。
    public static func plainText(of text: String) -> String {
        segments(of: text).map { segment in
            switch segment {
            case let .text(text): text
            case let .date(date): date.notionPlainText
            }
        }.joined()
    }

    /// Notionの `plain_text` と同じ書き方。
    public var notionPlainText: String {
        end.map { "\(start) → \($0)" } ?? start
    }

    // MARK: - 送る形

    /// リッチテキストの1件として送る形。
    public var requestRichText: [String: Any] {
        var date: [String: Any] = ["start": Self.forRequest(start, timeZone: timeZone)]
        if let end { date["end"] = Self.forRequest(end, timeZone: timeZone) }
        if let timeZone { date["time_zone"] = timeZone }
        return ["type": "mention", "mention": ["type": "date", "date": date] as [String: Any]]
    }

    /// `time_zone` を付けて送るときは、日時に時差（`+09:00`）を付けられない。
    private static func forRequest(_ value: String, timeZone: String?) -> String {
        guard timeZone != nil, let t = value.firstIndex(of: "T"),
              let offset = value[t...].firstIndex(where: { "Z+-".contains($0) })
        else { return value }
        return String(value[..<offset])
    }
}

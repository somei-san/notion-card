import Foundation

/// Notionの色。文字色・背景色・選択肢の色に使われる。知らない値は `.default` にする。
public enum NotionColor: String, Codable, Sendable, CaseIterable {
    case `default`, gray, brown, orange, yellow, green, blue, purple, pink, red
    case grayBackground = "gray_background"
    case brownBackground = "brown_background"
    case orangeBackground = "orange_background"
    case yellowBackground = "yellow_background"
    case greenBackground = "green_background"
    case blueBackground = "blue_background"
    case purpleBackground = "purple_background"
    case pinkBackground = "pink_background"
    case redBackground = "red_background"

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = NotionColor(rawValue: raw) ?? .default
    }
}

public struct RichText: Decodable, Equatable, Sendable {
    public struct Annotations: Decodable, Equatable, Sendable {
        public let bold: Bool
        public let italic: Bool
        public let strikethrough: Bool
        public let underline: Bool
        public let code: Bool
        public let color: NotionColor
    }

    public struct Mention: Decodable, Equatable, Sendable {
        public let type: String
        public let date: DateMention?
    }

    public let type: String
    /// `@` で入れる部品（日付、人、ページなど）
    public let mention: Mention?
    public let plainText: String
    public let href: String?
    public let annotations: Annotations

    enum CodingKeys: String, CodingKey {
        case type, mention, href, annotations
        case plainText = "plain_text"
    }

    /// `@` で入れた日付なら、その値。
    public var date: DateMention? {
        type == "mention" ? mention?.date : nil
    }

    /// `@` で入れた人か。
    public var isUserMention: Bool {
        type == "mention" && mention?.type == "user"
    }
}

extension Array where Element == RichText {
    /// 装飾を落とした文字列。カードの冒頭や検索に使う。
    public var plainText: String {
        map(\.plainText).joined()
    }
    /// 日付だけ1文字の印（`DateMention.token`）にした文字列。書く画面とカードの冒頭に使う。
    public var textWithDates: String {
        map { $0.date?.token ?? $0.plainText }.joined()
    }
}

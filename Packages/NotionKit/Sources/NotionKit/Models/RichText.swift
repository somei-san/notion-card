import Foundation

/// Notionの色。文字色・背景色・選択肢の色に使われる。知らない値は `.default` にする。
public enum NotionColor: String, Decodable, Sendable, CaseIterable {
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

    public let type: String
    public let plainText: String
    public let href: String?
    public let annotations: Annotations

    enum CodingKeys: String, CodingKey {
        case type, href, annotations
        case plainText = "plain_text"
    }
}

extension Array where Element == RichText {
    /// 装飾を落とした文字列。カードの冒頭や検索に使う。
    public var plainText: String {
        map(\.plainText).joined()
    }
}

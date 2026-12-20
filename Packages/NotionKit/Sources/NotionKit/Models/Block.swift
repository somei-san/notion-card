import Foundation

/// ページ本文の1ブロック。
public struct Block: Decodable, Equatable, Sendable {
    public let id: String
    public let type: String
    public let hasChildren: Bool
    public let lastEditedTime: Date
    public let inTrash: Bool
    public let content: Content

    /// 仕様4.6の「最初に対応」するブロック。それ以外は `.unsupported`（グレーの枠で表示）。
    public enum Content: Equatable, Sendable {
        case paragraph(TextBlock)
        case heading1(TextBlock)
        case heading2(TextBlock)
        case heading3(TextBlock)
        case bulletedListItem(TextBlock)
        case numberedListItem(TextBlock)
        case toDo(ToDo)
        case quote(TextBlock)
        case code(Code)
        case divider
        case unsupported
    }

    public struct TextBlock: Decodable, Equatable, Sendable {
        public let richText: [RichText]
        public let color: NotionColor?

        enum CodingKeys: String, CodingKey {
            case color
            case richText = "rich_text"
        }
    }

    public struct ToDo: Decodable, Equatable, Sendable {
        public let richText: [RichText]
        public let checked: Bool
        public let color: NotionColor?

        enum CodingKeys: String, CodingKey {
            case checked, color
            case richText = "rich_text"
        }
    }

    public struct Code: Decodable, Equatable, Sendable {
        public let richText: [RichText]
        public let language: String?

        enum CodingKeys: String, CodingKey {
            case language
            case richText = "rich_text"
        }
    }

    private enum CodingKeys: String, CodingKey {
        case id, type, archived, paragraph, quote, code
        case hasChildren = "has_children"
        case lastEditedTime = "last_edited_time"
        case inTrash = "in_trash"
        case heading1 = "heading_1"
        case heading2 = "heading_2"
        case heading3 = "heading_3"
        case bulletedListItem = "bulleted_list_item"
        case numberedListItem = "numbered_list_item"
        case toDo = "to_do"
    }

    /// 1ブロック分のJSONから読む（端末に保存したJSONを読み直すときに使う）。
    public static func decode(json: Data) throws -> Block {
        try NotionJSON.decoder.decode(Block.self, from: json)
    }

    /// 子ブロックを取りにいくか。子ページや子DBの中身はこのページの本文ではないので取らない。
    public var shouldFetchChildren: Bool {
        hasChildren && !Self.typesWithoutOwnChildren.contains(type)
    }

    static let typesWithoutOwnChildren: Set<String> = ["child_page", "child_database", "synced_block", "link_to_page"]

    /// 装飾を落とした文字列。カードの冒頭や検索に使う。文字のないブロックは空。
    public var plainText: String {
        switch content {
        case let .paragraph(text), let .heading1(text), let .heading2(text), let .heading3(text),
             let .bulletedListItem(text), let .numberedListItem(text), let .quote(text):
            return text.richText.plainText
        case let .toDo(toDo):
            return toDo.richText.plainText
        case let .code(code):
            return code.richText.plainText
        case .divider, .unsupported:
            return ""
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        type = try c.decode(String.self, forKey: .type)
        hasChildren = try c.decodeIfPresent(Bool.self, forKey: .hasChildren) ?? false
        lastEditedTime = try c.decode(Date.self, forKey: .lastEditedTime)
        inTrash = try c.decodeIfPresent(Bool.self, forKey: .inTrash)
            ?? c.decodeIfPresent(Bool.self, forKey: .archived)
            ?? false

        switch type {
        case "paragraph": content = .paragraph(try c.decode(TextBlock.self, forKey: .paragraph))
        case "heading_1": content = .heading1(try c.decode(TextBlock.self, forKey: .heading1))
        case "heading_2": content = .heading2(try c.decode(TextBlock.self, forKey: .heading2))
        case "heading_3": content = .heading3(try c.decode(TextBlock.self, forKey: .heading3))
        case "bulleted_list_item": content = .bulletedListItem(try c.decode(TextBlock.self, forKey: .bulletedListItem))
        case "numbered_list_item": content = .numberedListItem(try c.decode(TextBlock.self, forKey: .numberedListItem))
        case "to_do": content = .toDo(try c.decode(ToDo.self, forKey: .toDo))
        case "quote": content = .quote(try c.decode(TextBlock.self, forKey: .quote))
        case "code": content = .code(try c.decode(Code.self, forKey: .code))
        case "divider": content = .divider
        default: content = .unsupported
        }
    }
}

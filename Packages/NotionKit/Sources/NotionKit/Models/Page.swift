import Foundation

/// DBの1ページ（アプリでは1枚のカード）。
public struct NotionPage: Decodable, Equatable, Sendable {
    public let id: String
    public let createdTime: Date
    public let lastEditedTime: Date
    public let url: String
    public let inTrash: Bool
    public let properties: [String: PropertyValue]

    enum CodingKeys: String, CodingKey {
        case id, url, archived, properties
        case createdTime = "created_time"
        case lastEditedTime = "last_edited_time"
        case inTrash = "in_trash"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        createdTime = try container.decode(Date.self, forKey: .createdTime)
        lastEditedTime = try container.decode(Date.self, forKey: .lastEditedTime)
        url = try container.decode(String.self, forKey: .url)
        // 2026-03-11 で archived は in_trash に置き換わった。古いバージョンでも読めるようにしておく。
        inTrash = try container.decodeIfPresent(Bool.self, forKey: .inTrash)
            ?? container.decodeIfPresent(Bool.self, forKey: .archived)
            ?? false
        properties = try container.decode([String: PropertyValue].self, forKey: .properties)
    }

    /// タイトル型のプロパティの文字列。
    public var title: String {
        properties.values.first { $0.type == "title" }?.title?.plainText ?? ""
    }

    /// マルチセレクト型の値を、項目のIDごとに。端末に保存して、絞り込みに使う項目を変えても同期し直さずに済むようにする。
    public var multiSelectsByPropertyID: [String: [SelectOption]] {
        var result: [String: [SelectOption]] = [:]
        for value in properties.values where value.type == "multi_select" {
            result[value.id] = value.multiSelect ?? []
        }
        return result
    }

    /// 指定した項目（名前）のマルチセレクトの値。
    public func multiSelect(named name: String) -> [SelectOption] {
        properties[name]?.multiSelect ?? []
    }
}

/// ページのプロパティの値。今使う型だけ読み、他は `type` だけ持つ。
public struct PropertyValue: Decodable, Equatable, Sendable {
    public let id: String
    public let type: String
    public let title: [RichText]?
    public let multiSelect: [SelectOption]?

    enum CodingKeys: String, CodingKey {
        case id, type, title
        case multiSelect = "multi_select"
    }
}

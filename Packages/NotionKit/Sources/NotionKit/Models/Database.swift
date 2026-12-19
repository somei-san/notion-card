import Foundation

/// データソースの入れ物（API 2025-09-03 以降の「データベース」）。
/// Notionの画面でいうDBは、ふつうデータソースを1つだけ持つ。
public struct NotionDatabase: Decodable, Equatable, Sendable {
    public struct DataSourceRef: Decodable, Equatable, Sendable {
        public let id: String
        public let name: String
    }

    public let id: String
    public let title: [RichText]
    public let dataSources: [DataSourceRef]
    public let url: String?

    enum CodingKeys: String, CodingKey {
        case id, title, url
        case dataSources = "data_sources"
    }
}

/// DBの中身（ページの集まり）とそのスキーマ。
public struct DataSource: Decodable, Equatable, Sendable {
    public let id: String
    public let title: [RichText]
    public let properties: [String: PropertySchema]
    public let url: String?

    /// マルチセレクト型の項目（「絞り込みに使う項目」の候補）。名前順。
    public var multiSelectProperties: [PropertySchema] {
        properties.values
            .filter { $0.type == "multi_select" }
            .sorted { $0.name < $1.name }
    }
}

public struct PropertySchema: Decodable, Equatable, Sendable {
    public struct Options: Decodable, Equatable, Sendable {
        public let options: [SelectOption]
    }

    public let id: String
    public let name: String
    public let type: String
    public let multiSelect: Options?

    enum CodingKeys: String, CodingKey {
        case id, name, type
        case multiSelect = "multi_select"
    }
}

public struct SelectOption: Decodable, Equatable, Hashable, Sendable {
    public let id: String?
    public let name: String
    public let color: NotionColor
}

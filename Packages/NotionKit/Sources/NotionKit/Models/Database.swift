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
    /// 親（データソースを入れているDB）。
    public struct Parent: Decodable, Equatable, Sendable {
        public let type: String
        public let databaseId: String?

        enum CodingKeys: String, CodingKey {
            case type
            case databaseId = "database_id"
        }
    }

    public let id: String
    public let title: [RichText]
    public let properties: [String: PropertySchema]
    public let url: String?
    public let parent: Parent?
    public let icon: Icon?

    /// Notionで付けたアイコン。
    public struct Icon: Decodable, Equatable, Sendable {
        public let type: String
        /// 絵文字のときだけ。画像などのアイコンでは nil。
        public let emoji: String?
    }

    /// Notionで開くURL。DBのページ（`https://www.notion.so/<DBのID>`）を優先する。
    public var notionURL: URL? {
        if let databaseId = parent?.databaseId {
            return URL(string: "https://www.notion.so/\(databaseId.replacingOccurrences(of: "-", with: ""))")
        }
        return url.flatMap(URL.init(string:))
    }

    /// マルチセレクト型の項目（「絞り込みに使う項目」の候補）。名前順。
    public var multiSelectProperties: [PropertySchema] {
        properties.values
            .filter { $0.type == "multi_select" }
            .sorted { $0.name < $1.name }
    }
}

public struct PropertySchema: Codable, Equatable, Sendable {
    public struct Options: Codable, Equatable, Sendable {
        public let options: [SelectOption]

        public init(options: [SelectOption]) {
            self.options = options
        }
    }

    public let id: String
    public let name: String
    public let type: String
    public let multiSelect: Options?

    public init(id: String, name: String, type: String, multiSelect: Options?) {
        self.id = id
        self.name = name
        self.type = type
        self.multiSelect = multiSelect
    }

    enum CodingKeys: String, CodingKey {
        case id, name, type
        case multiSelect = "multi_select"
    }
}

public struct SelectOption: Codable, Equatable, Hashable, Sendable {
    public let id: String?
    public let name: String
    public let color: NotionColor

    public init(id: String?, name: String, color: NotionColor) {
        self.id = id
        self.name = name
        self.color = color
    }
}

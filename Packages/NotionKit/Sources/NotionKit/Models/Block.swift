import Foundation

/// ページ本文の1ブロック。
public struct Block: Decodable, Equatable, Sendable {
    public let id: String
    public let type: String
    public let hasChildren: Bool
    public let lastEditedTime: Date
    public let inTrash: Bool
    public let content: Content

    /// 仕様4.6の「最初に対応」するブロックと、M8で足したブロック。それ以外は `.unsupported`（グレーの枠で表示）。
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
        // M8
        case toggle(TextBlock)
        case callout(Callout)
        case table(Table)
        case tableRow(TableRow)
        case image(Image)
        /// 段組み。列は子ブロック（`column`）、列の中身はその子ブロックとして入っている（issue #44）。
        case columnList
        case column
        case unsupported
    }

    public struct TextBlock: Decodable, Equatable, Sendable {
        public let richText: [RichText]
        public let color: NotionColor?
        /// 見出しのトグル（見出しの下に子ブロックをしまえる）。見出し以外は false。
        public let isToggleable: Bool

        enum CodingKeys: String, CodingKey {
            case color
            case richText = "rich_text"
            case isToggleable = "is_toggleable"
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            richText = try c.decode([RichText].self, forKey: .richText)
            color = try c.decodeIfPresent(NotionColor.self, forKey: .color)
            isToggleable = try c.decodeIfPresent(Bool.self, forKey: .isToggleable) ?? false
        }
    }

    /// コールアウト：アイコン（絵文字）と背景色つきの囲み。
    public struct Callout: Decodable, Equatable, Sendable {
        public let richText: [RichText]
        public let color: NotionColor?
        /// 絵文字のアイコン。画像のアイコンや無いときは nil。
        public let emoji: String?

        enum CodingKeys: String, CodingKey {
            case color, icon
            case richText = "rich_text"
        }

        private struct Icon: Decodable {
            let type: String
            let emoji: String?
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            richText = try c.decodeIfPresent([RichText].self, forKey: .richText) ?? []
            color = try c.decodeIfPresent(NotionColor.self, forKey: .color)
            let icon = try? c.decodeIfPresent(Icon.self, forKey: .icon)
            emoji = icon?.type == "emoji" ? icon?.emoji : nil
        }
    }

    /// 表。行は子ブロック（`table_row`）として入っている。
    public struct Table: Decodable, Equatable, Sendable {
        public let width: Int
        public let hasColumnHeader: Bool
        public let hasRowHeader: Bool

        enum CodingKeys: String, CodingKey {
            case width = "table_width"
            case hasColumnHeader = "has_column_header"
            case hasRowHeader = "has_row_header"
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            width = try c.decodeIfPresent(Int.self, forKey: .width) ?? 0
            hasColumnHeader = try c.decodeIfPresent(Bool.self, forKey: .hasColumnHeader) ?? false
            hasRowHeader = try c.decodeIfPresent(Bool.self, forKey: .hasRowHeader) ?? false
        }
    }

    /// 表の1行。セルごとのリッチテキスト。
    public struct TableRow: Decodable, Equatable, Sendable {
        public let cells: [[RichText]]
    }

    /// 画像。Notionに上げた画像（`file`）のURLは約1時間で切れるので、表示する側で取り直す。
    public struct Image: Decodable, Equatable, Sendable {
        public enum Source: Equatable, Sendable {
            /// Notionに上げた画像。`expiry` を過ぎたら使えない。
            case file(URL, expiry: Date?)
            /// 外部のURL。期限は無い。
            case external(URL)
            /// URLが読めなかった
            case none
        }

        public let source: Source
        public let caption: [RichText]

        enum CodingKeys: String, CodingKey {
            case type, file, external, caption
        }

        private struct FileObject: Decodable {
            let url: String
            let expiryTime: Date?

            enum CodingKeys: String, CodingKey {
                case url
                case expiryTime = "expiry_time"
            }
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            caption = (try? c.decodeIfPresent([RichText].self, forKey: .caption)) ?? []
            let type = try c.decodeIfPresent(String.self, forKey: .type)
            switch type {
            case "file":
                if let file = try? c.decode(FileObject.self, forKey: .file), let url = URL(string: file.url) {
                    source = .file(url, expiry: file.expiryTime)
                } else {
                    source = .none
                }
            case "external":
                if let file = try? c.decode(FileObject.self, forKey: .external), let url = URL(string: file.url) {
                    source = .external(url)
                } else {
                    source = .none
                }
            default:
                source = .none
            }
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
        public let caption: [RichText]?

        enum CodingKeys: String, CodingKey {
            case language, caption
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
        case toggle, callout, table, image
        case tableRow = "table_row"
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
    public var plainText: String { text(\.plainText) }

    /// `plainText` と同じで、日付だけ1文字の印（`DateMention.token`）にしたもの。
    public var textWithDates: String { text(\.textWithDates) }

    private func text(_ render: ([RichText]) -> String) -> String {
        switch content {
        case let .paragraph(text), let .heading1(text), let .heading2(text), let .heading3(text),
             let .bulletedListItem(text), let .numberedListItem(text), let .quote(text):
            return render(text.richText)
        case let .toDo(toDo):
            return render(toDo.richText)
        case let .code(code):
            return render(code.richText)
        case let .toggle(text):
            return render(text.richText)
        case let .callout(callout):
            return render(callout.richText)
        case let .tableRow(row):
            return row.cells.map(render).joined(separator: " ")
        case let .image(image):
            return render(image.caption)
        case .divider, .table, .columnList, .column, .unsupported:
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
        // M8で足した種類。形が思っていたのと違っても、ブロックごと落とさずグレーの枠にする
        case "toggle": content = (try? c.decode(TextBlock.self, forKey: .toggle)).map(Content.toggle) ?? .unsupported
        case "callout": content = (try? c.decode(Callout.self, forKey: .callout)).map(Content.callout) ?? .unsupported
        case "table": content = (try? c.decode(Table.self, forKey: .table)).map(Content.table) ?? .unsupported
        case "table_row": content = (try? c.decode(TableRow.self, forKey: .tableRow)).map(Content.tableRow) ?? .unsupported
        case "image": content = (try? c.decode(Image.self, forKey: .image)).map(Content.image) ?? .unsupported
        case "column_list": content = .columnList
        case "column": content = .column
        default: content = .unsupported
        }
    }
}

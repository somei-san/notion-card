import Foundation
import NotionKit

/// アプリで書けるブロック1つ分の中身（docs/editing.md 2.2）。
///
/// 書けるのは、段落・見出し1〜3・箇条書き・番号付きリスト・ToDo・引用・コールアウト・コード。
/// 文字の装飾（太字、リンクなど。issue #18）と `@` で入れた日付（issue #51）は残したまま書ける。
/// 人やページへのメンション、数式を含むブロックは `init?(_:)` が nil を返す（読むだけ）。
public struct EditableBlock: Codable, Equatable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case paragraph
        case heading1 = "heading_1"
        case heading2 = "heading_2"
        case heading3 = "heading_3"
        case bulletedListItem = "bulleted_list_item"
        case numberedListItem = "numbered_list_item"
        case toDo = "to_do"
        case quote
        case callout
        case code

        /// 枠の中に何行も書けるもの。改行しても、同じブロックの中で続く（docs/editing.md 2.15）
        public var isBox: Bool { self == .callout || self == .code }
    }

    public var kind: Kind
    /// 行の文字。日付は1文字の印（`DateMention.token`）で入っている。
    public private(set) var text: String
    /// ToDoのチェック。ToDo以外では常に false。
    public var checked: Bool
    /// 文字の装飾。先頭からの範囲の並びで、長さの合計は `text` の文字数。装飾が無ければ空。
    public internal(set) var runs: [StyleRun]
    /// 枠の見た目。コールアウトとコードのほかでは空。
    public private(set) var box: Box

    /// コールアウトの絵文字と色、コードの言語。
    public struct Box: Codable, Equatable, Hashable, Sendable {
        /// コールアウトの絵文字。画像のアイコンや、アイコンが無いときは nil（Notionの値をそのまま残す）
        public var emoji: String?
        /// コールアウトの色
        public var color: NotionColor?
        /// コードの言語。アプリでは変えない
        public var language: String?

        public init(emoji: String? = nil, color: NotionColor? = nil, language: String? = nil) {
            self.emoji = emoji
            self.color = color
            self.language = language
        }

        /// アプリで新しく作るときの見た目（Notionで作ったときと同じ）
        static func new(_ kind: Kind) -> Box {
            switch kind {
            case .callout: Box(emoji: "💡", color: .grayBackground)
            case .code: Box(language: "plain text")
            default: Box()
            }
        }
    }

    public init(kind: Kind, text: String, checked: Bool = false) {
        self.init(kind: kind, text: text, checked: checked, runs: [])
    }

    /// - Parameter box: nil なら、新しく作るときの見た目にする
    init(kind: Kind, text: String, checked: Bool, runs: [StyleRun], box: Box? = nil) {
        self.kind = kind
        self.text = text
        self.checked = kind == .toDo ? checked : false
        self.runs = runs
        self.box = box ?? .new(kind)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // 前の版が送信待ちに積んだものには `runs` が無い
        self.init(
            kind: try c.decode(Kind.self, forKey: .kind),
            text: try c.decode(String.self, forKey: .text),
            checked: try c.decode(Bool.self, forKey: .checked),
            runs: try c.decodeIfPresent([StyleRun].self, forKey: .runs) ?? [],
            box: try c.decodeIfPresent(Box.self, forKey: .box)
        )
    }

    /// 端末に保存したブロックから作る。アプリで書けないブロックなら nil。
    public init?(_ block: Block) {
        let kind: Kind
        let richText: [RichText]
        var checked = false
        var box = Box()
        switch block.content {
        case let .paragraph(text): kind = .paragraph; richText = text.richText
        case let .heading1(text) where !text.isToggleable: kind = .heading1; richText = text.richText
        case let .heading2(text) where !text.isToggleable: kind = .heading2; richText = text.richText
        case let .heading3(text) where !text.isToggleable: kind = .heading3; richText = text.richText
        case let .bulletedListItem(text): kind = .bulletedListItem; richText = text.richText
        case let .numberedListItem(text): kind = .numberedListItem; richText = text.richText
        case let .quote(text): kind = .quote; richText = text.richText
        case let .toDo(toDo): kind = .toDo; richText = toDo.richText; checked = toDo.checked
        case let .callout(callout):
            kind = .callout; richText = callout.richText
            box = Box(emoji: callout.emoji, color: callout.color)
        // 説明の付いたコードは、種類を変えたり消したりすると、画面に出していない説明まで消えるので書けない
        case let .code(code) where code.caption?.isEmpty != false:
            kind = .code; richText = code.richText
            box = Box(language: code.language)
        default: return nil
        }
        var styles: [TextStyle] = []
        for piece in richText {
            guard piece.type == "text" || piece.date != nil, let style = TextStyle(piece) else { return nil }
            styles += Array(repeating: style, count: piece.date == nil ? piece.plainText.count : 1)
        }
        let text = richText.textWithDates
        // 絵文字などが装飾の境目でつながって文字数が変わると、範囲がずれる
        // Notionが1度に受け取るリッチテキストは100個まで
        guard richText.count <= 100, styles.count == text.count || styles.allSatisfy(\.isPlain) else { return nil }
        self.init(kind: kind, text: text, checked: checked, runs: StyledText.runs(styles), box: box)
    }

    /// 枠の見た目を変えたもの。文字は変わらない。
    public func with(box: Box) -> EditableBlock {
        EditableBlock(kind: kind, text: text, checked: checked, runs: runs, box: box)
    }

    /// 絵文字の見た目を指定する印（U+FE0F）は、付いたり付かなかったりするので外して比べる。
    var withCanonicalEmoji: EditableBlock {
        var block = self
        block.box.emoji = box.emoji?.replacingOccurrences(of: "\u{FE0F}", with: "")
        return block
    }

    /// 日付をNotionの `plain_text` と同じ書き方にした文字。
    public var plainText: String { DateMention.plainText(of: text) }

    // MARK: - Notionへ送る形

    /// Notionのリッチテキストは1つ2,000文字まで。長い段落は分けて1つのブロックの中に並べる。
    static let maxTextLength = 2000

    static func chunks(_ text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        var result: [String] = []
        var current = ""
        var length = 0
        for character in text {
            let size = String(character).utf16.count
            if length + size > maxTextLength {
                result.append(current)
                current = ""
                length = 0
            }
            current.append(character)
            length += size
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    /// 送るときのリッチテキスト。
    var requestRichText: [[String: Any]] {
        pieces().flatMap { segment, style -> [[String: Any]] in
            var items: [[String: Any]]
            switch segment {
            case let .text(text):
                items = Self.chunks(text).map { chunk in
                    var content: [String: Any] = ["content": chunk]
                    if let link = style.link { content["link"] = ["url": link] }
                    return ["type": "text", "text": content]
                }
            case let .date(date):
                items = [date.requestRichText]
            }
            if !style.isPlain {
                for index in items.indices { items[index]["annotations"] = style.annotations }
            }
            return items
        }
    }

    /// 枠の見た目を送る形（端末に保存する形も同じ）。分からない値は入れない。
    private var boxContent: [String: Any] {
        var content: [String: Any] = [:]
        if kind == .callout {
            if let emoji = box.emoji { content["icon"] = ["type": "emoji", "emoji": emoji] }
            if let color = box.color { content["color"] = color.rawValue }
        }
        if kind == .code, let language = box.language { content["language"] = language }
        return content
    }

    /// 種類名の下に入る中身（`rich_text` と、ToDoなら `checked`、コールアウトなら絵文字と色、コードなら言語）。
    var requestContent: [String: Any] {
        var content: [String: Any] = ["rich_text": requestRichText]
        if kind == .toDo { content["checked"] = checked }
        content.merge(boxContent) { $1 }
        return content
    }

    /// `PATCH /v1/blocks/{id}` の本文（同じ種類のまま書き換えるとき）。色などほかの値は送らないので残る。
    public var updateBody: [String: Any] {
        [kind.rawValue: requestContent]
    }

    /// 子ブロックとして足すときの1件。
    public var newBlockBody: [String: Any] {
        ["object": "block", "type": kind.rawValue, kind.rawValue: requestContent]
    }

    // MARK: - 端末に保存する形

    /// Notionが返すのと同じ形のリッチテキスト（端末の表示用）。
    var storedRichText: [[String: Any]] {
        pieces().flatMap { segment, style -> [[String: Any]] in
            switch segment {
            case let .text(text):
                return Self.chunks(text).map { chunk in
                    [
                        "type": "text",
                        "text": [
                            "content": chunk, "link": style.link.map { ["url": $0] } as Any? ?? NSNull(),
                        ] as [String: Any],
                        "plain_text": chunk,
                        "href": style.link as Any? ?? NSNull(),
                        "annotations": style.annotations,
                    ]
                }
            case let .date(date):
                let value: [String: Any] = [
                    "start": date.start,
                    "end": date.end as Any? ?? NSNull(),
                    "time_zone": date.timeZone as Any? ?? NSNull(),
                ]
                return [[
                    "type": "mention",
                    "mention": ["type": "date", "date": value] as [String: Any],
                    "plain_text": date.notionPlainText,
                    "href": NSNull(),
                    "annotations": style.annotations,
                ]]
            }
        }
    }

    /// 新しく作るブロックの、端末に保存するJSON（Notionから返るブロックと同じ形）。
    func storedJSON(id: String, editedAt: Date) throws -> Data {
        var content: [String: Any] = ["rich_text": storedRichText, "color": "default"]
        if kind == .toDo { content["checked"] = checked }
        content.merge(boxContent) { $1 }
        let object: [String: Any] = [
            "object": "block",
            "id": id,
            "type": kind.rawValue,
            "has_children": false,
            "created_time": Self.timestamp(editedAt),
            "last_edited_time": Self.timestamp(editedAt),
            "in_trash": false,
            kind.rawValue: content,
        ]
        return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    /// 端末にあるブロックのJSONを、この中身に書き換える。
    /// 種類が同じなら色や子の有無などはそのまま残し、文字とチェックだけ変える。
    func applied(to json: Data, editedAt: Date) throws -> Data {
        guard var object = try JSONSerialization.jsonObject(with: json) as? [String: Any],
              let id = object["id"] as? String
        else { return try storedJSON(id: UUID().uuidString, editedAt: editedAt) }
        let oldType = object["type"] as? String
        var content = (oldType == kind.rawValue ? object[kind.rawValue] as? [String: Any] : nil) ?? ["color": "default"]
        content["rich_text"] = storedRichText
        if kind == .toDo { content["checked"] = checked } else { content.removeValue(forKey: "checked") }
        content.merge(boxContent) { $1 }
        if let oldType, oldType != kind.rawValue { object.removeValue(forKey: oldType) }
        object["id"] = id
        object["type"] = kind.rawValue
        object[kind.rawValue] = content
        object["last_edited_time"] = Self.timestamp(editedAt)
        return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    static func timestamp(_ date: Date) -> String {
        date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }
}

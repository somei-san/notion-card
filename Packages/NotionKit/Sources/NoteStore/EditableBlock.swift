import Foundation
import NotionKit

/// アプリで書けるブロック1つ分の中身（docs/editing.md 2.2）。
///
/// 書けるのは、段落・見出し1〜3・箇条書き・番号付きリスト・ToDo・引用で、
/// 文字に装飾（太字、斜体、リンク、文字色、インラインコードなど）が無いものだけ。`@` で入れた日付は書ける（issue #51）。
/// 装飾があるブロックは `init?(_:)` が nil を返す（今は読むだけ。issue #18）。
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
    }

    public var kind: Kind
    /// 行の文字。日付は1文字の印（`DateMention.token`）で入っている。
    public var text: String
    /// ToDoのチェック。ToDo以外では常に false。
    public var checked: Bool

    public init(kind: Kind, text: String, checked: Bool = false) {
        self.kind = kind
        self.text = text
        self.checked = kind == .toDo ? checked : false
    }

    /// 端末に保存したブロックから作る。アプリで書けないブロックなら nil。
    public init?(_ block: Block) {
        let kind: Kind
        let richText: [RichText]
        var checked = false
        switch block.content {
        case let .paragraph(text): kind = .paragraph; richText = text.richText
        case let .heading1(text) where !text.isToggleable: kind = .heading1; richText = text.richText
        case let .heading2(text) where !text.isToggleable: kind = .heading2; richText = text.richText
        case let .heading3(text) where !text.isToggleable: kind = .heading3; richText = text.richText
        case let .bulletedListItem(text): kind = .bulletedListItem; richText = text.richText
        case let .numberedListItem(text): kind = .numberedListItem; richText = text.richText
        case let .quote(text): kind = .quote; richText = text.richText
        case let .toDo(toDo): kind = .toDo; richText = toDo.richText; checked = toDo.checked
        default: return nil
        }
        guard richText.allSatisfy(Self.isPlain) else { return nil }
        self.init(kind: kind, text: richText.textWithDates, checked: checked)
    }

    /// 日付をNotionの `plain_text` と同じ書き方にした文字。
    public var plainText: String { DateMention.plainText(of: text) }

    /// 装飾の無い、ただの文字か日付か。日付のほかのメンションや数式は、アプリでは書き戻せないので除く。
    static func isPlain(_ text: RichText) -> Bool {
        let a = text.annotations
        return (text.type == "text" || text.date != nil) && text.href == nil
            && !a.bold && !a.italic && !a.strikethrough && !a.underline && !a.code && a.color == .default
    }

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
        DateMention.segments(of: text).flatMap { segment -> [[String: Any]] in
            switch segment {
            case let .text(text): Self.chunks(text).map { ["type": "text", "text": ["content": $0]] }
            case let .date(date): [date.requestRichText]
            }
        }
    }

    /// 種類名の下に入る中身（`rich_text` と、ToDoなら `checked`）。
    var requestContent: [String: Any] {
        var content: [String: Any] = ["rich_text": requestRichText]
        if kind == .toDo { content["checked"] = checked }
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
        let annotations: [String: Any] = [
            "bold": false, "italic": false, "strikethrough": false,
            "underline": false, "code": false, "color": "default",
        ]
        return DateMention.segments(of: text).flatMap { segment -> [[String: Any]] in
            switch segment {
            case let .text(text):
                return Self.chunks(text).map { chunk in
                    [
                        "type": "text",
                        "text": ["content": chunk, "link": NSNull()] as [String: Any],
                        "plain_text": chunk,
                        "href": NSNull(),
                        "annotations": annotations,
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
                    "annotations": annotations,
                ]]
            }
        }
    }

    /// 新しく作るブロックの、端末に保存するJSON（Notionから返るブロックと同じ形）。
    func storedJSON(id: String, editedAt: Date) throws -> Data {
        var content: [String: Any] = ["rich_text": storedRichText, "color": "default"]
        if kind == .toDo { content["checked"] = checked }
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

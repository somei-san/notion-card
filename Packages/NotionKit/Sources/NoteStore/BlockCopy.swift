import Foundation
import NotionKit

/// ブロックを子ブロックごと写すための中身（並び替え：issue #58）。
///
/// NotionのAPIには既にあるブロックを動かす機能が無いので、同じ中身のブロックを新しい場所に足して、元を消す。
/// Notionが返したJSONから組み立てるので、日付・メンション・太字・リンク・色も写せる。
/// 写すと中身が落ちるもの（画像、APIで書けないメンションなど）があれば作らない（nil）。
struct BlockCopy: Sendable {
    /// Notionが返したブロックと、その子ブロック。
    struct Tree: Sendable {
        var raw: RawBlock
        var children: [Tree] = []
    }

    /// 1回のリクエストで足せる字下げは2段まで。
    static let maxDepth = 2
    /// 1つの配列に入れられる数（子ブロック、リッチテキスト）。
    static let maxItems = 100

    /// 写せる種類と、写す項目。
    private static let fields: [String: [String]] = [
        "paragraph": ["rich_text", "color"],
        "heading_1": ["rich_text", "color", "is_toggleable"],
        "heading_2": ["rich_text", "color", "is_toggleable"],
        "heading_3": ["rich_text", "color", "is_toggleable"],
        "bulleted_list_item": ["rich_text", "color"],
        "numbered_list_item": ["rich_text", "color", "list_start_index", "list_format"],
        "to_do": ["rich_text", "color", "checked"],
        "quote": ["rich_text", "color"],
        "toggle": ["rich_text", "color"],
        "code": ["rich_text", "caption", "language"],
        "divider": [],
    ]

    /// `PATCH /v1/blocks/{id}/children` に入れる1件（JSON）。中身が同じかを比べるのにも使う。
    let json: Data

    init?(_ tree: Tree) {
        guard let body = Self.body(tree, depth: 0),
              let json = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        else { return nil }
        self.json = json
    }

    var requestBody: [String: Any] {
        (try? JSONSerialization.jsonObject(with: json)) as? [String: Any] ?? [:]
    }

    /// ToDoのチェックだけを除いて、中身が同じか。
    func differsOnlyInCheck(from other: Data) -> Bool {
        func unchecked(_ data: Data) -> NSDictionary? {
            guard var body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  var toDo = body["to_do"] as? [String: Any]
            else { return nil }
            toDo["checked"] = false
            body["to_do"] = toDo
            return body as NSDictionary
        }
        guard let mine = unchecked(json), let theirs = unchecked(other) else { return false }
        return mine == theirs
    }

    private static func body(_ tree: Tree, depth: Int) -> [String: Any]? {
        guard let object = try? JSONSerialization.jsonObject(with: tree.raw.json) as? [String: Any],
              let type = object["type"] as? String, let fields = fields[type]
        else { return nil }
        let source = object[type] as? [String: Any] ?? [:]
        var content: [String: Any] = [:]
        for field in fields {
            guard let value = source[field], !(value is NSNull) else { continue }
            if field == "rich_text" || field == "caption" {
                guard let items = value as? [[String: Any]], items.count <= maxItems else { return nil }
                let copied = items.compactMap(richText)
                guard copied.count == items.count else { return nil }
                content[field] = copied
            } else {
                content[field] = value
            }
        }
        if !tree.children.isEmpty {
            guard depth < maxDepth, tree.children.count <= maxItems else { return nil }
            let children = tree.children.compactMap { body($0, depth: depth + 1) }
            guard children.count == tree.children.count else { return nil }
            content["children"] = children
        } else if tree.raw.block.hasChildren {
            // 子ブロックがあるのに中身が無い（子を取れない種類）
            return nil
        }
        return ["object": "block", "type": type, type: content]
    }

    /// リッチテキスト1つを、送れる形にする。送れないものは nil。
    private static func richText(_ item: [String: Any]) -> [String: Any]? {
        guard let type = item["type"] as? String, let value = item[type] as? [String: Any] else { return nil }
        var result: [String: Any] = ["type": type]
        switch type {
        case "text":
            var text: [String: Any] = ["content": value["content"] as? String ?? ""]
            if let link = value["link"] as? [String: Any], let url = link["url"] { text["link"] = ["url": url] }
            result["text"] = text
        case "equation":
            result["equation"] = ["expression": value["expression"] as? String ?? ""]
        case "mention":
            guard let kind = value["type"] as? String, let target = value[kind] as? [String: Any] else { return nil }
            switch kind {
            case "date":
                result["mention"] = ["type": kind, kind: target.filter { !($0.value is NSNull) }]
            case "user", "page", "database":
                guard let id = target["id"] as? String else { return nil }
                result["mention"] = ["type": kind, kind: ["id": id]]
            default:
                return nil
            }
        default:
            return nil
        }
        if let annotations = item["annotations"] { result["annotations"] = annotations }
        return result
    }
}

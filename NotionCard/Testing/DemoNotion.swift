#if DEBUG
import Foundation
import NotionKit
import UIKit

/// 画面のテスト用の、端末の中だけで動く小さなNotion。
///
/// 中身は1つのJSONファイルに置く。アプリを起動し直しても残り、テストの側からも
/// 「Notionに届いたか」を読んだり、「Notion側で書き換えた」ことにしたりできる。
final class DemoNotion: HTTPTransport, @unchecked Sendable {
    typealias JSON = [String: Any]
    static let token = "demo-token"

    private let url: URL
    private let isOffline: Bool
    private let lock = NSLock()
    private var state: JSON

    init(url: URL, isOffline: Bool) {
        self.url = url
        self.isOffline = isOffline
        if let data = try? Data(contentsOf: url), let saved = try? JSONSerialization.jsonObject(with: data) as? JSON {
            state = saved
        } else {
            state = DemoData.initialState
            save()
        }
    }

    func dataSources() -> [DataSource] {
        list("data_sources").compactMap { json in
            (try? JSONSerialization.data(withJSONObject: json)).flatMap { try? JSONDecoder().decode(DataSource.self, from: $0) }
        }
    }

    // MARK: - 状態

    private func save() {
        guard let data = try? JSONSerialization.data(withJSONObject: state, options: [.sortedKeys, .prettyPrinted]) else { return }
        try? data.write(to: url, options: .atomic)
    }

    private func list(_ key: String) -> [JSON] { state[key] as? [JSON] ?? [] }

    private var children: [String: [JSON]] {
        get { state["children"] as? [String: [JSON]] ?? [:] }
        set { state["children"] = newValue }
    }

    private func newID(_ prefix: String) -> String {
        let number = (state["next_id"] as? Int ?? 0) + 1
        state["next_id"] = number
        return "\(prefix)-\(number)"
    }

    private static func now() -> String {
        Date().ISO8601Format(.init(includingFractionalSeconds: true))
    }

    // MARK: - 通信

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        if isOffline { throw URLError(.notConnectedToInternet) }
        guard let url = request.url else { throw URLError(.badURL) }
        guard url.host == NotionClient.defaultBaseURL.host else {
            return (DemoData.imagePNG(), Self.response(url, 200))
        }
        var (status, body): (Int, JSON) = (401, ["object": "error", "status": 401, "code": "unauthorized", "message": ""])
        if request.value(forHTTPHeaderField: "Authorization") == "Bearer \(Self.token)" {
            let input = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? JSON } ?? [:]
            let path = url.path.split(separator: "/").dropFirst().map(String.init)
            if let found = lock.withLock({ answer(request.httpMethod ?? "GET", path, input) }) {
                (status, body) = (200, found)
            } else {
                (status, body) = (404, ["object": "error", "status": 404, "code": "object_not_found", "message": url.path])
            }
        }
        return (try JSONSerialization.data(withJSONObject: body), Self.response(url, status))
    }

    private static func response(_ url: URL, _ status: Int) -> HTTPURLResponse {
        HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
    }

    private static func page(_ results: [JSON]) -> JSON {
        ["object": "list", "results": results, "next_cursor": NSNull(), "has_more": false]
    }

    /// 無いものなら nil（404）。
    private func answer(_ method: String, _ path: [String], _ input: JSON) -> JSON? {
        let id = path.count > 1 ? path[1] : ""
        switch (method, path.first, path.count > 2 ? path[2] : nil) {
        case ("GET", "users", nil):
            return ["object": "user", "id": "demo-bot", "type": "bot", "name": "見本"]
        case ("POST", "search", nil):
            return Self.page(list("data_sources"))
        case ("GET", "views", nil):
            return id.isEmpty ? Self.page([]) : nil
        case ("GET", "data_sources", nil):
            return list("data_sources").first { $0["id"] as? String == id }
        case ("PATCH", "data_sources", nil):
            return updateDataSource(id, input)
        case ("POST", "data_sources", "query"):
            return query(id, input)
        case ("POST", "pages", nil):
            return createPage(input)
        case ("POST", "file_uploads", _):
            return ["object": "file_upload", "id": path.count > 1 ? id : newID("upload"), "status": "uploaded"]
        case ("GET", "pages", nil):
            return list("pages").first { $0["id"] as? String == id }
        case ("PATCH", "pages", nil):
            return updatePage(id, input)
        case ("GET", "blocks", "children"):
            return Self.page((children[id] ?? []).map(markingChildren))
        case ("PATCH", "blocks", "children"):
            return appendBlocks(to: id, input)
        case ("GET", "blocks", nil):
            return changeBlock(id) { $0 }.map(markingChildren)
        case ("PATCH", "blocks", nil) where input["in_trash"] as? Bool == false:
            return restoreBlock(id)
        case ("PATCH", "blocks", nil):
            return changeBlock(id) { Self.merging(input, into: $0) }.map(markingChildren)
        case ("DELETE", "blocks", nil):
            return changeBlock(id, removes: true) { $0.merging(["in_trash": true]) { $1 } }
        default:
            return nil
        }
    }

    // MARK: - データソースとページ

    private func updateDataSource(_ id: String, _ input: JSON) -> JSON? {
        var sources = list("data_sources")
        guard let index = sources.firstIndex(where: { $0["id"] as? String == id }) else { return nil }
        var properties = sources[index]["properties"] as? JSON ?? [:]
        for (propertyID, change) in input["properties"] as? JSON ?? [:] {
            guard let (name, schema) = Self.property(propertyID, in: properties),
                  let kept = ((change as? JSON)?["multi_select"] as? JSON)?["options"] as? [JSON]
            else { continue }
            // 送られた順に並べる。送られなかったものは消える
            let current = Self.options(schema)
            let options = kept.compactMap { sent in
                current.first { $0["id"] as? String == sent["id"] as? String }.map { option in
                    (sent["color"] as? String).map { option.merging(["color": $0]) { $1 } } ?? option
                }
            }
            properties[name] = schema.merging(["multi_select": ["options": options]]) { $1 }
        }
        sources[index]["properties"] = properties
        state["data_sources"] = sources
        save()
        return sources[index]
    }

    private func query(_ id: String, _ input: JSON) -> JSON {
        var pages = list("pages").filter {
            ($0["parent"] as? JSON)?["data_source_id"] as? String == id && $0["in_trash"] as? Bool != true
        }
        if input["is_archived"] as? Bool == true { pages = [] }
        if let filter = input["filter"] as? JSON, let name = filter["property"] as? String,
           let tag = (filter["multi_select"] as? JSON)?["contains"] as? String {
            pages = pages.filter { page in
                let value = (page["properties"] as? JSON)?[name] as? JSON
                return (value?["multi_select"] as? [JSON] ?? []).contains { $0["name"] as? String == tag }
            }
        }
        return Self.page(pages.sorted { ($0["last_edited_time"] as? String ?? "") > ($1["last_edited_time"] as? String ?? "") })
    }

    private func createPage(_ input: JSON) -> JSON? {
        guard let source = (input["parent"] as? JSON)?["data_source_id"] as? String,
              let schema = list("data_sources").first(where: { $0["id"] as? String == source })?["properties"] as? JSON
        else { return nil }
        let id = newID("page")
        var properties: JSON = [:]
        for (name, value) in schema {
            guard let value = value as? JSON, let type = value["type"] as? String else { continue }
            properties[name] = ["id": value["id"] ?? "", "type": type, type: [JSON]()] as JSON
        }
        let page: JSON = [
            "object": "page", "id": id, "url": "https://www.notion.so/\(id)", "in_trash": false,
            "created_time": Self.now(), "last_edited_time": Self.now(),
            "parent": ["type": "data_source_id", "data_source_id": source],
            "properties": properties,
        ]
        state["pages"] = list("pages") + [page]
        if input["children"] != nil { _ = appendBlocks(to: id, input) }
        return updatePage(id, input)
    }

    private func updatePage(_ id: String, _ input: JSON) -> JSON? {
        var pages = list("pages")
        guard let index = pages.firstIndex(where: { $0["id"] as? String == id }) else { return nil }
        var properties = pages[index]["properties"] as? JSON ?? [:]
        for (propertyID, value) in input["properties"] as? JSON ?? [:] {
            guard let (name, old) = Self.property(propertyID, in: properties), let value = value as? JSON else { continue }
            var new = old
            if let title = value["title"] as? [JSON] { new["title"] = title.map(Self.received) }
            if let tags = value["multi_select"] as? [JSON] {
                new["multi_select"] = tags.compactMap { $0["name"] as? String }.map { option($0, property: name, of: pages[index]) }
            }
            properties[name] = new
        }
        pages[index]["properties"] = properties
        if let inTrash = input["in_trash"] as? Bool { pages[index]["in_trash"] = inTrash }
        pages[index]["last_edited_time"] = Self.now()
        state["pages"] = pages
        save()
        return pages[index]
    }

    /// 名前の選択肢。無ければNotionと同じように足す。
    private func option(_ name: String, property: String, of page: JSON) -> JSON {
        var sources = list("data_sources")
        let sourceID = (page["parent"] as? JSON)?["data_source_id"] as? String
        guard let index = sources.firstIndex(where: { $0["id"] as? String == sourceID }),
              var properties = sources[index]["properties"] as? JSON, let schema = properties[property] as? JSON
        else { return ["name": name, "color": "default"] }
        let options = Self.options(schema)
        if let found = options.first(where: { $0["name"] as? String == name }) { return found }
        let added: JSON = ["id": newID("option"), "name": name, "color": "pink"]
        properties[property] = schema.merging(["multi_select": ["options": options + [added]]]) { $1 }
        sources[index]["properties"] = properties
        state["data_sources"] = sources
        return added
    }

    private static func options(_ schema: JSON) -> [JSON] {
        (schema["multi_select"] as? JSON)?["options"] as? [JSON] ?? []
    }

    private static func property(_ id: String, in properties: JSON) -> (name: String, value: JSON)? {
        for (name, value) in properties {
            guard let value = value as? JSON else { continue }
            if value["id"] as? String == id || name == id { return (name, value) }
        }
        return nil
    }

    // MARK: - ブロック

    /// ブロックを探し、変えて返す。変わらなければ保存しない。
    private func changeBlock(_ id: String, removes: Bool = false, _ change: (JSON) -> JSON) -> JSON? {
        for (parent, blocks) in children {
            guard let index = blocks.firstIndex(where: { $0["id"] as? String == id }) else { continue }
            let new = change(blocks[index])
            guard removes || !NSDictionary(dictionary: new).isEqual(to: blocks[index]) else { return new }
            var edited = blocks
            if removes {
                edited.remove(at: index)
                state["trash"] = list("trash") + [["parent": parent, "index": index, "block": blocks[index]]]
            } else { edited[index] = new }
            children[parent] = edited
            touchPage(of: parent)
            save()
            return new
        }
        return nil
    }

    /// ゴミ箱から、元の場所に戻す。
    private func restoreBlock(_ id: String) -> JSON? {
        var trash = list("trash")
        guard let found = trash.lastIndex(where: { ($0["block"] as? JSON)?["id"] as? String == id }),
              let block = trash[found]["block"] as? JSON, let parent = trash[found]["parent"] as? String
        else { return nil }
        var blocks = children[parent] ?? []
        blocks.insert(block, at: min(trash[found]["index"] as? Int ?? 0, blocks.count))
        children[parent] = blocks
        trash.remove(at: found)
        state["trash"] = trash
        touchPage(of: parent)
        save()
        return block
    }

    /// 中に行があるかは、行を足したり消したりするたびに変わる。
    private func markingChildren(_ block: JSON) -> JSON {
        let id = block["id"] as? String ?? ""
        return block.merging(["has_children": children[id]?.isEmpty == false]) { $1 }
    }

    /// 送られてきた行を、中の行ごと作る。
    private func makeBlock(_ input: JSON) -> JSON {
        let type = input["type"] as? String ?? "paragraph"
        let id = newID("block")
        var content = input[type] as? JSON ?? [:]
        if let inner = content.removeValue(forKey: "children") as? [JSON] { children[id] = inner.map(makeBlock) }
        return Self.merging(input.merging([type: content]) { $1 }, into: DemoData.block(id, type, [:]))
    }

    private func appendBlocks(to parent: String, _ input: JSON) -> JSON {
        let added = (input["children"] as? [JSON] ?? []).map(makeBlock)
        var blocks = children[parent] ?? []
        let position = input["position"] as? JSON
        var index = position?["type"] as? String == "start" ? 0 : blocks.count
        if let after = (position?["after_block"] as? JSON)?["id"] as? String,
           let found = blocks.firstIndex(where: { $0["id"] as? String == after }) { index = found + 1 }
        blocks.insert(contentsOf: added, at: index)
        children[parent] = blocks
        touchPage(of: parent)
        save()
        return Self.page(added)
    }

    /// ブロックが変わったら、入っているページの編集日時も変わる。
    private func touchPage(of parent: String) {
        var pages = list("pages")
        var id = parent
        while !pages.contains(where: { $0["id"] as? String == id }) {
            guard let upper = children.first(where: { $0.value.contains { $0["id"] as? String == id } })?.key else { return }
            id = upper
        }
        guard let index = pages.firstIndex(where: { $0["id"] as? String == id }) else { return }
        pages[index]["last_edited_time"] = Self.now()
        state["pages"] = pages
    }

    /// 送られてきた中身を重ねる。
    private static func merging(_ input: JSON, into block: JSON) -> JSON {
        guard let type = block["type"] as? String, var new = input[type] as? JSON else { return block }
        if let text = new["rich_text"] as? [JSON] { new["rich_text"] = text.map(received) }
        return block.merging([type: (block[type] as? JSON ?? [:]).merging(new) { $1 }]) { $1 }
    }

    /// 送られてきたリッチテキストを、Notionが返す形にする。
    private static func received(_ item: JSON) -> JSON {
        var result = item
        let text = item["text"] as? JSON
        let date = (item["mention"] as? JSON)?["date"] as? JSON
        result["plain_text"] = text?["content"] ?? date?["start"] ?? ""
        result["href"] = (text?["link"] as? JSON)?["url"] ?? NSNull()
        result["annotations"] = DemoData.annotations.merging(item["annotations"] as? JSON ?? [:]) { $1 }
        return result
    }
}
#endif

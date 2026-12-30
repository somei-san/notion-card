import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import NotionKit

/// テスト用の小さなNotion。データソース1つ、ページと本文を持ち、APIの形で答える。
final class FakeNotion: HTTPTransport, @unchecked Sendable {
    struct Page {
        var id: String
        var title: String
        var lastEdited: String
        var tags: [String] = []
        var inTrash = false
        var created = "2026-12-01T00:00:00.000Z"
    }

    struct FakeBlock {
        var id: String
        var type: String
        var text: String = ""
        var checked = false
        var children: [FakeBlock] = []
        /// 装飾のあるリッチテキスト（APIが返す形のJSON）。無ければ `text` から作る
        var decorated: Data?
        var created = "2026-12-01T00:00:00.000Z"
        /// 文字のほかの値（コールアウトの `icon`・`color`、コードの `language`）のJSON
        var extra: Data?

        var extraContent: [String: Any] {
            get { extra.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:] }
            set { extra = try? JSONSerialization.data(withJSONObject: newValue) }
        }

        var richText: [[String: Any]] {
            decorated.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: Any]] } ?? FakeNotion.richText(text)
        }
    }

    private let lock = NSLock()
    private var _pages: [Page] = []
    private var _bodies: [String: [FakeBlock]] = [:]
    private var _trash: [String: (pageID: String, index: Int, block: FakeBlock)] = [:]
    private var _requests: [String] = []
    /// 1回で返す件数（ページ送りを試すため小さくできる）。
    var pageSize = 100
    private var _lastBodies: [String: Data] = [:]
    private var _nextID = 0
    /// 次のリクエストにこの状態コードで答える（権限エラーなどを試すため）。
    var failNext: (status: Int, code: String)?

    /// リクエストに答える直前に1回だけ呼ぶ（送っている途中の書き込みを試すため）。"POST /v1/pages" などをキーに。
    var during: [String: () async throws -> Void] = [:]

    /// 最後に受けたリクエストの本文（"PATCH /v1/blocks/b1" をキーに）。
    func lastBody(_ key: String) -> [String: Any]? {
        lock.withLock { _lastBodies[key] }.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    func body(of pageID: String) -> [FakeBlock] {
        lock.withLock { _bodies[pageID] ?? [] }
    }

    /// 新しく作るページとブロックの作成日時。
    var now = "2026-12-01T00:00:00.000Z"

    private func makeBlock(_ child: [String: Any]) -> FakeBlock {
        let type = child["type"] as? String ?? "paragraph"
        let content = child[type] as? [String: Any]
        return FakeBlock(id: newID("nb"), type: type, text: Self.text(of: content),
                         checked: content?["checked"] as? Bool ?? false,
                         children: (content?["children"] as? [[String: Any]] ?? []).map(makeBlock),
                         decorated: Self.decorated(content), created: now,
                         extra: try? JSONSerialization.data(withJSONObject: Self.extra(in: content ?? [:])))
    }

    private func newID(_ prefix: String) -> String {
        lock.withLock { _nextID += 1; return "\(prefix)\(_nextID)" }
    }

    private static func text(of content: Any?) -> String {
        guard let content = content as? [String: Any], let richText = content["rich_text"] as? [[String: Any]] else { return "" }
        return richText.compactMap { item in
            if let date = (item["mention"] as? [String: Any])?["date"] as? [String: Any], let start = date["start"] as? String {
                return DateMention(start: start, end: date["end"] as? String).token
            }
            return (item["text"] as? [String: Any])?["content"] as? String
        }.joined()
    }

    /// 送られたリッチテキストを、APIが返す形にする。ドメインだけのリンクには、Notionと同じく末尾に `/` を足す。
    private static func decorated(_ content: Any?) -> Data? {
        guard let items = (content as? [String: Any])?["rich_text"] as? [[String: Any]],
              items.contains(where: { $0["annotations"] != nil }) else { return nil }
        let result = items.map { item in
            var item = item
            if item["annotations"] == nil { item["annotations"] = plainAnnotations }
            if var text = item["text"] as? [String: Any] {
                var link = (text["link"] as? [String: Any])?["url"] as? String
                if let url = link, url.filter({ $0 == "/" }).count == 2 { link = url + "/" }
                text["link"] = link.map { ["url": $0] as Any } ?? NSNull()
                item["text"] = text
                item["plain_text"] = text["content"]
                item["href"] = link.map { $0 as Any } ?? NSNull()
            } else {
                item["plain_text"] = ""
                item["href"] = NSNull()
            }
            return item
        }
        return try? JSONSerialization.data(withJSONObject: result)
    }

    private static let plainAnnotations: [String: Any] = [
        "bold": false, "italic": false, "strikethrough": false,
        "underline": false, "code": false, "color": "default",
    ]

    var pages: [Page] {
        get { lock.withLock { _pages } }
        set { lock.withLock { _pages = newValue } }
    }

    func setBody(_ pageID: String, _ blocks: [FakeBlock]) {
        lock.withLock { _bodies[pageID] = blocks }
    }

    /// ブロックを書き換える（Notion側での編集の代わり）。
    func updateBlock(_ id: String, _ change: (inout FakeBlock) -> Void) {
        lock.withLock {
            func walk(_ blocks: inout [FakeBlock]) -> Bool {
                for index in blocks.indices {
                    if blocks[index].id == id { change(&blocks[index]); return true }
                    if walk(&blocks[index].children) { return true }
                }
                return false
            }
            for key in Array(_bodies.keys) {
                var blocks = _bodies[key]!
                if walk(&blocks) { _bodies[key] = blocks; return }
            }
        }
    }

    func removeBlock(_ id: String) {
        lock.withLock {
            func walk(_ blocks: inout [FakeBlock]) {
                blocks.removeAll { $0.id == id }
                for index in blocks.indices { walk(&blocks[index].children) }
            }
            for key in Array(_bodies.keys) {
                var blocks = _bodies[key]!
                walk(&blocks)
                _bodies[key] = blocks
            }
        }
    }

    func findBlock(_ id: String) -> FakeBlock? {
        let bodies = lock.withLock { _bodies }
        func search(_ blocks: [FakeBlock]) -> FakeBlock? {
            for block in blocks {
                if block.id == id { return block }
                if let found = search(block.children) { return found }
            }
            return nil
        }
        for blocks in bodies.values {
            if let found = search(blocks) { return found }
        }
        return nil
    }

    /// 受けたリクエスト（"GET /v1/blocks/p1/children" など）。
    var requests: [String] { lock.withLock { _requests } }

    func resetRequests() { lock.withLock { _requests = [] } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = request.url!
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        let path = components.path
        let method = request.httpMethod ?? "GET"
        lock.withLock {
            _requests.append("\(method) \(path)")
            if let body = request.httpBody { _lastBodies["\(method) \(path)"] = body }
        }
        if let fail = failNext {
            failNext = nil
            let error: [String: Any] = ["object": "error", "status": fail.status, "code": fail.code, "message": "fake"]
            return (try JSONSerialization.data(withJSONObject: error), response(url, fail.status))
        }
        if let action = during.removeValue(forKey: "\(method) \(path)") { try await action() }
        let json = (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data())) as? [String: Any]

        let body: Any
        if method == "GET", path == "/v1/data_sources/ds-1" {
            body = dataSourceJSON()
        } else if method == "POST", path == "/v1/data_sources/ds-1/query" {
            body = queryJSON(cursor: json?["start_cursor"] as? String)
        } else if method == "POST", path == "/v1/pages" {
            let properties = json?["properties"] as? [String: Any] ?? [:]
            let titleItems = (properties["title"] as? [String: Any])?["title"] as? [[String: Any]] ?? []
            let title = titleItems.compactMap { ($0["text"] as? [String: Any])?["content"] as? String }.joined()
            let tags = ((properties["tag"] as? [String: Any])?["multi_select"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
            let page = Page(id: newID("np"), title: title, lastEdited: "2026-12-20T00:00:00.000Z", tags: tags, created: now)
            let children = (json?["children"] as? [[String: Any]] ?? []).map(makeBlock)
            lock.withLock { _pages.append(page); _bodies[page.id] = children }
            body = pageJSON(page)
        } else if method == "POST", path == "/v1/file_uploads" {
            body = ["object": "file_upload", "id": newID("fu"), "status": "pending"]
        } else if method == "POST", path.hasPrefix("/v1/file_uploads/"), path.hasSuffix("/send") {
            body = ["object": "file_upload", "id": String(path.split(separator: "/")[2]), "status": "uploaded"]
        } else if path.hasPrefix("/v1/pages/"), method == "GET" || method == "PATCH" {
            let id = String(path.dropFirst("/v1/pages/".count))
            guard let index = pages.firstIndex(where: { $0.id == id }) else {
                let error: [String: Any] = ["object": "error", "status": 404, "code": "object_not_found", "message": path]
                return (try JSONSerialization.data(withJSONObject: error), response(url, 404))
            }
            if method == "PATCH" {
                let properties = json?["properties"] as? [String: Any] ?? [:]
                var page = pages[index]
                if let inTrash = json?["in_trash"] as? Bool { page.inTrash = inTrash }
                if let title = (properties["title"] as? [String: Any])?["title"] as? [[String: Any]] {
                    page.title = title.compactMap { ($0["text"] as? [String: Any])?["content"] as? String }.joined()
                }
                if let tags = (properties["tag"] as? [String: Any])?["multi_select"] as? [[String: Any]] {
                    page.tags = tags.compactMap { $0["name"] as? String }
                }
                pages[index] = page
            }
            body = pageJSON(pages[index])
        } else if method == "PATCH", path.hasPrefix("/v1/blocks/"), path.hasSuffix("/children") {
            let parentID = String(path.dropFirst("/v1/blocks/".count).dropLast("/children".count))
            let children = (json?["children"] as? [[String: Any]] ?? []).map(makeBlock)
            let position = json?["position"] as? [String: Any]
            let afterID = (position?["after_block"] as? [String: Any])?["id"] as? String
            func insert(into blocks: inout [FakeBlock]) {
                var index = 0
                if position?["type"] as? String == "end" || position == nil { index = blocks.count }
                if let afterID, let found = blocks.firstIndex(where: { $0.id == afterID }) { index = found + 1 }
                blocks.insert(contentsOf: children, at: index)
            }
            if findBlock(parentID) != nil {
                updateBlock(parentID) { insert(into: &$0.children) }
            } else {
                lock.withLock { insert(into: &_bodies[parentID, default: []]) }
            }
            body = ["object": "list", "results": children.map(blockJSON), "next_cursor": NSNull(), "has_more": false]
        } else if method == "DELETE", path.hasPrefix("/v1/blocks/") {
            let id = String(path.dropFirst("/v1/blocks/".count))
            guard let block = findBlock(id) else {
                let error: [String: Any] = ["object": "error", "status": 404, "code": "object_not_found", "message": path]
                return (try JSONSerialization.data(withJSONObject: error), response(url, 404))
            }
            lock.withLock {
                // ページのすぐ下のブロックだけ、ゴミ箱から戻せる
                for (pageID, blocks) in _bodies {
                    if let index = blocks.firstIndex(where: { $0.id == id }) { _trash[id] = (pageID, index, block) }
                }
            }
            removeBlock(id)
            var deleted = blockJSON(block)
            deleted["in_trash"] = true
            body = deleted
        } else if method == "GET", path.hasPrefix("/v1/blocks/"), path.hasSuffix("/children") {
            let id = path.dropFirst("/v1/blocks/".count).dropLast("/children".count)
            let cursor = components.queryItems?.first { $0.name == "start_cursor" }?.value
            body = childrenJSON(of: String(id), cursor: cursor)
        } else if path.hasPrefix("/v1/blocks/"), method == "GET" || method == "PATCH" {
            let id = String(path.dropFirst("/v1/blocks/".count))
            if method == "PATCH", json?["in_trash"] as? Bool == false {
                lock.withLock {
                    guard let trashed = _trash.removeValue(forKey: id) else { return }
                    let count = _bodies[trashed.pageID]?.count ?? 0
                    _bodies[trashed.pageID, default: []].insert(trashed.block, at: min(trashed.index, count))
                }
            }
            if method == "PATCH", let type = findBlock(id)?.type, let content = json?[type] as? [String: Any] {
                updateBlock(id) { block in
                    if let checked = content["checked"] as? Bool { block.checked = checked }
                    block.extraContent = block.extraContent.merging(Self.extra(in: content)) { $1 }
                    if content["rich_text"] != nil {
                        block.text = Self.text(of: content)
                        block.decorated = Self.decorated(content)
                    }
                }
            }
            guard let block = findBlock(id) else {
                let error: [String: Any] = ["object": "error", "status": 404, "code": "object_not_found", "message": path]
                return (try JSONSerialization.data(withJSONObject: error), response(url, 404))
            }
            body = blockJSON(block)
        } else {
            let error: [String: Any] = ["object": "error", "status": 404, "code": "object_not_found", "message": path]
            return (try JSONSerialization.data(withJSONObject: error), response(url, 404))
        }
        return (try JSONSerialization.data(withJSONObject: body), response(url, 200))
    }

    private func response(_ url: URL, _ status: Int) -> HTTPURLResponse {
        HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
    }

    private static func extra(in content: [String: Any]) -> [String: Any] {
        content.filter { ["icon", "color", "language"].contains($0.key) }
    }

    // MARK: - JSON

    /// 文字列の中の日付の印（`DateMention.token`）は、日付のメンションにして返す。
    static func richText(_ text: String) -> [[String: Any]] {
        return DateMention.segments(of: text).map { segment in
            var item: [String: Any]
            switch segment {
            case let .text(text):
                item = ["type": "text", "text": ["content": text], "plain_text": text]
            case let .date(date):
                item = date.requestRichText
                item["plain_text"] = date.notionPlainText
            }
            item["href"] = NSNull()
            item["annotations"] = plainAnnotations
            return item
        }
    }

    private func dataSourceJSON() -> [String: Any] {
        [
            "object": "data_source",
            "id": "ds-1",
            "title": Self.richText("ノート"),
            "parent": ["type": "database_id", "database_id": "db-1"],
            "properties": [
                "名前": ["id": "title", "name": "名前", "type": "title", "title": [:] as [String: Any]] as [String: Any],
                "タグ": [
                    "id": "tag", "name": "タグ", "type": "multi_select",
                    "multi_select": ["options": [
                        ["id": "o1", "name": "料理", "color": "orange"],
                        ["id": "o2", "name": "買い物", "color": "green"],
                    ]],
                ] as [String: Any],
            ] as [String: Any],
        ]
    }

    private func pageJSON(_ page: Page) -> [String: Any] {
        [
            "object": "page",
            "id": page.id,
            "created_time": page.created,
            "last_edited_time": page.lastEdited,
            "in_trash": page.inTrash,
            "url": "https://www.notion.so/\(page.id)",
            "properties": [
                "名前": ["id": "title", "type": "title", "title": Self.richText(page.title)] as [String: Any],
                "タグ": ["id": "tag", "type": "multi_select", "multi_select": page.tags.map { ["name": $0, "color": "green"] }] as [String: Any],
            ] as [String: Any],
        ]
    }

    private func paginate<T>(_ items: [T], cursor: String?) -> (items: [T], next: String?) {
        let start = cursor.flatMap { Int($0) } ?? 0
        let end = min(start + pageSize, items.count)
        let next = end < items.count ? String(end) : nil
        return (Array(items[start..<end]), next)
    }

    private func queryJSON(cursor: String?) -> [String: Any] {
        let (items, next) = paginate(pages, cursor: cursor)
        return ["object": "list", "results": items.map(pageJSON), "next_cursor": next.map { $0 as Any } ?? NSNull(), "has_more": next != nil]
    }

    private func findChildren(of id: String) -> [FakeBlock] {
        let bodies = lock.withLock { _bodies }
        if let top = bodies[id] { return top }
        func search(_ blocks: [FakeBlock]) -> [FakeBlock]? {
            for block in blocks {
                if block.id == id { return block.children }
                if let found = search(block.children) { return found }
            }
            return nil
        }
        for blocks in bodies.values {
            if let found = search(blocks) { return found }
        }
        return []
    }

    private func blockJSON(_ block: FakeBlock) -> [String: Any] {
        var json: [String: Any] = [
            "object": "block",
            "id": block.id,
            "type": block.type,
            "has_children": !block.children.isEmpty,
            "created_time": block.created,
            "last_edited_time": "2026-12-01T00:00:00.000Z",
            "in_trash": false,
        ]
        switch block.type {
        case "to_do":
            json["to_do"] = ["rich_text": block.richText, "checked": block.checked, "color": "default"] as [String: Any]
        case "divider":
            json["divider"] = [:] as [String: Any]
        case "child_page":
            json["child_page"] = ["title": block.text]
        default:
            json[block.type] = (["rich_text": block.richText, "color": "default"] as [String: Any]).merging(block.extraContent) { $1 }
        }
        return json
    }

    private func childrenJSON(of id: String, cursor: String?) -> [String: Any] {
        let (items, next) = paginate(findChildren(of: id), cursor: cursor)
        return ["object": "list", "results": items.map(blockJSON), "next_cursor": next.map { $0 as Any } ?? NSNull(), "has_more": next != nil]
    }
}

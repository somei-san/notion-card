import Foundation

/// 付いているノートが0件になったタグ（マルチセレクトの選択肢）をNotionから消す（docs/editing.md 2.3.1、issue #19）。
///
/// 選択肢はNotion全体で共有しているので、消してよいかを毎回Notionで確かめる。
public struct TagCleaner: Sendable {
    private let client: NotionClient
    /// `PATCH` で送れる選択肢の数（Notionの上限）。
    static let maxOptions = 100

    public init(client: NotionClient) {
        self.client = client
    }

    /// `names` のうち、消してよいタグ。選択肢にあり、付いているページが無く、ビューの絞り込みにも使われていないもの。
    /// - Parameter retryDelays: まだ付いているページがあったとき、待って数え直す間隔。
    ///   タグを外した直後は、Notionの検索結果に外したことがまだ出ないことがあるため。
    public func removable(
        _ names: [String], propertyID: String, dataSourceID: String, retryDelays: [Duration] = []
    ) async throws -> [String] {
        let dataSource = try await client.dataSource(id: dataSourceID)
        return try await removable(names, propertyID: propertyID, in: dataSource, retryDelays: retryDelays).map(\.name)
    }

    /// 確かめ直してから消す。消したあとのデータソースと、消したタグの名前を返す。
    ///
    /// Notionの選択肢は「残すもの全部」を送って置き換える。送る直前に取り直し、IDで送る。
    public func remove(
        _ names: [String], propertyID: String, dataSourceID: String
    ) async throws -> (dataSource: DataSource, removed: [String]) {
        let before = try await client.dataSource(id: dataSourceID)
        let targets = Set(try await removable(names, propertyID: propertyID, in: before).map(\.name))
        guard !targets.isEmpty else { return (before, []) }

        // 確かめている間に選択肢が増えているかもしれないので、もう一度取ってから送る
        let latest = try await client.dataSource(id: dataSourceID)
        let options = Self.property(propertyID, in: latest)?.multiSelect?.options ?? []
        let kept = options.filter { !targets.contains($0.name) }
        guard kept.count < options.count, kept.count <= Self.maxOptions else { return (latest, []) }
        let updated = try await client.setMultiSelectOptions(kept, propertyID: propertyID, dataSourceID: dataSourceID)
        return (updated, options.map(\.name).filter(targets.contains))
    }

    private func removable(
        _ names: [String], propertyID: String, in dataSource: DataSource, retryDelays: [Duration] = []
    ) async throws -> [SelectOption] {
        guard let property = Self.property(propertyID, in: dataSource) else { return [] }
        // 1件でも付いていれば残す。アーカイブしたページも数える（ゴミ箱は数えない）
        var options: [SelectOption] = []
        for option in property.multiSelect?.options ?? [] where names.contains(option.name) {
            var isUsed = try await client.hasPage(taggedWith: option.name, propertyName: property.name, dataSourceID: dataSource.id)
            for delay in retryDelays where isUsed {
                try await Task.sleep(for: delay)
                isUsed = try await client.hasPage(taggedWith: option.name, propertyName: property.name, dataSourceID: dataSource.id)
            }
            if !isUsed { options.append(option) }
        }
        guard !options.isEmpty else { return [] }
        let used = try await client.viewFilterValues(dataSourceID: dataSource.id)
        return options.filter { option in
            !used.contains(option.name) && !(option.id.map(used.contains) ?? false)
        }
    }

    private static func property(_ id: String, in dataSource: DataSource) -> PropertySchema? {
        dataSource.properties.values.first { $0.id == id && $0.type == "multi_select" }
    }
}

extension NotionClient {
    /// このタグが付いたページがあるか。`POST /v1/data_sources/{id}/query`
    /// 既定ではアーカイブしたページが返らないので、2回に分けて聞く。
    func hasPage(taggedWith name: String, propertyName: String, dataSourceID: String) async throws -> Bool {
        for archived in [false, true] {
            let body: [String: Any] = [
                "filter": ["property": propertyName, "multi_select": ["contains": name]] as [String: Any],
                "is_archived": archived,
                "page_size": 1,
            ]
            let object = try await sendObject("POST", "data_sources/\(dataSourceID)/query", body: body)
            guard let results = object["results"] as? [Any] else { throw NotionError.decoding("results がありません") }
            if !results.isEmpty { return true }
        }
        return false
    }

    /// ビューの絞り込みに書かれている値（タグの名前など）を全部集める。
    /// `GET /v1/views?data_source_id=` はIDしか返さないので、1つずつ取る。
    func viewFilterValues(dataSourceID: String) async throws -> Set<String> {
        var values = Set<String>()
        var cursor: String?
        repeat {
            var query = [URLQueryItem(name: "data_source_id", value: dataSourceID)]
            if let cursor { query.append(URLQueryItem(name: "start_cursor", value: cursor)) }
            let list = try await sendObject("GET", "views", query: query)
            guard let results = list["results"] as? [[String: Any]] else { throw NotionError.decoding("results がありません") }
            for id in results.compactMap({ $0["id"] as? String }) {
                let view = try await sendObject("GET", "views/\(id)")
                Self.collectStrings(view["filter"], into: &values)
                Self.collectStrings(view["quick_filters"], into: &values)
            }
            cursor = (list["has_more"] as? Bool ?? false) ? list["next_cursor"] as? String : nil
        } while cursor != nil
        return values
    }

    /// 選択肢を入れ替える。`PATCH /v1/data_sources/{id}`。渡さなかった選択肢はNotionから消える。
    func setMultiSelectOptions(_ options: [SelectOption], propertyID: String, dataSourceID: String) async throws -> DataSource {
        let items = options.map { option in option.id.map { ["id": $0] } ?? ["name": option.name] }
        let body: [String: Any] = ["properties": [propertyID: ["multi_select": ["options": items]]]]
        return try await send(Endpoint(
            method: "PATCH", path: "data_sources/\(dataSourceID)",
            body: try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        ))
    }

    private func sendObject(
        _ method: String, _ path: String, query: [URLQueryItem] = [], body: [String: Any]? = nil
    ) async throws -> [String: Any] {
        let data = try await sendData(Endpoint(
            method: method, path: path, query: query,
            body: try body.map { try JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]) }
        ))
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NotionError.decoding("JSONを読めませんでした")
        }
        return object
    }

    private static func collectStrings(_ value: Any?, into result: inout Set<String>) {
        switch value {
        case let text as String: result.insert(text)
        case let list as [Any]: list.forEach { collectStrings($0, into: &result) }
        case let object as [String: Any]: object.values.forEach { collectStrings($0, into: &result) }
        default: break
        }
    }
}

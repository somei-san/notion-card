import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// 入力・編集（docs/editing.md 4章）で使う書き込みのAPI。
///
/// ブロックの中身は種類ごとに形が違うので、本文は `[String: Any]` で組み立てて送る。
/// 返ってきたブロックは端末にJSONのまま保存するため、元のJSONつき（`RawBlock`）で返す。
extension NotionClient {
    /// ページを1つ取る。`GET /v1/pages/{id}`（送る直前の確認に使う）
    public func page(id: String) async throws -> NotionPage {
        try await send(Endpoint(method: "GET", path: "pages/\(id)"))
    }

    /// データソースにページを作る。`POST /v1/pages`
    /// - Parameters:
    ///   - properties: プロパティのIDか名前をキーにした値（タイトルは `"title"`）。
    ///   - children: 最初から入れておく本文（100個まで）。
    public func createPage(
        dataSourceID: String, properties: [String: Any], children: [[String: Any]] = []
    ) async throws -> NotionPage {
        var body: [String: Any] = [
            "parent": ["type": "data_source_id", "data_source_id": dataSourceID],
            "properties": properties,
        ]
        if !children.isEmpty { body["children"] = children }
        return try await send(Endpoint(method: "POST", path: "pages", body: try jsonBody(body)))
    }

    /// ページのプロパティを変える。`PATCH /v1/pages/{id}`
    public func updatePage(id: String, properties: [String: Any]) async throws -> NotionPage {
        try await send(Endpoint(method: "PATCH", path: "pages/\(id)", body: try jsonBody(["properties": properties])))
    }

    /// ページをゴミ箱に入れる（Notionから戻せる）。`PATCH /v1/pages/{id}`
    public func trashPage(id: String) async throws {
        _ = try await sendData(Endpoint(method: "PATCH", path: "pages/\(id)", body: try jsonBody(["in_trash": true])))
    }

    /// ブロックの中身を書き換える。`PATCH /v1/blocks/{id}`
    /// - Parameter body: `["paragraph": ["rich_text": [...]]]` のような、種類名をキーにした中身。
    public func updateBlockRaw(id: String, body: [String: Any]) async throws -> RawBlock {
        try rawBlock(from: try await sendData(
            Endpoint(method: "PATCH", path: "blocks/\(id)", body: try jsonBody(body))
        ))
    }

    /// 子ブロックを足す。`PATCH /v1/blocks/{id}/children`
    ///
    /// 2026-03-11 から位置は `position` で指定する（`after` は使えない）。
    /// - Parameters:
    ///   - after: このブロックの後ろに足す。nil なら `start`（先頭）に足す。
    /// - Returns: 足したブロック（元のJSONつき）。
    public func appendBlocksRaw(parentID: String, children: [[String: Any]], after: String?) async throws -> [RawBlock] {
        let position: [String: Any] = after.map { ["type": "after_block", "after_block": ["id": $0]] }
            ?? ["type": "start"]
        let body: [String: Any] = ["children": children, "position": position]
        let data = try await sendData(Endpoint(
            method: "PATCH",
            path: "blocks/\(parentID)/children",
            body: try jsonBody(body)
        ))
        do {
            guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let results = object["results"] as? [[String: Any]]
            else { throw NotionError.decoding("results がありません") }
            return try results.map { result in
                let json = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
                return RawBlock(block: try Block.decode(json: json), json: json)
            }
        } catch let error as NotionError {
            throw error
        } catch {
            throw NotionError.decoding(String(describing: error))
        }
    }

    /// ページの末尾に子ブロックを足す。`PATCH /v1/blocks/{id}/children`
    public func appendBlocksAtEnd(parentID: String, children: [[String: Any]]) async throws {
        _ = try await sendData(Endpoint(
            method: "PATCH",
            path: "blocks/\(parentID)/children",
            body: try jsonBody(["children": children, "position": ["type": "end"]])
        ))
    }

    /// ブロックを消す（Notionのゴミ箱に入る）。`DELETE /v1/blocks/{id}`
    public func deleteBlock(id: String) async throws {
        _ = try await sendData(Endpoint(method: "DELETE", path: "blocks/\(id)"))
    }

    /// 消したブロックをゴミ箱から戻す。`PATCH /v1/blocks/{id}`
    public func restoreBlock(id: String) async throws {
        _ = try await sendData(Endpoint(method: "PATCH", path: "blocks/\(id)", body: try jsonBody(["in_trash": false])))
    }

    private func jsonBody(_ object: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }
}

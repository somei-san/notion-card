import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import NotionKit

final class TagCleanerTests: XCTestCase {
    /// タグの選択肢とビューだけを持つ小さなNotion。
    private final class TagServer: HTTPTransport, @unchecked Sendable {
        var options = ["料理", "買い物", "旅行"]
        /// 付いているページ（アーカイブしていないもの・したもの）
        var active: Set<String> = []
        var archived: Set<String> = []
        /// ビューの絞り込みに使われているタグ
        var viewFilters: [[String: Any]] = []
        /// 数えた回数がこれを超えたら、付いているページを無しにする
        var staleQueries = 0
        var addOnQuery: String?
        private(set) var patches: [[String: Any]] = []

        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let path = request.url!.path
            let json = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let body: [String: Any]
            switch (request.httpMethod!, path) {
            case ("GET", "/v1/data_sources/ds"):
                body = dataSource()
            case ("PATCH", "/v1/data_sources/ds"):
                patches.append(json!)
                let tag = (json!["properties"] as! [String: Any])["tag"] as! [String: Any]
                let kept = (tag["multi_select"] as! [String: Any])["options"] as! [[String: String]]
                options = kept.map { String($0["id"]!.dropFirst("id-".count)) }
                body = dataSource()
            case ("POST", "/v1/data_sources/ds/query"):
                let filter = json!["filter"] as! [String: Any]
                XCTAssertEqual(filter["property"] as? String, "タグ")
                let name = (filter["multi_select"] as! [String: String])["contains"]!
                var found = (json!["is_archived"] as! Bool ? archived : active).contains(name)
                if staleQueries > 0 { staleQueries -= 1; found = true }
                if let added = addOnQuery { options.append(added); addOnQuery = nil }
                body = ["results": found ? [["object": "page"]] : []]
            case ("GET", "/v1/views"):
                XCTAssertEqual(request.url?.query, "data_source_id=ds")
                body = ["results": viewFilters.indices.map { ["object": "view", "id": "\($0)"] }, "has_more": false]
            default:
                XCTAssertTrue(path.hasPrefix("/v1/views/"), path)
                body = viewFilters[Int(path.split(separator: "/").last!)!]
            }
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (try JSONSerialization.data(withJSONObject: body), response)
        }

        private func dataSource() -> [String: Any] {
            let items = options.map { ["id": "id-\($0)", "name": $0, "color": "blue"] }
            let tag: [String: Any] = ["id": "tag", "name": "タグ", "type": "multi_select", "multi_select": ["options": items]]
            return ["object": "data_source", "id": "ds", "title": [] as [Any], "properties": ["タグ": tag]]
        }
    }

    private let server = TagServer()

    private var cleaner: TagCleaner {
        TagCleaner(client: NotionClient(
            tokenProvider: StaticTokenProvider("t"), transport: server,
            rateLimiter: RateLimiter(minimumInterval: .zero), sleep: { _ in }
        ))
    }

    func testRemovesOnlyTheEmptyTagAndKeepsTheRest() async throws {
        let result = try await cleaner.remove(["買い物"], propertyID: "tag", dataSourceID: "ds")

        XCTAssertEqual(result.removed, ["買い物"])
        XCTAssertEqual(server.options, ["料理", "旅行"])
        XCTAssertEqual(result.dataSource.multiSelectProperties.first?.multiSelect?.options.map(\.name), ["料理", "旅行"])
    }

    func testKeepsTagsOnActiveOrArchivedPages() async throws {
        server.active = ["料理"]
        server.archived = ["買い物"]

        let result = try await cleaner.remove(["料理", "買い物"], propertyID: "tag", dataSourceID: "ds")

        XCTAssertEqual(result.removed, [])
        XCTAssertTrue(server.patches.isEmpty, "消すものが無ければ何も送らない")
    }

    func testKeepsTagsUsedByViewFilters() async throws {
        server.viewFilters = [
            ["filter": ["and": [["property": "タグ", "multi_select": ["contains": "料理"]] as [String: Any]]], "quick_filters": NSNull()],
            ["filter": NSNull(), "quick_filters": ["タグ": ["multi_select": ["contains": ["買い物"]]]]],
        ]

        let names = try await cleaner.remove(["料理", "買い物", "旅行"], propertyID: "tag", dataSourceID: "ds").removed

        XCTAssertEqual(names, ["旅行"])
    }

    func testTagAddedInNotionWhileCheckingIsKept() async throws {
        server.addOnQuery = "新しい"

        _ = try await cleaner.remove(["買い物"], propertyID: "tag", dataSourceID: "ds")

        XCTAssertEqual(server.options, ["料理", "旅行", "新しい"])
    }

    func testCountsAgainWhenNotionStillShowsTheRemovedTag() async throws {
        server.staleQueries = 1
        let first = try await cleaner.remove(["旅行"], propertyID: "tag", dataSourceID: "ds").removed
        XCTAssertEqual(first, [])

        server.staleQueries = 1
        let retried = try await cleaner.remove(["旅行"], propertyID: "tag", dataSourceID: "ds", retryDelays: [.zero]).removed
        XCTAssertEqual(retried, ["旅行"])
    }

    func testUnknownTagIsIgnored() async throws {
        let names = try await cleaner.remove(["まだ無い"], propertyID: "tag", dataSourceID: "ds").removed
        XCTAssertEqual(names, [])
    }
}

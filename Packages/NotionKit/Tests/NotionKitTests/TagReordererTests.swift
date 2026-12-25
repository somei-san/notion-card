import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import NotionKit

final class TagReordererTests: XCTestCase {
    /// 選択肢の置き換えだけができる小さなNotion。
    private final class OptionServer: HTTPTransport, @unchecked Sendable {
        var options: [String]
        /// 送られた並びを無視する
        var ignoresOrder = false
        private(set) var patches = 0

        init(_ options: [String]) { self.options = options }

        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            if request.httpMethod == "PATCH" {
                patches += 1
                let json = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
                let tag = (json["properties"] as! [String: Any])["tag"] as! [String: Any]
                let sent = (tag["multi_select"] as! [String: Any])["options"] as! [[String: String]]
                if !ignoresOrder { options = sent.map { String($0["id"]!.dropFirst("id-".count)) } }
            }
            let items = options.map { ["id": "id-\($0)", "name": $0, "color": "blue"] }
            let tag: [String: Any] = ["id": "tag", "name": "タグ", "type": "multi_select", "multi_select": ["options": items]]
            let body: [String: Any] = ["object": "data_source", "id": "ds", "title": [] as [Any], "properties": ["タグ": tag]]
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (try JSONSerialization.data(withJSONObject: body), response)
        }
    }

    private func reorder(_ names: [String], on server: OptionServer) async throws -> [String] {
        let client = NotionClient(
            tokenProvider: StaticTokenProvider("t"), transport: server,
            rateLimiter: RateLimiter(minimumInterval: .zero), sleep: { _ in }
        )
        let result = try await TagReorderer(client: client).reorder(names, propertyID: "tag", dataSourceID: "ds")
        return result.multiSelectProperties.first?.multiSelect?.options.map(\.name) ?? []
    }

    func testSendsEveryOptionInTheNewOrder() async throws {
        let server = OptionServer(["料理", "買い物", "旅行"])
        let names = try await reorder(["旅行", "料理", "買い物"], on: server)
        XCTAssertEqual(names, ["旅行", "料理", "買い物"])
        XCTAssertEqual(server.options, names)
    }

    func testKeepsOptionsTheAppDoesNotKnow() async throws {
        let server = OptionServer(["料理", "Notionで足した", "買い物"])
        _ = try await reorder(["買い物", "もう無い", "料理"], on: server)
        XCTAssertEqual(server.options, ["買い物", "Notionで足した", "料理"], "知らないタグは消さず、無いタグは足さない")
    }

    func testSendsNothingWhenTheOrderIsTheSame() async throws {
        let server = OptionServer(["料理", "買い物"])
        _ = try await reorder(["料理", "買い物"], on: server)
        XCTAssertEqual(server.patches, 0)
    }

    func testFailsWhenNotionDidNotApplyTheOrder() async {
        let server = OptionServer(["料理", "買い物"])
        server.ignoresOrder = true
        do {
            _ = try await reorder(["買い物", "料理"], on: server)
            XCTFail("失敗するはず")
        } catch {
            XCTAssertEqual(error as? TagReorderer.Failure, .notApplied)
        }
    }

    func testSendsNothingWhenThereAreTooManyOptions() async {
        let names = (0...100).map { "タグ\($0)" }
        let server = OptionServer(names)
        do {
            _ = try await reorder(names.reversed(), on: server)
            XCTFail("失敗するはず")
        } catch {
            XCTAssertEqual(error as? TagReorderer.Failure, .tooManyOptions)
        }
        XCTAssertEqual(server.patches, 0, "全部を送れないときは、何も送らない")
    }
}

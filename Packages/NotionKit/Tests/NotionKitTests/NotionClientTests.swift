#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import NotionKit

final class NotionClientTests: XCTestCase {
    private func makeClient(
        _ transport: MockTransport,
        sleep: SleepRecorder = SleepRecorder(),
        token: String = "secret_test"
    ) -> NotionClient {
        NotionClient(
            tokenProvider: StaticTokenProvider(token),
            transport: transport,
            rateLimiter: RateLimiter(minimumInterval: .zero, sleep: sleep.sleep),
            sleep: sleep.sleep
        )
    }

    private func jsonBody(_ request: URLRequest) throws -> [String: Any] {
        let data = try XCTUnwrap(request.httpBody)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    // MARK: - リクエストの組み立て

    func testSendsAuthAndVersionHeaders() async throws {
        let transport = MockTransport([.json(#"{"object":"user","id":"u1","type":"bot","name":"notion-card"}"#)])
        let user = try await makeClient(transport).me()

        XCTAssertEqual(user.name, "notion-card")
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.url?.absoluteString, "https://api.notion.com/v1/users/me")
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer secret_test")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Notion-Version"), NotionClient.defaultVersion)
    }

    func testMissingTokenFailsWithoutSending() async {
        let transport = MockTransport([])
        do {
            _ = try await makeClient(transport, token: "").me()
            XCTFail("エラーになるはず")
        } catch {
            XCTAssertEqual(error as? NotionError, .missingToken)
        }
        XCTAssertTrue(transport.requests.isEmpty)
    }

    func testQueryDataSourceBuildsRequest() async throws {
        let transport = MockTransport([try .fixture("query_data_source")])
        _ = try await makeClient(transport).queryDataSource(
            id: "ds-1",
            filterProperties: ["title", "タグ"],
            startCursor: "cursor-1"
        )

        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.httpMethod, "POST")
        let components = try XCTUnwrap(URLComponents(url: request.url!, resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.path, "/v1/data_sources/ds-1/query")
        XCTAssertEqual(
            components.queryItems?.map { "\($0.name)=\($0.value ?? "")" },
            ["filter_properties=title", "filter_properties=タグ"]
        )
        let body = try jsonBody(request)
        XCTAssertEqual(body["start_cursor"] as? String, "cursor-1")
        XCTAssertEqual(body["page_size"] as? Int, 100)
        let sorts = try XCTUnwrap(body["sorts"] as? [[String: String]])
        XCTAssertEqual(sorts, [["timestamp": "last_edited_time", "direction": "descending"]])
    }

    func testSearchDataSourcesFiltersByObject() async throws {
        let transport = MockTransport([.json(#"{"object":"list","results":[],"next_cursor":null,"has_more":false}"#)])
        _ = try await makeClient(transport).searchDataSources(query: "ノート")

        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.url?.path, "/v1/search")
        let body = try jsonBody(request)
        XCTAssertEqual(body["query"] as? String, "ノート")
        XCTAssertEqual(body["filter"] as? [String: String], ["property": "object", "value": "data_source"])
        XCTAssertNil(body["start_cursor"])
    }

    func testSetToDoCheckedSendsPatch() async throws {
        let block = String(data: try Fixture.data("block_children"), encoding: .utf8)!
        // 一覧の2件目（ToDo）を単体のレスポンスとして返す
        let list = try JSONSerialization.jsonObject(with: Data(block.utf8)) as! [String: Any]
        let toDo = (list["results"] as! [[String: Any]])[1]
        let transport = MockTransport([.init(status: 200, body: try JSONSerialization.data(withJSONObject: toDo))])

        let updated = try await makeClient(transport).setToDoChecked(blockID: "b2", checked: true)

        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.httpMethod, "PATCH")
        XCTAssertEqual(request.url?.path, "/v1/blocks/b2")
        XCTAssertEqual(request.httpBody.map { String(decoding: $0, as: UTF8.self) }, #"{"to_do":{"checked":true}}"#)
        guard case let .toDo(item) = updated.content else { return XCTFail("ToDoのはず") }
        XCTAssertTrue(item.checked)
    }

    func testBlockChildrenPassesCursor() async throws {
        let transport = MockTransport([try .fixture("block_children")])
        _ = try await makeClient(transport).blockChildren(blockID: "page-1", startCursor: "c2")

        let components = try XCTUnwrap(URLComponents(url: transport.requests[0].url!, resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.path, "/v1/blocks/page-1/children")
        XCTAssertEqual(components.queryItems?.first { $0.name == "start_cursor" }?.value, "c2")
        XCTAssertEqual(components.queryItems?.first { $0.name == "page_size" }?.value, "100")
    }

    // MARK: - エラーとリトライ

    func testUnauthorized() async {
        let transport = MockTransport([.json(
            #"{"object":"error","status":401,"code":"unauthorized","message":"API token is invalid."}"#,
            status: 401
        )])
        do {
            _ = try await makeClient(transport).me()
            XCTFail("エラーになるはず")
        } catch {
            XCTAssertEqual(error as? NotionError, .unauthorized)
        }
    }

    func testRetriesAfter429UsingRetryAfter() async throws {
        let sleep = SleepRecorder()
        let transport = MockTransport([
            .json(#"{"object":"error","status":429,"code":"rate_limited","message":"slow down"}"#, status: 429, headers: ["Retry-After": "2"]),
            .json(#"{"object":"user","id":"u1"}"#),
        ])

        let user = try await makeClient(transport, sleep: sleep).me()

        XCTAssertEqual(user.id, "u1")
        XCTAssertEqual(transport.requests.count, 2)
        XCTAssertTrue(sleep.durations.contains(.seconds(2)))
    }

    func testGivesUpAfterMaxRetries() async {
        let limited = MockTransport.Stub.json(
            #"{"object":"error","status":429,"code":"rate_limited","message":"slow down"}"#,
            status: 429,
            headers: ["Retry-After": "1"]
        )
        let transport = MockTransport(Array(repeating: limited, count: 4))
        do {
            _ = try await makeClient(transport).me()
            XCTFail("エラーになるはず")
        } catch {
            XCTAssertEqual(error as? NotionError, .rateLimited(retryAfter: 1))
        }
        XCTAssertEqual(transport.requests.count, 4)
    }

    func testOtherErrorsCarryNotionCode() async {
        let transport = MockTransport([.json(
            #"{"object":"error","status":404,"code":"object_not_found","message":"Could not find block"}"#,
            status: 404
        )])
        do {
            _ = try await makeClient(transport).blockChildren(blockID: "missing")
            XCTFail("エラーになるはず")
        } catch {
            XCTAssertEqual(error as? NotionError, .api(status: 404, code: "object_not_found", message: "Could not find block"))
        }
    }
}

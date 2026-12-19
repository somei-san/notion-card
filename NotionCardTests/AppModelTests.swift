import NotionKit
import XCTest
@testable import NotionCard

@MainActor
final class AppModelTests: XCTestCase {
    private var transport: StubTransport!
    private var tokenStore: InMemoryTokenStore!
    private var settingsStore: InMemorySettingsStore!

    override func setUp() async throws {
        transport = StubTransport()
        tokenStore = InMemoryTokenStore()
        settingsStore = InMemorySettingsStore()
    }

    private func makeModel() -> AppModel {
        let transport = transport!
        return AppModel(tokenStore: tokenStore, settingsStore: settingsStore) { provider in
            NotionClient(
                tokenProvider: provider,
                transport: transport,
                rateLimiter: RateLimiter(minimumInterval: .zero),
                sleep: { _ in }
            )
        }
    }

    // MARK: - 接続

    func testStartsWithConnectWhenNoToken() {
        XCTAssertEqual(makeModel().phase, .needsToken)
    }

    func testConnectVerifiesThenSavesToken() async throws {
        transport.stub("GET", "/v1/users/me", json: Samples.me)
        let model = makeModel()

        try await model.connect(token: "  ntn_abc\n")

        XCTAssertEqual(try tokenStore.read(), "ntn_abc", "前後の空白を除いて保存する")
        XCTAssertEqual(model.phase, .needsDatabase)
        XCTAssertEqual(transport.requests.first?.value(forHTTPHeaderField: "Authorization"), "Bearer ntn_abc")
    }

    func testInvalidTokenIsNotSaved() async {
        transport.stub("GET", "/v1/users/me", status: 401,
                       json: #"{"object":"error","status":401,"code":"unauthorized","message":"invalid"}"#)
        let model = makeModel()

        do {
            try await model.connect(token: "ntn_wrong")
            XCTFail("エラーになるはず")
        } catch {
            XCTAssertEqual(error as? NotionError, .unauthorized)
        }
        XCTAssertNil(try tokenStore.read())
        XCTAssertEqual(model.phase, .needsToken)
    }

    func testEmptyTokenIsRejectedWithoutRequest() async {
        let model = makeModel()
        do {
            try await model.connect(token: "   ")
            XCTFail("エラーになるはず")
        } catch {}
        XCTAssertTrue(transport.requests.isEmpty)
    }

    // MARK: - DBの追加と絞り込みに使う項目

    func testAddingDatabaseWithOneMultiSelectChoosesItAutomatically() async throws {
        try tokenStore.save("ntn_abc")
        transport.stub("GET", "/v1/data_sources/ds-1", json: Samples.dataSource(
            id: "ds-1", title: "ノート",
            multiSelects: [Samples.multiSelect(id: "tag", name: "タグ", options: ["料理", "筋トレ"])]
        ))
        let model = makeModel()
        XCTAssertEqual(model.phase, .needsDatabase)

        let database = try await model.addDatabase(dataSourceID: "ds-1")

        XCTAssertEqual(database.title, "ノート")
        XCTAssertEqual(database.tagProperty, .property(id: "tag", name: "タグ"))
        XCTAssertEqual(database.notionURL?.absoluteString, "https://www.notion.so/dbds1")
        XCTAssertEqual(model.currentDatabase?.dataSourceID, "ds-1")
        XCTAssertEqual(settingsStore.settings.databases.count, 1, "保存される")
        XCTAssertEqual(model.phase, .needsDatabase, "S9で「完了」を押すまでは追加の流れのまま")

        model.finishSetup()
        XCTAssertEqual(model.phase, .ready)
    }

    func testAddingDatabaseWithoutMultiSelectUsesNoTags() async throws {
        try tokenStore.save("ntn_abc")
        transport.stub("GET", "/v1/data_sources/ds-2", json: Samples.dataSource(id: "ds-2", title: "日記", multiSelects: []))

        let database = try await makeModel().addDatabase(dataSourceID: "ds-2")

        XCTAssertEqual(database.tagProperty, .unused)
    }

    func testAddingDatabaseWithSeveralMultiSelectsAsksToChoose() async throws {
        try tokenStore.save("ntn_abc")
        transport.stub("GET", "/v1/data_sources/ds-3", json: Samples.dataSource(
            id: "ds-3", title: "ノート",
            multiSelects: [
                Samples.multiSelect(id: "tag", name: "タグ", options: ["料理"]),
                Samples.multiSelect(id: "place", name: "場所", options: ["家"]),
            ]
        ))
        let model = makeModel()

        let database = try await model.addDatabase(dataSourceID: "ds-3")
        XCTAssertEqual(database.tagProperty, .notChosen)

        try model.setTagProperty(.property(id: "place", name: "場所"), for: "ds-3")
        XCTAssertEqual(model.database(id: "ds-3")?.tagProperty, .property(id: "place", name: "場所"))
        XCTAssertEqual(settingsStore.settings.databases.first?.tagProperty, .property(id: "place", name: "場所"))
    }

    func testAddingSameDatabaseTwiceDoesNotDuplicate() async throws {
        try tokenStore.save("ntn_abc")
        transport.stub("GET", "/v1/data_sources/ds-1", json: Samples.dataSource(id: "ds-1", title: "ノート", multiSelects: []))
        let model = makeModel()

        try await model.addDatabase(dataSourceID: "ds-1")
        try await model.addDatabase(dataSourceID: "ds-1")

        XCTAssertEqual(model.settings.databases.count, 1)
    }

    func testSearchFollowsCursor() async throws {
        try tokenStore.save("ntn_abc")
        // 1回目と2回目で同じパスなので、続きがない1ページだけを返す
        transport.stub("POST", "/v1/search", json: #"{"object":"list","results":[\#(Samples.dataSource(id: "ds-1", title: "ノート", multiSelects: []))],"next_cursor":null,"has_more":false}"#)

        let results = try await makeModel().searchDataSources(query: nil)

        XCTAssertEqual(results.map(\.id), ["ds-1"])
    }

    // MARK: - 外す・接続の解除

    func testRemovingLastDatabaseGoesBackToAdd() async throws {
        try tokenStore.save("ntn_abc")
        transport.stub("GET", "/v1/data_sources/ds-1", json: Samples.dataSource(id: "ds-1", title: "ノート", multiSelects: []))
        let model = makeModel()
        try await model.addDatabase(dataSourceID: "ds-1")
        model.finishSetup()

        try model.removeDatabase("ds-1")

        XCTAssertTrue(model.settings.databases.isEmpty)
        XCTAssertEqual(model.phase, .needsDatabase)
    }

    func testDisconnectClearsTokenAndSettings() async throws {
        try tokenStore.save("ntn_abc")
        transport.stub("GET", "/v1/data_sources/ds-1", json: Samples.dataSource(id: "ds-1", title: "ノート", multiSelects: []))
        let model = makeModel()
        try await model.addDatabase(dataSourceID: "ds-1")

        try model.disconnect()

        XCTAssertNil(try tokenStore.read())
        XCTAssertEqual(settingsStore.settings, AppSettings())
        XCTAssertEqual(model.phase, .needsToken)
    }
}

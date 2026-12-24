import NotionKit
import XCTest
@testable import NotionCard

final class SettingsTests: XCTestCase {
    private func dataSource() throws -> DataSource {
        let json = Samples.dataSource(
            id: "ds-1", title: "ノート",
            multiSelects: [Samples.multiSelect(id: "tag", name: "タグ", options: ["料理"])]
        )
        return try JSONDecoder().decode(DataSource.self, from: Data(json.utf8))
    }

    func testChangingTagPropertyResetsSelectedTag() throws {
        var database = RegisteredDatabase(dataSource: try dataSource())
        database.selectedTag = "料理"

        database.setTagProperty(.unused)

        XCTAssertEqual(database.tagProperty, .unused)
        XCTAssertNil(database.selectedTag)
    }

    func testRenamedPropertyKeepsSelectedTag() throws {
        var database = RegisteredDatabase(dataSource: try dataSource())
        database.selectedTag = "料理"

        database.setTagProperty(.property(id: "tag", name: "ラベル"))

        XCTAssertEqual(database.tagProperty, .property(id: "tag", name: "ラベル"))
        XCTAssertEqual(database.selectedTag, "料理")
    }

    func testDatabaseSavedByOlderVersionStillLoads() throws {
        // 並び順や表示の項目が無かったころのファイル、知らない並び順のファイル
        let base = String(decoding: try JSONEncoder().encode(RegisteredDatabase(dataSource: try dataSource())), as: UTF8.self)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(base.utf8)) as? [String: Any])
        object["tagOrder"] = nil
        object["recentTags"] = nil
        object["noteOrder"] = nil
        object["manualOrder"] = nil
        object["cardLayout"] = nil
        object["recentSearches"] = nil
        let old = try JSONDecoder().decode(RegisteredDatabase.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(old, RegisteredDatabase(dataSource: try dataSource()))

        object["tagOrder"] = "未来の並び順"
        object["noteOrder"] = "未来の並び順"
        object["cardLayout"] = "未来の表示"
        let future = try JSONDecoder().decode(RegisteredDatabase.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(future.tagOrder, .property)
        XCTAssertEqual(future.noteOrder, .edited)
        XCTAssertEqual(future.cardLayout, .grid)
    }

    func testRecentTagsAreNewestFirstWithoutDuplicates() throws {
        var database = RegisteredDatabase(dataSource: try dataSource())
        ["料理", "筋トレ", "料理"].forEach { database.rememberTag($0) }
        XCTAssertEqual(database.recentTags, ["料理", "筋トレ"])

        database.setTagProperty(.unused)
        XCTAssertTrue(database.recentTags.isEmpty, "別の項目のタグは持ち越さない")
    }

    func testFileSettingsStoreRoundTrip() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("settings.json")
        let store = FileSettingsStore(url: url)
        XCTAssertEqual(store.load(), AppSettings(), "ファイルが無ければ空")

        var settings = AppSettings()
        settings.databases = [RegisteredDatabase(dataSource: try dataSource())]
        settings.currentDataSourceID = "ds-1"
        try store.save(settings)

        XCTAssertEqual(store.load(), settings)
    }
}

final class KeychainTokenStoreTests: XCTestCase {
    private let store = KeychainTokenStore(service: "io.github.somei-san.NotionCard.tests", account: UUID().uuidString)

    override func tearDown() {
        try? store.delete()
    }

    func testSaveReadDelete() async throws {
        XCTAssertNil(try store.read())

        try store.save("ntn_first")
        try store.save("ntn_second")
        XCTAssertEqual(try store.read(), "ntn_second", "上書きできる")
        let token = try await store.token()
        XCTAssertEqual(token, "ntn_second")

        try store.delete()
        XCTAssertNil(try store.read())
        XCTAssertFalse(store.hasToken)
    }
}

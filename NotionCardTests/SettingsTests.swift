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
        database.selectTag("料理")
        database.firstTag = FirstTag(SelectOption(id: "o0", name: "料理", color: .blue))

        database.setTagProperty(.unused)

        XCTAssertEqual(database.tagProperty, .unused)
        XCTAssertNil(database.selectedTag)
        XCTAssertNil(database.firstTag)
    }

    func testRenamedPropertyKeepsSelectedTag() throws {
        var database = RegisteredDatabase(dataSource: try dataSource())
        database.selectTag("料理")

        database.setTagProperty(.property(id: "tag", name: "ラベル"))

        XCTAssertEqual(database.tagProperty, .property(id: "tag", name: "ラベル"))
        XCTAssertEqual(database.selectedTag, "料理")
    }

    func testSelectTagRemembersRecentOrder() throws {
        var database = RegisteredDatabase(dataSource: try dataSource())

        database.selectTag("料理")
        database.selectTag("筋トレ")
        database.selectTag(nil)
        database.selectTag("料理")

        XCTAssertEqual(database.recentTags, ["料理", "筋トレ"], "選び直したタグが先頭に来て、重ならない")
        database.setTagProperty(.unused)
        XCTAssertTrue(database.recentTags.isEmpty, "項目を変えたら忘れる")
    }

    func testReadsDatabaseSavedBeforeSortWasAdded() throws {
        var settings = AppSettings()
        settings.databases = [RegisteredDatabase(dataSource: try dataSource())]
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as? [String: Any])
        var database = try XCTUnwrap((json["databases"] as? [[String: Any]])?.first)
        for key in ["cardLayout", "cardLength", "noteSort", "tagSort", "recentTags", "manualOrder"] {
            XCTAssertNotNil(database.removeValue(forKey: key))
        }
        json["databases"] = [database]

        let loaded = try JSONDecoder().decode(AppSettings.self, from: JSONSerialization.data(withJSONObject: json))

        XCTAssertEqual(loaded, settings)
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

    func testMovingToSharedGroupKeepsToken() throws {
        store.moveToSharedGroup()
        XCTAssertNil(try store.read())

        try store.save("ntn_first")
        store.moveToSharedGroup()
        store.moveToSharedGroup()
        XCTAssertEqual(try store.read(), "ntn_first")
    }
}

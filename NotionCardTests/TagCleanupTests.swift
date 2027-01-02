import NoteStore
import NotionKit
import XCTest
@testable import NotionCard

/// 0件になったタグを確認してから消す（docs/editing.md 2.3.1）。
@MainActor
final class TagCleanupTests: XCTestCase {
    private var transport: StubTransport!
    private var directory: URL!
    private let tag = SelectOption(id: "o0", name: "料理", color: .default)

    override func setUp() async throws {
        transport = StubTransport()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        stubDataSource(["料理", "筋トレ"])
        stubPage(tags: ["料理"])
        transport.stub("GET", "/v1/blocks/p1/children", json: Self.emptyList)
        transport.stub("GET", "/v1/views", json: Self.emptyList)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private static let emptyList = #"{"object":"list","results":[],"next_cursor":null,"has_more":false}"#

    private func stubDataSource(_ options: [String], method: String = "GET", status: Int = 200) {
        transport.stub(method, "/v1/data_sources/ds-1", status: status, json: Samples.dataSource(
            id: "ds-1", title: "ノート", multiSelects: [Samples.multiSelect(id: "tag", name: "タグ", options: options)]
        ))
    }

    private func pageJSON(tags: [String]) -> String {
        let options = tags.map { #"{"id":"o0","name":"\#($0)","color":"blue"}"# }.joined(separator: ",")
        return Samples.page(id: "p1", title: "カレー").replacingOccurrences(
            of: #""properties":{"#, with: #""properties":{"タグ":{"id":"tag","type":"multi_select","multi_select":[\#(options)]},"#
        )
    }

    private func stubPage(tags: [String]) {
        transport.stub("GET", "/v1/pages/p1", json: pageJSON(tags: tags))
        transport.stub("POST", "/v1/data_sources/ds-1/query",
                       json: #"{"object":"list","results":[\#(pageJSON(tags: tags))],"next_cursor":null,"has_more":false}"#)
    }

    /// 「料理」の付いたノートが1件あるDBから、そのタグを外したところ。
    private func modelAfterRemovingTag(undoTime: Duration = .seconds(60)) async throws -> AppModel {
        let tokenStore = InMemoryTokenStore()
        try tokenStore.save("ntn_abc")
        let transport = transport!
        let model = AppModel(
            tokenStore: tokenStore,
            settingsStore: InMemorySettingsStore(),
            noteStore: try NoteStore(url: directory.appendingPathComponent("notes.sqlite")),
            imageCache: ImageCache(directory: directory.appendingPathComponent("Images", isDirectory: true)),
            imageTransport: transport
        ) { provider in
            NotionClient(tokenProvider: provider, transport: transport,
                         rateLimiter: RateLimiter(minimumInterval: .zero), sleep: { _ in })
        }
        model.tagTasks.undoTime = undoTime
        model.tagTasks.recheckDelays = []
        try await model.addDatabase(dataSourceID: "ds-1")
        await model.syncNow(dataSourceID: "ds-1")
        try model.setSelectedTag("料理", for: "ds-1")
        XCTAssertEqual(model.notes.first?.tags(propertyID: "tag").map(\.name), ["料理"])

        transport.stub("PATCH", "/v1/pages/p1", json: pageJSON(tags: []))
        await model.setTag(pageID: "p1", propertyID: "tag", option: tag, on: false)
        // 外したあとは、Notionで数えても0件
        transport.stub("POST", "/v1/data_sources/ds-1/query", json: Self.emptyList)
        return model
    }

    private func optionNames(_ model: AppModel) -> [String] {
        model.snapshot?.multiSelectProperties.first?.multiSelect?.options.map(\.name) ?? []
    }

    private var tagPatches: Int {
        transport.requests.filter { $0.httpMethod == "PATCH" && $0.url?.path == "/v1/data_sources/ds-1" }.count
    }

    private func ask(_ model: AppModel) async {
        await model.askAboutEmptiedTags(isOnline: true)
    }

    func testAsksThenRemovesAfterUndoTime() async throws {
        let model = try await modelAfterRemovingTag(undoTime: .milliseconds(50))
        stubDataSource(["筋トレ"], method: "PATCH")
        await ask(model)
        XCTAssertEqual(model.tagCleanup.question?.names, ["料理"])
        XCTAssertEqual(tagPatches, 0, "聞いただけでは消さない")

        await model.removeEmptiedTags()
        XCTAssertNil(model.currentDatabase?.selectedTag, "消したタグの絞り込みは解除する")
        await model.tagTasks.countdown?.value
        await model.tagTasks.removal?.value

        XCTAssertEqual(tagPatches, 1)
        XCTAssertEqual(optionNames(model), ["筋トレ"])
        XCTAssertNil(model.tagCleanup.undoable)
        XCTAssertNil(model.tagCleanup.message)
    }

    func testUndoKeepsTheTagWithoutTouchingNotion() async throws {
        let model = try await modelAfterRemovingTag()
        await ask(model)
        await model.removeEmptiedTags()
        XCTAssertEqual(optionNames(model), ["筋トレ"], "すぐ見えなくする")

        await model.undoTagRemoval()

        XCTAssertEqual(optionNames(model), ["料理", "筋トレ"])
        XCTAssertNil(model.tagCleanup.undoable)
        XCTAssertEqual(tagPatches, 0)
    }

    func testAsksWithoutWaitingForNotion() async throws {
        let model = try await modelAfterRemovingTag()
        let before = transport.requests.count
        await ask(model)
        XCTAssertEqual(model.tagCleanup.question?.names, ["料理"])
        XCTAssertEqual(transport.requests.count, before, "閉じた瞬間に出せるよう、通信を待たない")
    }

    func testOfflineDoesNotAsk() async throws {
        let model = try await modelAfterRemovingTag()
        await model.askAboutEmptiedTags(isOnline: false)
        await ask(model)
        XCTAssertNil(model.tagCleanup.question, "つながったあとで、関係ないときに聞かない")
    }

    func testTagUsedInNotionIsKeptAndTells() async throws {
        let model = try await modelAfterRemovingTag(undoTime: .milliseconds(50))
        // 端末には無いが、Notionでは別のノートに付いている
        transport.stub("POST", "/v1/data_sources/ds-1/query",
                       json: #"{"object":"list","results":[\#(pageJSON(tags: ["料理"]))],"next_cursor":null,"has_more":false}"#)
        await ask(model)
        await model.removeEmptiedTags()
        await model.tagTasks.countdown?.value
        await model.tagTasks.removal?.value

        XCTAssertEqual(tagPatches, 0)
        XCTAssertEqual(optionNames(model), ["料理", "筋トレ"])
        XCTAssertEqual(model.tagCleanup.message, "「#料理」はNotionで使われているので、残しました")
    }

    func testKeepDoesNotAskAgain() async throws {
        let model = try await modelAfterRemovingTag()
        await ask(model)
        model.keepEmptiedTags()
        await ask(model)

        XCTAssertNil(model.tagCleanup.question)
        XCTAssertEqual(tagPatches, 0)
    }

    func testAttachingAgainWhileWaitingCancelsRemoval() async throws {
        let model = try await modelAfterRemovingTag()
        await ask(model)
        await model.removeEmptiedTags()

        await model.setTag(pageID: "p1", propertyID: "tag", option: tag, on: true)

        XCTAssertNil(model.tagCleanup.undoable)
        XCTAssertEqual(optionNames(model), ["料理", "筋トレ"])
        XCTAssertEqual(tagPatches, 0)
    }

    func testAttachingAgainBeforeLeavingTagScreenDoesNotAsk() async throws {
        let model = try await modelAfterRemovingTag()
        await model.setTag(pageID: "p1", propertyID: "tag", option: tag, on: true)
        await ask(model)
        XCTAssertNil(model.tagCleanup.question)
    }

    func testFailureKeepsTheTagAndTells() async throws {
        let model = try await modelAfterRemovingTag(undoTime: .milliseconds(50))
        transport.stub("PATCH", "/v1/data_sources/ds-1", status: 403,
                       json: #"{"object":"error","status":403,"code":"restricted_resource","message":"x"}"#)
        await ask(model)
        await model.removeEmptiedTags()
        await model.tagTasks.countdown?.value
        await model.tagTasks.removal?.value

        XCTAssertEqual(optionNames(model), ["料理", "筋トレ"])
        XCTAssertEqual(model.tagCleanup.message, "「#料理」を削除できませんでした。タグは残っています")
    }

    // MARK: - タグの並べ替え（issue #64）

    func testReorderChangesNotionAndSwitchesToNotionOrder() async throws {
        let model = try await modelAfterRemovingTag()
        try model.setTagSort(.recent, for: "ds-1")
        stubDataSource(["筋トレ", "料理"], method: "PATCH")

        await model.setTagOrder(["筋トレ", "料理"], propertyID: "tag", for: "ds-1")
        XCTAssertEqual(optionNames(model), ["筋トレ", "料理"], "送り終わる前から新しい順で見せる")
        await model.tagTasks.removal?.value

        XCTAssertEqual(tagPatches, 1)
        XCTAssertEqual(optionNames(model), ["筋トレ", "料理"])
        XCTAssertEqual(model.currentDatabase?.tagSort, .notion)
        XCTAssertNil(model.tagCleanup.order)
        XCTAssertNil(model.tagCleanup.message)
    }

    func testReorderFailureRestoresTheOrderAndTells() async throws {
        let model = try await modelAfterRemovingTag()
        transport.stub("PATCH", "/v1/data_sources/ds-1", status: 403,
                       json: #"{"object":"error","status":403,"code":"restricted_resource","message":"x"}"#)

        await model.setTagOrder(["筋トレ", "料理"], propertyID: "tag", for: "ds-1")
        await model.tagTasks.removal?.value

        XCTAssertEqual(optionNames(model), ["料理", "筋トレ"])
        XCTAssertEqual(model.tagCleanup.message, "タグの並びをNotionに送れませんでした。元の順に戻しました")
    }

    // MARK: - タグの色

    func testRecolorShowsOnNotesAndTellsWhenItFails() async throws {
        let model = try await modelAfterRemovingTag()
        transport.stub("PATCH", "/v1/pages/p1", json: pageJSON(tags: ["料理"]))
        await model.setTag(pageID: "p1", propertyID: "tag", option: tag, on: true)
        try model.setTagSort(.recent, for: "ds-1")
        transport.stub("PATCH", "/v1/data_sources/ds-1", status: 403,
                       json: #"{"object":"error","status":403,"code":"restricted_resource","message":"x"}"#)

        await model.setTagOrder([], colors: ["料理": .red], propertyID: "tag", for: "ds-1")
        XCTAssertEqual(model.snapshot?.multiSelectProperties.first?.multiSelect?.options.map(\.color), [.red, .blue])
        XCTAssertEqual(model.notes.first?.tags(propertyID: "tag").map(\.color), [.red], "送り終わる前からノートのタグも変える")
        XCTAssertEqual(model.currentDatabase?.tagSort, .recent, "色だけなら並び順の設定は変えない")
        await model.tagTasks.removal?.value

        XCTAssertEqual(model.notes.first?.tags(propertyID: "tag").map(\.color), [.blue])
        XCTAssertEqual(model.tagCleanup.message, "タグの変更をNotionに送れませんでした。元に戻しました")
    }

    func testSelectedTagFollowsRenameInNotion() async throws {
        let model = try await modelAfterRemovingTag()
        stubDataSource(["りょうり", "筋トレ"])
        await model.syncNow(dataSourceID: "ds-1")
        XCTAssertEqual(model.currentDatabase?.selectedTag, "りょうり")
    }
}

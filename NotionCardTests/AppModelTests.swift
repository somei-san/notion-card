import NoteStore
import NotionKit
import XCTest
@testable import NotionCard

@MainActor
final class AppModelTests: XCTestCase {
    private var transport: StubTransport!
    private var tokenStore: InMemoryTokenStore!
    private var settingsStore: InMemorySettingsStore!
    private var noteStore: NoteStore!
    private var directory: URL!

    override func setUp() async throws {
        transport = StubTransport()
        tokenStore = InMemoryTokenStore()
        settingsStore = InMemorySettingsStore()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        noteStore = try NoteStore(url: directory.appendingPathComponent("notes.sqlite"))
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeModel(shareContainer: ShareContainer? = nil) -> AppModel {
        let transport = transport!
        return AppModel(
            tokenStore: tokenStore,
            settingsStore: settingsStore,
            noteStore: noteStore,
            imageCache: ImageCache(directory: directory.appendingPathComponent("Images", isDirectory: true)),
            imageTransport: transport,
            shareContainer: shareContainer
        ) { provider in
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

    /// 同期が終わらなくても、開いただけで共有の画面を使える。
    func testOpeningHandsNotesToShareSheetWithoutSync() async throws {
        try tokenStore.save("ntn_abc")
        transport.stub("GET", "/v1/data_sources/ds-1", json: Samples.dataSource(id: "ds-1", title: "ノート", multiSelects: []))
        let container = ShareContainer(directory: directory.appendingPathComponent("Share", isDirectory: true))
        _ = try await makeModel().addDatabase(dataSourceID: "ds-1")
        let model = makeModel(shareContainer: container)
        XCTAssertNil(container.context())

        await model.openCurrentDatabase()
        model.cancelSync()

        XCTAssertEqual(container.context()?.dataSourceID, "ds-1")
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

    // MARK: - 同期

    private func stubNotesDatabase() {
        transport.stub("GET", "/v1/data_sources/ds-1", json: Samples.dataSource(
            id: "ds-1", title: "ノート",
            multiSelects: [Samples.multiSelect(id: "tag", name: "タグ", options: ["料理"])]
        ))
        transport.stub("POST", "/v1/data_sources/ds-1/query", json: #"{"object":"list","results":[\#(Samples.page(id: "p1", title: "カレー"))],"next_cursor":null,"has_more":false}"#)
        transport.stub("GET", "/v1/blocks/p1/children", json: #"{"object":"list","results":[\#(Samples.paragraph(id: "b1", text: "スパイスから"))],"next_cursor":null,"has_more":false}"#)
    }

    /// 開いた直後、保存済みのノートを読み終わる前に「ノートがありません」と出さない。
    func testNotesAreNotReportedEmptyUntilLoaded() async throws {
        try tokenStore.save("ntn_abc")
        stubNotesDatabase()
        let first = makeModel()
        try await first.addDatabase(dataSourceID: "ds-1")
        await first.syncNow(dataSourceID: "ds-1")

        // 起動し直したとき
        let model = makeModel()
        XCTAssertFalse(model.hasLoadedNotes(dataSourceID: "ds-1"), "まだ読んでいない")

        await model.loadNotes()
        XCTAssertFalse(model.hasLoadedNotes(dataSourceID: "ds-1"), "同期の状態が分かるまでは、取り込み前かもしれない")

        await model.refreshSyncStatus(dataSourceID: "ds-1")
        XCTAssertTrue(model.hasLoadedNotes(dataSourceID: "ds-1"))
        XCTAssertEqual(model.notes.map(\.title), ["カレー"])
    }

    func testSyncStoresNotesAndUpdatesStatus() async throws {
        try tokenStore.save("ntn_abc")
        stubNotesDatabase()
        let model = makeModel()
        try await model.addDatabase(dataSourceID: "ds-1")

        await model.syncNow(dataSourceID: "ds-1")

        XCTAssertNil(model.syncErrorMessage)
        XCTAssertNil(model.syncingDataSourceID)
        XCTAssertEqual(model.syncStatuses["ds-1"]?.storedCount, 1)
        XCTAssertEqual(model.syncStatuses["ds-1"]?.totalCount, 1)
        let notes = try await noteStore.notes(dataSourceID: "ds-1")
        XCTAssertEqual(notes.map(\.title), ["カレー"])
        XCTAssertEqual(notes.first?.preview, [.text("スパイスから")])
        XCTAssertEqual(model.notes.map(\.title), ["カレー"], "同期が終わったら一覧も読み直す")
        XCTAssertEqual(model.snapshot?.multiSelectProperties.map(\.name), ["タグ"])
    }

    func testSelectedTagIsRememberedPerDatabase() async throws {
        try tokenStore.save("ntn_abc")
        stubNotesDatabase()
        let model = makeModel()
        try await model.addDatabase(dataSourceID: "ds-1")

        try model.setSelectedTag("料理", for: "ds-1")

        XCTAssertEqual(model.currentDatabase?.selectedTag, "料理")
        XCTAssertEqual(settingsStore.settings.databases.first?.selectedTag, "料理", "次に開いたときも同じ状態")
    }

    func testStartsFromFirstTag() async throws {
        try tokenStore.save("ntn_abc")
        stubNotesDatabase()
        let model = makeModel()
        try await model.addDatabase(dataSourceID: "ds-1")
        await model.syncNow(dataSourceID: "ds-1")
        let option = try XCTUnwrap(model.snapshot?.multiSelectProperties.first?.multiSelect?.options.first)
        try model.setFirstTag(option, for: "ds-1")
        XCTAssertNil(model.currentDatabase?.selectedTag, "決めただけでは、見ている一覧を変えない")

        let reopened = makeModel()
        XCTAssertEqual(reopened.currentDatabase?.selectedTag, option.name)
        XCTAssertEqual(reopened.currentDatabase?.recentTags, [], "本人が選んだのではないので、選んだ順には入れない")
        await reopened.loadNotes()
        XCTAssertEqual(reopened.currentDatabase?.selectedTag, option.name)
    }

    func testFirstTagFollowsRenameAndIsForgottenWhenRemoved() async throws {
        try tokenStore.save("ntn_abc")
        stubNotesDatabase()
        let model = makeModel()
        try await model.addDatabase(dataSourceID: "ds-1")
        await model.syncNow(dataSourceID: "ds-1")
        let option = try XCTUnwrap(model.snapshot?.multiSelectProperties.first?.multiSelect?.options.first)

        try model.setFirstTag(SelectOption(id: option.id, name: "前の名前", color: option.color), for: "ds-1")
        try model.setSelectedTag("前の名前", for: "ds-1")
        await model.loadNotes()
        XCTAssertEqual(model.currentDatabase?.firstTag?.name, option.name)
        XCTAssertEqual(model.currentDatabase?.selectedTag, option.name)

        try model.setFirstTag(SelectOption(id: "gone", name: "消えたタグ", color: .blue), for: "ds-1")
        try model.setSelectedTag("消えたタグ", for: "ds-1")
        await model.loadNotes()
        XCTAssertNil(model.currentDatabase?.firstTag)
        XCTAssertNil(model.currentDatabase?.selectedTag)
    }

    func testManualOrderStartsFromCurrentOrderAndKeepsNewNotesOnTop() async throws {
        try tokenStore.save("ntn_abc")
        stubNotesDatabase()
        let model = makeModel()
        try await model.addDatabase(dataSourceID: "ds-1")
        await model.syncNow(dataSourceID: "ds-1")
        let saved = model.notes.map(\.id)

        try model.setNoteSort(.manual, for: "ds-1")
        XCTAssertEqual(model.currentDatabase?.manualOrder, saved, "今の並びから始める")

        let created = await model.createNote(tag: nil)
        let new = try XCTUnwrap(created).id
        XCTAssertEqual(model.notes.map(\.id), [new] + saved, "新しいノートは先頭")

        try model.setManualOrder(saved + [new], for: "ds-1")
        XCTAssertEqual(model.notes.map(\.id), saved + [new], "すぐ一覧に反映する")
        XCTAssertEqual(settingsStore.settings.databases.first?.manualOrder, saved + [new], "次に開いたときも同じ並び")
    }

    func testUnauthorizedSyncAsksToReconnect() async throws {
        try tokenStore.save("ntn_revoked")
        stubNotesDatabase()
        let model = makeModel()
        try await model.addDatabase(dataSourceID: "ds-1")
        await model.syncNow(dataSourceID: "ds-1")

        transport.stub("GET", "/v1/data_sources/ds-1", status: 401,
                       json: #"{"object":"error","status":401,"code":"unauthorized","message":"invalid"}"#)
        await model.syncNow(dataSourceID: "ds-1")

        XCTAssertEqual(model.syncErrorMessage, "Notionとの接続が切れました。一覧の上の「接続し直す」から、トークンを貼り付け直してください。")
        XCTAssertTrue(model.isDisconnected)
        let notes = try await noteStore.notes(dataSourceID: "ds-1")
        XCTAssertEqual(notes.count, 1, "保存済みの内容は残る")

        // 接続し直しても、保存済みのノートは消さない（issue #25）
        transport.stub("GET", "/v1/users/me", json: Samples.me)
        try await model.connect(token: "ntn_new")
        XCTAssertFalse(model.isDisconnected)
        let kept = try await noteStore.notes(dataSourceID: "ds-1")
        XCTAssertEqual(kept.count, 1)
    }

    // MARK: - チェックリスト

    func testToggleToDoSendsToNotion() async throws {
        try tokenStore.save("ntn_abc")
        stubNotesDatabase()
        transport.stub("GET", "/v1/blocks/p1/children", json: #"{"object":"list","results":[\#(Samples.toDo(id: "t1", text: "卵", checked: false))],"next_cursor":null,"has_more":false}"#)
        transport.stub("GET", "/v1/blocks/t1", json: Samples.toDo(id: "t1", text: "卵", checked: false))
        transport.stub("PATCH", "/v1/blocks/t1", json: Samples.toDo(id: "t1", text: "卵", checked: true))
        let model = makeModel()
        try await model.addDatabase(dataSourceID: "ds-1")
        await model.syncNow(dataSourceID: "ds-1")

        await model.toggleToDo(pageID: "p1", blockID: "t1", checked: true)
        let pendingBefore = await model.pendingBlockIDs(pageID: "p1")
        XCTAssertEqual(pendingBefore, ["t1"], "送るまでは送信待ち")
        XCTAssertEqual(model.unsentPageIDs, ["p1"], "チェックだけの変更も数える")
        XCTAssertFalse(model.showsUnsent(isOnline: true), "送っている途中は印を出さない")
        XCTAssertTrue(model.showsUnsent(isOnline: false))
        await model.waitForNotesReload()
        XCTAssertEqual(model.notes.first?.preview.first, .toDo("卵", checked: true), "送り終わる前にカードにも出る")

        await model.waitForPendingSend()

        let patch = transport.requests.first { $0.httpMethod == "PATCH" }
        XCTAssertEqual(patch?.url?.path, "/v1/blocks/t1")
        XCTAssertEqual(patch?.httpBody.map { String(decoding: $0, as: UTF8.self) }, #"{"to_do":{"checked":true}}"#)
        let pendingAfter = await model.pendingBlockIDs(pageID: "p1")
        XCTAssertTrue(pendingAfter.isEmpty)
        XCTAssertTrue(model.unsentPageIDs.isEmpty)
    }

    func testCheckedLineMovesInNotionAfterAsking() async throws {
        try tokenStore.save("ntn_abc")
        stubNotesDatabase()
        let toDos = [Samples.toDo(id: "t1", text: "卵", checked: false), Samples.toDo(id: "t2", text: "牛乳", checked: false)]
        transport.stub("GET", "/v1/blocks/p1/children", json: #"{"object":"list","results":[\#(toDos.joined(separator: ","))],"next_cursor":null,"has_more":false}"#)
        transport.stub("GET", "/v1/blocks/t1", json: Samples.toDo(id: "t1", text: "卵", checked: false))
        transport.stub("PATCH", "/v1/blocks/t1", json: Samples.toDo(id: "t1", text: "卵", checked: true))
        let model = makeModel()
        try await model.addDatabase(dataSourceID: "ds-1")
        await model.syncNow(dataSourceID: "ds-1")
        await model.toggleToDo(pageID: "p1", blockID: "t1", checked: true)
        await model.sendAllNow()

        await model.askToSink(pageID: "p1", blockID: "t1")
        XCTAssertEqual(model.sinkQuestion?.closed, false, "チェックした直後に聞く")
        await model.groupToggled(pageID: "p1", blockIDs: ["t1"])
        let before = await model.blocks(pageID: "p1").map(\.block.id)
        XCTAssertEqual(before, ["t1", "t2"], "答えるまでは、行を作り直さない")
        XCTAssertEqual(model.sinkQuestion?.closed, true, "答える前に閉じたことを覚えておく")

        transport.stub("GET", "/v1/pages/p1", json: Samples.page(id: "p1", title: "カレー"))
        transport.stub("GET", "/v1/blocks/t1", json: Samples.toDo(id: "t1", text: "卵", checked: true))
        transport.stub("GET", "/v1/blocks/t2", json: Samples.toDo(id: "t2", text: "牛乳", checked: false))
        transport.stub("PATCH", "/v1/blocks/p1/children", json: #"{"object":"list","results":[\#(Samples.toDo(id: "n1", text: "卵", checked: true))],"next_cursor":null,"has_more":false}"#)
        transport.stub("DELETE", "/v1/blocks/t1", json: Samples.toDo(id: "t1", text: "卵", checked: true))
        await model.answerSinkQuestion(moves: true)
        await model.sendAllNow()

        XCTAssertNil(model.sinkQuestion)
        XCTAssertTrue(settingsStore.settings.sinksCheckedInNotion, "次からは聞かずに移す")
        let after = await model.blocks(pageID: "p1").map(\.block.plainText)
        XCTAssertEqual(after, ["牛乳", "卵"])
        XCTAssertTrue(transport.requests.contains { $0.httpMethod == "PATCH" && $0.url?.path == "/v1/blocks/p1/children" })
        XCTAssertTrue(transport.requests.contains { $0.httpMethod == "DELETE" && $0.url?.path == "/v1/blocks/t1" }, "足してから元を消す")
    }

    func testAcceptingToSinkMovesWhenNoteIsClosed() async throws {
        try tokenStore.save("ntn_abc")
        stubNotesDatabase()
        let toDos = [Samples.toDo(id: "t1", text: "卵", checked: true), Samples.toDo(id: "t2", text: "牛乳", checked: false),
                     Samples.toDo(id: "t3", text: "パン", checked: true)]
        transport.stub("GET", "/v1/blocks/p1/children", json: #"{"object":"list","results":[\#(toDos.joined(separator: ","))],"next_cursor":null,"has_more":false}"#)
        let model = makeModel()
        try await model.addDatabase(dataSourceID: "ds-1")
        await model.syncNow(dataSourceID: "ds-1")

        await model.askToSink(pageID: "p1", blockID: "t3")
        XCTAssertNil(model.sinkQuestion, "もう下にある項目では聞かない")
        await model.askToSink(pageID: "p1", blockID: "t1")
        await model.answerSinkQuestion(moves: true)
        let opened = await model.blocks(pageID: "p1").map(\.block.id)
        XCTAssertEqual(opened, ["t1", "t2", "t3"], "ノートを開いている間は動かさない")

        await model.groupToggled(pageID: "p1", blockIDs: ["t1"])
        let closed = await model.blocks(pageID: "p1").map(\.block.id)
        XCTAssertEqual(closed, ["t2", "t1", "t3"])
    }

    func testDecliningToSinkIsAskedOnlyOnce() async throws {
        try tokenStore.save("ntn_abc")
        stubNotesDatabase()
        let toDos = [Samples.toDo(id: "t1", text: "卵", checked: true), Samples.toDo(id: "t2", text: "牛乳", checked: false)]
        transport.stub("GET", "/v1/blocks/p1/children", json: #"{"object":"list","results":[\#(toDos.joined(separator: ","))],"next_cursor":null,"has_more":false}"#)
        let model = makeModel()
        try await model.addDatabase(dataSourceID: "ds-1")
        await model.syncNow(dataSourceID: "ds-1")

        await model.askToSink(pageID: "p1", blockID: "t1")
        XCTAssertNotNil(model.sinkQuestion)
        await model.answerSinkQuestion(moves: false)
        await model.askToSink(pageID: "p1", blockID: "t1")
        await model.groupToggled(pageID: "p1", blockIDs: ["t1"])

        XCTAssertNil(model.sinkQuestion, "「移さない」なら、もう聞かない")
        let ids = await model.blocks(pageID: "p1").map(\.block.id)
        XCTAssertEqual(ids, ["t1", "t2"])

        try model.setSinksCheckedInNotion(true)
        await model.groupToggled(pageID: "p1", blockIDs: ["t1"])
        let moved = await model.blocks(pageID: "p1").map(\.block.id)
        XCTAssertEqual(moved, ["t2", "t1"], "「移さない」のあとでも、設定からオンにできる")
    }

    func testKeptTextIsAppendedAsNewParagraphs() async throws {
        try tokenStore.save("ntn_abc")
        stubNotesDatabase()
        transport.stub("GET", "/v1/blocks/p1/children", json: #"{"object":"list","results":[\#(Samples.toDo(id: "t1", text: "卵", checked: false))],"next_cursor":null,"has_more":false}"#)
        let model = makeModel()
        try await model.addDatabase(dataSourceID: "ds-1")
        await model.syncNow(dataSourceID: "ds-1")

        await model.appendToBody(pageID: "p1", text: "牛乳\n\n豆腐")

        let blocks = await model.blocks(pageID: "p1")
        XCTAssertEqual(blocks.map(\.block.plainText), ["卵", "牛乳", "豆腐"], "Notionの内容はそのまま、末尾に足す")
        XCTAssertEqual(blocks.last?.block.type, "paragraph")
        XCTAssertTrue(model.pendingEditPageIDs.contains("p1"))
    }

    func testEditIsSentWithoutLeavingTheNote() async throws {
        try tokenStore.save("ntn_abc")
        stubNotesDatabase()
        transport.stub("GET", "/v1/pages/p1", json: Samples.page(id: "p1", title: "カレー"))
        transport.stub("GET", "/v1/blocks/b1", json: Samples.paragraph(id: "b1", text: "スパイスから"))
        transport.stub("PATCH", "/v1/blocks/b1", json: Samples.paragraph(id: "b1", text: "スパイスから作る"))
        let model = makeModel()
        try await model.addDatabase(dataSourceID: "ds-1")
        await model.syncNow(dataSourceID: "ds-1")

        await model.beginEditing(pageID: "p1")
        for text in ["スパイスから作", "スパイスから作る"] {
            await model.editBlock(pageID: "p1", blockID: "b1", to: EditableBlock(kind: .paragraph, text: text))
        }
        XCTAssertTrue(model.pendingEditPageIDs.contains("p1"))
        await model.waitForPendingSend()

        XCTAssertFalse(model.pendingEditPageIDs.contains("p1"), "キーボードを出したままでも送る")
        XCTAssertEqual(transport.requests.filter { $0.httpMethod == "PATCH" }.count, 1, "続けて書いた分は1回にまとめる")
    }

    func testSendFailureIsKnownUntilNextSuccessfulSync() async throws {
        try tokenStore.save("ntn_abc")
        stubNotesDatabase()
        transport.stub("GET", "/v1/pages/p1", status: 500, json: #"{"object":"error","status":500,"code":"internal_server_error","message":"x"}"#)
        transport.stub("GET", "/v1/blocks/b1", json: Samples.paragraph(id: "b1", text: "スパイスから"))
        transport.stub("PATCH", "/v1/blocks/b1", json: Samples.paragraph(id: "b1", text: "スパイスから作る"))
        let model = makeModel()
        try await model.addDatabase(dataSourceID: "ds-1")
        await model.syncNow(dataSourceID: "ds-1")

        await model.editBlock(pageID: "p1", blockID: "b1", to: EditableBlock(kind: .paragraph, text: "スパイスから作る"))
        XCTAssertFalse(model.isSendFailing, "送る前は失敗ではない")
        await model.waitForPendingSend()
        XCTAssertTrue(model.isSendFailing)
        XCTAssertTrue(model.showsUnsent(isOnline: true))
        XCTAssertTrue(model.pendingEditPageIDs.contains("p1"))

        transport.stub("GET", "/v1/pages/p1", json: Samples.page(id: "p1", title: "カレー"))
        await model.syncNow(dataSourceID: "ds-1")
        XCTAssertFalse(model.isSendFailing)
        XCTAssertFalse(model.pendingEditPageIDs.contains("p1"))
    }

    // MARK: - 検索・バックグラウンド更新

    func testSearchFindsStoredNotesOffline() async throws {
        try tokenStore.save("ntn_abc")
        stubNotesDatabase()
        let model = makeModel()
        try await model.addDatabase(dataSourceID: "ds-1")
        await model.syncNow(dataSourceID: "ds-1")

        let byBody = await model.search("スパイス", in: "ds-1")
        XCTAssertEqual(byBody.map(\.note.title), ["カレー"])
        XCTAssertEqual(byBody.first?.snippet, "スパイスから")
        let none = await model.search("ハンバーグ", in: "ds-1")
        XCTAssertTrue(none.isEmpty)
    }

    func testBackgroundRefreshSyncsAllDatabases() async throws {
        try tokenStore.save("ntn_abc")
        stubNotesDatabase()
        let model = makeModel()
        try await model.addDatabase(dataSourceID: "ds-1")
        await model.syncNow(dataSourceID: "ds-1")
        transport.stub("POST", "/v1/data_sources/ds-1/query", json: #"{"object":"list","results":[\#(Samples.page(id: "p1", title: "カレー")),\#(Samples.page(id: "p2", title: "シチュー"))],"next_cursor":null,"has_more":false}"#)
        transport.stub("GET", "/v1/blocks/p2/children", json: #"{"object":"list","results":[],"next_cursor":null,"has_more":false}"#)

        await model.backgroundRefresh()

        XCTAssertEqual(Set(model.notes.map(\.title)), ["カレー", "シチュー"])
    }

    // MARK: - DBの切り替え

    func testSwitchingDatabaseShowsItsNotesAndRemembersIt() async throws {
        try tokenStore.save("ntn_abc")
        stubNotesDatabase()
        transport.stub("GET", "/v1/data_sources/ds-2", json: Samples.dataSource(id: "ds-2", title: "レシピ", multiSelects: []))
        transport.stub("POST", "/v1/data_sources/ds-2/query", json: #"{"object":"list","results":[\#(Samples.page(id: "r1", title: "生姜焼き"))],"next_cursor":null,"has_more":false}"#)
        transport.stub("GET", "/v1/blocks/r1/children", json: #"{"object":"list","results":[],"next_cursor":null,"has_more":false}"#)
        let model = makeModel()
        try await model.addDatabase(dataSourceID: "ds-1")
        await model.syncNow(dataSourceID: "ds-1")
        try await model.addDatabase(dataSourceID: "ds-2")
        await model.syncNow(dataSourceID: "ds-2")
        XCTAssertEqual(model.currentDatabase?.title, "レシピ", "追加したDBを開く")

        try model.selectDatabase("ds-1")
        XCTAssertTrue(model.notes.isEmpty, "前のDBのカードは残さない")
        await model.loadNotes()

        XCTAssertEqual(model.notes.map(\.title), ["カレー"])
        XCTAssertEqual(settingsStore.settings.currentDataSourceID, "ds-1", "最後に開いたDBを覚える")
    }

    func testDatabaseSummary() throws {
        let json = Samples.dataSource(id: "ds", title: "ノート",
                                      multiSelects: [Samples.multiSelect(id: "tag", name: "タグ", options: [])])
        let database = RegisteredDatabase(dataSource: try JSONDecoder().decode(DataSource.self, from: Data(json.utf8)))

        XCTAssertEqual(DatabaseSummary.meta(database, status: nil), "絞り込み：タグ")
        let status = SyncStatus(totalCount: 1234, storedCount: 10, lastSyncedAt: Date())
        XCTAssertTrue(DatabaseSummary.meta(database, status: status).hasSuffix("件・絞り込み：タグ"))
    }

    // MARK: - 外す・接続の解除

    func testRemovingLastDatabaseGoesBackToAdd() async throws {
        try tokenStore.save("ntn_abc")
        transport.stub("GET", "/v1/data_sources/ds-1", json: Samples.dataSource(id: "ds-1", title: "ノート", multiSelects: []))
        let model = makeModel()
        try await model.addDatabase(dataSourceID: "ds-1")
        model.finishSetup()

        try await model.removeDatabase("ds-1")

        XCTAssertTrue(model.settings.databases.isEmpty)
        XCTAssertEqual(model.phase, .needsDatabase)
        let notes = try await noteStore.notes(dataSourceID: "ds-1")
        XCTAssertTrue(notes.isEmpty, "保存した内容も消す")
    }

    func testDisconnectClearsTokenAndSettings() async throws {
        try tokenStore.save("ntn_abc")
        transport.stub("GET", "/v1/data_sources/ds-1", json: Samples.dataSource(id: "ds-1", title: "ノート", multiSelects: []))
        let model = makeModel()
        try await model.addDatabase(dataSourceID: "ds-1")

        try await model.imageCache.save(Data("img".utf8), pageID: "p1", blockID: "b1", version: Date())

        try await model.disconnect()

        let imageBytes = await model.imageCache.totalSize()
        XCTAssertEqual(imageBytes, 0, "保存した画像も消す")
        XCTAssertNil(try tokenStore.read())
        XCTAssertEqual(settingsStore.settings, AppSettings())
        XCTAssertEqual(model.phase, .needsToken)
    }
}

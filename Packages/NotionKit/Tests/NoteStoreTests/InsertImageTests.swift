@testable import NotionKit
import XCTest
@testable import NoteStore

/// 書いているノートに画像を足す（docs/editing.md 2.14、issue #144）。
final class InsertImageTests: XCTestCase {
    private var directory: URL!
    private var notion: FakeNotion!
    private var store: NoteStore!
    private var sender: EditSender!
    private var engine: SyncEngine!
    private let photo = SharedNote.Image(filename: "photo-1.jpg", contentType: "image/jpeg")

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        store = try NoteStore(url: directory.appendingPathComponent("notes.sqlite"))
        notion = FakeNotion()
        let client = NotionClient(
            tokenProvider: StaticTokenProvider("ntn_test"), transport: notion,
            rateLimiter: RateLimiter(minimumInterval: .zero), sleep: { _ in }
        )
        engine = SyncEngine(client: client, store: store)
        sender = EditSender(client: client, store: store)
        notion.pages = [.init(id: "p1", title: "旅行", lastEdited: "2026-12-18T10:00:00.000Z")]
        notion.setBody("p1", [
            .init(id: "a", type: "bulleted_list_item", text: "宿", children: [.init(id: "a1", type: "paragraph", text: "温泉")]),
            .init(id: "b", type: "paragraph", text: "朝食"),
        ])
        try await engine.sync(dataSourceID: "ds-1")
        notion.resetRequests()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func add(after: String?, pageID: String = "p1") async throws -> String {
        let id = NoteStore.newLocalID()
        try await store.insertImage(pageID: pageID, after: after, image: photo, data: Data("jpeg".utf8), id: id)
        return id
    }

    private func localTypes(_ pageID: String = "p1") async throws -> [String] {
        try await store.blocks(pageID: pageID).map(\.block.type)
    }

    func testSendsImagesInOrderRightAfterTheLine() async throws {
        let first = try await add(after: "a")
        _ = try await add(after: first)
        var types = try await localTypes()
        XCTAssertEqual(types, ["bulleted_list_item", "image", "image", "paragraph"])
        XCTAssertTrue(notion.requests.isEmpty, "端末に残すだけ")
        XCTAssertNotNil(store.pendingImages.file(blockID: first))

        try await sender.flush()

        XCTAssertEqual(notion.body(of: "p1").map(\.type), ["bulleted_list_item", "image", "image", "paragraph"])
        XCTAssertEqual(notion.requests.filter { $0.hasSuffix("/send") }.count, 2)
        types = try await localTypes()
        XCTAssertEqual(types, notion.body(of: "p1").map(\.type))
        // 開いている画面は仮のIDのまま、読み直した画面は本当のIDで、送った画像を出せる
        let sent = try await store.resolvedID(first)
        XCTAssertFalse(PendingEdit.isLocalID(sent))
        XCTAssertNotNil(store.pendingImages.file(blockID: first))
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(store.pendingImages.file(blockID: sent))), Data("jpeg".utf8))
        try await store.prunePendingImages()
        XCTAssertNil(store.pendingImages.file(blockID: first))
    }

    func testStaysPendingWhileOffline() async throws {
        let id = try await add(after: "b")
        notion.failNext = (status: 503, code: "service_unavailable")
        try? await sender.flush()
        try await store.prunePendingImages()
        if notion.body(of: "p1").count == 2 {
            XCTAssertNotNil(store.pendingImages.file(blockID: id), "まだ送っていない画像は消さない")
            // 次の同期で送る
            try await engine.sync(dataSourceID: "ds-1")
        }
        XCTAssertEqual(notion.body(of: "p1").map(\.type), ["bulleted_list_item", "paragraph", "image"])
    }

    func testUndoBeforeSending() async throws {
        let id = try await add(after: "a")
        let line = try await store.insertBlock(pageID: "p1", after: id, block: EditableBlock(kind: .paragraph, text: "夕食"))
        try await store.deleteBlock(pageID: "p1", blockID: id)
        try await sender.flush()
        XCTAssertEqual(notion.body(of: "p1").map(\.text), ["宿", "夕食", "朝食"], "後ろに足した行の場所は変わらない")
        XCTAssertFalse(notion.requests.contains { $0.hasSuffix("/send") })
        XCTAssertFalse(line.isEmpty)
    }

    func testUndoAfterSending() async throws {
        let id = try await add(after: "a")
        try await sender.flush()
        try await store.deleteBlock(pageID: "p1", blockID: id)
        try await sender.flush()
        XCTAssertEqual(notion.body(of: "p1").map(\.type), ["bulleted_list_item", "paragraph"])
        let types = try await localTypes()
        XCTAssertEqual(types, ["bulleted_list_item", "paragraph"])
    }

    // MARK: - 本文の画像を消して、戻す

    /// Notionにある画像 `photo` を、宿と朝食の間に置く。
    private func setUpPhoto() async throws {
        notion.setBody("p1", [
            .init(id: "a", type: "paragraph", text: "宿"), .init(id: "photo", type: "image"), .init(id: "b", type: "paragraph", text: "朝食"),
        ])
        notion.pages[0].lastEdited = "2026-12-19T10:00:00.000Z"
        try await engine.sync(dataSourceID: "ds-1")
        notion.resetRequests()
    }

    func testDeletedImageWaitsUntilTheNoteCloses() async throws {
        try await setUpPhoto()
        try await store.deleteImage(pageID: "p1", blockID: "photo")
        try await store.insertBlock(pageID: "p1", after: "b", block: EditableBlock(kind: .paragraph, text: "夕食"))
        try await sender.flush()
        XCTAssertEqual(notion.body(of: "p1").map(\.type), ["paragraph", "image", "paragraph", "paragraph"], "ほかの操作だけ先に送る")
        var types = try await localTypes()
        XCTAssertEqual(types, ["paragraph", "paragraph", "paragraph"])

        await store.sendHeldImageDeletes()
        try await sender.flush()
        XCTAssertEqual(notion.body(of: "p1").map(\.text), ["宿", "朝食", "夕食"])
        types = try await localTypes()
        XCTAssertEqual(types, ["paragraph", "paragraph", "paragraph"])
    }

    func testRestoreImageBeforeSending() async throws {
        try await setUpPhoto()
        try await store.deleteImage(pageID: "p1", blockID: "photo")
        try await store.restoreImage(pageID: "p1", blockID: "photo", under: nil, after: "a")
        await store.sendHeldImageDeletes()
        try await sender.flush()
        let ids = try await store.blocks(pageID: "p1").map(\.block.id)
        XCTAssertEqual(ids, ["a", "photo", "b"])
        XCTAssertTrue(notion.requests.isEmpty, "Notionの画像には触らない")
    }

    func testRestoreImageAfterSending() async throws {
        try await setUpPhoto()
        try await store.deleteImage(pageID: "p1", blockID: "photo")
        await store.sendHeldImageDeletes()
        try await sender.flush()
        XCTAssertEqual(notion.body(of: "p1").map(\.id), ["a", "b"])

        try await store.restoreImage(pageID: "p1", blockID: "photo", under: nil, after: "a")
        try await sender.flush()
        XCTAssertEqual(notion.body(of: "p1").map(\.id), ["a", "photo", "b"], "同じ画像がゴミ箱から戻る")
        let ids = try await store.blocks(pageID: "p1").map(\.block.id)
        XCTAssertEqual(ids, ["a", "photo", "b"])
        let pending = try await store.pendingEdits()
        XCTAssertTrue(pending.isEmpty)
    }

    /// 足したばかりで、まだ送っていない画像を消して戻す：あらためて送る。
    func testRestoreUnsentImage() async throws {
        let id = try await add(after: "a")
        try await store.deleteImage(pageID: "p1", blockID: id)
        var pending = try await store.pendingEdits()
        XCTAssertTrue(pending.isEmpty)
        try await store.restoreImage(pageID: "p1", blockID: id, under: nil, after: "a")
        try await sender.flush()
        XCTAssertEqual(notion.body(of: "p1").map(\.type), ["bulleted_list_item", "image", "paragraph"])
        pending = try await store.pendingEdits()
        XCTAssertTrue(pending.isEmpty)
    }

    /// 仮のIDで開いたままの画面から、送り終わった画像を消して戻す。
    func testRestoreImageByLocalIDAfterItWasSent() async throws {
        let id = try await add(after: "a")
        try await sender.flush()
        try await store.deleteImage(pageID: "p1", blockID: id)
        try await sender.flush()
        XCTAssertEqual(notion.body(of: "p1").count, 3, "ノートを閉じるまで送らない")
        try await store.restoreImage(pageID: "p1", blockID: id, under: nil, after: "a")
        await store.sendHeldImageDeletes()
        try await sender.flush()
        XCTAssertEqual(notion.body(of: "p1").map(\.type), ["bulleted_list_item", "image", "paragraph"])
        let types = try await localTypes()
        XCTAssertEqual(types, ["bulleted_list_item", "image", "paragraph"])
    }

    /// 字下げの親がNotionで消えていても、画像は失くさない。
    func testParentDeletedInNotion() async throws {
        _ = try await add(after: "a1")
        notion.setBody("p1", [.init(id: "b", type: "paragraph", text: "朝食")])
        try await sender.flush()
        XCTAssertEqual(notion.body(of: "p1").map(\.type), ["paragraph", "image"])
    }

    func testNewNoteWithOnlyAnImage() async throws {
        let pageID = try await store.createNote(dataSourceID: "ds-1", title: "", tagPropertyID: nil, tags: [], holdUntilFinished: true)
        _ = try await add(after: nil, pageID: pageID)
        let discarded = try await store.finishNewNote(pageID: pageID)
        XCTAssertFalse(discarded, "画像だけでも残す")
        try await sender.flush()
        let page = try XCTUnwrap(notion.pages.last)
        XCTAssertTrue(page.title.hasPrefix("写真 "), page.title)
        XCTAssertEqual(notion.body(of: page.id).map(\.type), ["image"])
    }
}

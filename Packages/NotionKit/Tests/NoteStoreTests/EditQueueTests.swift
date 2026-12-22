import XCTest
@testable import NoteStore

/// 送信待ちの列のまとめ方（docs/editing.md 3.1）。
final class EditQueueTests: XCTestCase {
    private let a = EditableBlock(kind: .paragraph, text: "あ")
    private let b = EditableBlock(kind: .paragraph, text: "あい")
    private let c = EditableBlock(kind: .paragraph, text: "あいう")

    private func update(_ id: String, _ before: EditableBlock, _ after: EditableBlock) -> PendingEdit {
        .updateBlock(.init(blockID: id, pageID: "p1", before: before, after: after))
    }

    private func insert(_ id: String, after: String?, _ block: EditableBlock) -> PendingEdit {
        .insertBlock(.init(blockID: id, pageID: "p1", afterBlockID: after, block: block))
    }

    func testRepeatedUpdatesKeepFirstBeforeAndLastAfter() {
        var queue = EditQueue(entries: [])
        queue.enqueue(update("b1", a, b))
        queue.enqueue(update("b1", b, c))

        XCTAssertEqual(queue.entries.map(\.edit), [update("b1", a, c)])
    }

    func testUpdateBackToOriginalRemovesIt() {
        var queue = EditQueue(entries: [])
        queue.enqueue(update("b1", a, b))
        queue.enqueue(update("b1", b, a))

        XCTAssertTrue(queue.entries.isEmpty)
    }

    func testUpdateOfUnsentInsertChangesTheInsert() {
        var queue = EditQueue(entries: [])
        queue.enqueue(insert("local-1", after: "b1", a))
        queue.enqueue(update("local-1", a, c))

        XCTAssertEqual(queue.entries.map(\.edit), [insert("local-1", after: "b1", c)])
    }

    func testDeletingUnsentInsertDropsBothAndRepointsFollowers() {
        var queue = EditQueue(entries: [])
        queue.enqueue(insert("local-1", after: "b1", a))
        queue.enqueue(insert("local-2", after: "local-1", b))
        queue.enqueue(.deleteBlock(.init(blockID: "local-1", pageID: "p1", before: a)))

        XCTAssertEqual(queue.entries.map(\.edit), [insert("local-2", after: "b1", b)], "消した行の後ろに足すはずだった行は、その前の行の後ろへ")
    }

    func testDeleteAfterUpdateKeepsOriginalBefore() {
        var queue = EditQueue(entries: [])
        queue.enqueue(update("b1", a, b))
        queue.enqueue(.deleteBlock(.init(blockID: "b1", pageID: "p1", before: b)))

        XCTAssertEqual(queue.entries.map(\.edit), [.deleteBlock(.init(blockID: "b1", pageID: "p1", before: a))])
    }

    func testOrderIsKeptWhenMerging() {
        var queue = EditQueue(entries: [])
        queue.enqueue(update("b1", a, b))
        queue.enqueue(insert("local-1", after: "b1", a))
        queue.enqueue(update("b1", b, c))

        XCTAssertEqual(queue.entries.map(\.seq), [1, 2])
        XCTAssertEqual(queue.entries.map(\.edit), [update("b1", a, c), insert("local-1", after: "b1", a)])
    }

    func testTagChangesMergeAsSets() {
        var queue = EditQueue(entries: [])
        queue.enqueue(.changeTags(.init(pageID: "p1", propertyID: "tag", add: ["料理"], remove: [])))
        queue.enqueue(.changeTags(.init(pageID: "p1", propertyID: "tag", add: [], remove: ["買い物"])))
        queue.enqueue(.changeTags(.init(pageID: "p1", propertyID: "tag", add: [], remove: ["料理"])))

        XCTAssertEqual(queue.entries.map(\.edit), [.changeTags(.init(pageID: "p1", propertyID: "tag", add: [], remove: ["買い物"]))])
    }

    func testTitleAndTagsOfUnsentPageGoIntoCreate() {
        var queue = EditQueue(entries: [])
        queue.enqueue(.createPage(.init(pageID: "local-p", dataSourceID: "ds-1", title: "", tagPropertyID: "tag", tags: ["買い物"])))
        queue.enqueue(.setTitle(.init(pageID: "local-p", before: "", after: "週末")))
        queue.enqueue(.changeTags(.init(pageID: "local-p", propertyID: "tag", add: ["料理"], remove: ["買い物"])))

        XCTAssertEqual(queue.entries.map(\.edit), [
            .createPage(.init(pageID: "local-p", dataSourceID: "ds-1", title: "週末", tagPropertyID: "tag", tags: ["料理"])),
        ])
    }

    func testEditsDuringSendingAreQueuedSeparately() {
        var queue = EditQueue(entries: [])
        let page = PendingEdit.CreatePage(pageID: "local-p", dataSourceID: "ds", title: "か", tagPropertyID: nil, tags: [])
        queue.enqueue(.createPage(page))
        queue.sendingSeq = 1
        queue.enqueue(.setTitle(.init(pageID: "local-p", before: "か", after: "かに")))
        queue.enqueue(.setTitle(.init(pageID: "local-p", before: "かに", after: "かにかま")))
        XCTAssertEqual(queue.entries.map(\.edit), [
            .createPage(page), .setTitle(.init(pageID: "local-p", before: "か", after: "かにかま")),
        ])
    }

    func testReplaceIDRewritesAllReferences() {
        var queue = EditQueue(entries: [])
        queue.enqueue(insert("local-1", after: nil, a))
        queue.enqueue(insert("local-2", after: "local-1", b))
        queue.replaceID("local-1", with: "real-1")

        XCTAssertEqual(queue.entries.map(\.edit), [insert("real-1", after: nil, a), insert("local-2", after: "real-1", b)])
    }

    func testLongTextIsSplitIntoChunks() {
        let text = String(repeating: "あ", count: 4500)
        let chunks = EditableBlock.chunks(text)
        XCTAssertEqual(chunks.map(\.count), [2000, 2000, 500])
        XCTAssertEqual(chunks.joined(), text)
    }
}

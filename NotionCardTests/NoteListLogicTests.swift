import NoteStore
import NotionKit
import XCTest
@testable import NotionCard

final class NoteListLogicTests: XCTestCase {
    private func note(_ id: String, tags: [String] = [], preview: [PreviewLine] = [], title: String = "t", created: TimeInterval = 0) -> NoteSummary {
        NoteSummary(
            id: id,
            title: title,
            url: nil,
            createdTime: Date(timeIntervalSince1970: created),
            lastEditedTime: Date(),
            multiSelects: ["tag": tags.map { SelectOption(id: nil, name: $0, color: .green) }],
            preview: preview,
            isBodyStored: true
        )
    }

    func testFilterByTagIncludesNotesWithSeveralTags() {
        let notes = [note("a", tags: ["料理"]), note("b", tags: ["買い物", "料理"]), note("c", tags: ["筋トレ"])]

        XCTAssertEqual(NoteListLogic.filter(notes, propertyID: "tag", tag: "料理").map(\.id), ["a", "b"])
        XCTAssertEqual(NoteListLogic.filter(notes, propertyID: "tag", tag: nil).count, 3, "すべて")
        XCTAssertEqual(NoteListLogic.filter(notes, propertyID: nil, tag: "料理").count, 3, "タグを使わないDB")
    }

    func testTagOptionsFollowSchemaThenAddUnknown() throws {
        let json = Samples.dataSource(id: "ds", title: "ノート", multiSelects: [
            Samples.multiSelect(id: "tag", name: "タグ", options: ["料理", "筋トレ"]),
        ])
        let snapshot = DataSourceSnapshot(try JSONDecoder().decode(DataSource.self, from: Data(json.utf8)))
        let notes = [note("a", tags: ["新しいタグ", "料理"])]

        let options = NoteListLogic.tagOptions(snapshot: snapshot, propertyID: "tag", notes: notes)

        XCTAssertEqual(options.map(\.name), ["料理", "筋トレ", "新しいタグ"])
        XCTAssertTrue(NoteListLogic.tagOptions(snapshot: snapshot, propertyID: nil, notes: notes).isEmpty)
    }

    func testTagCounts() {
        let notes = [note("a", tags: ["料理", "買い物"]), note("b", tags: ["料理"]), note("c")]
        XCTAssertEqual(NoteListLogic.tagCounts(notes, propertyID: "tag"), ["料理": 2, "買い物": 1])
        XCTAssertTrue(NoteListLogic.tagCounts(notes, propertyID: nil).isEmpty)
    }

    func testTagOrders() {
        let options = ["c", "a10", "b", "a2"].map { SelectOption(id: nil, name: $0, color: .green) }
        func names(_ order: TagOrder) -> [String] {
            order.sorted(options, recent: ["b", "消えたタグ", "a2"], counts: ["b": 1, "a10": 3, "a2": 1]).map(\.name)
        }
        XCTAssertEqual(names(.property), ["c", "a10", "b", "a2"])
        XCTAssertEqual(names(.name), ["a2", "a10", "b", "c"], "数字は大きさの順")
        XCTAssertEqual(names(.recent), ["b", "a2", "c", "a10"], "選んだことのないものは後ろにNotionの順で")
        XCTAssertEqual(names(.count), ["a10", "b", "a2", "c"], "同じ数はNotionの順")
    }

    func testColumnsBalanceByEstimatedHeight() {
        let tall = note("tall", preview: Array(repeating: .text("長い行です。長い行です。長い行です。"), count: 8))
        let shorts = (1...4).map { note("s\($0)") }

        let columns = NoteListLogic.columns([tall] + shorts, tagPropertyID: "tag")

        XCTAssertEqual(columns[0].map(\.id), ["tall"], "背の高いカードの隣に短いカードが並ぶ")
        XCTAssertEqual(columns[1].map(\.id), ["s1", "s2", "s3", "s4"])
    }

    func testColumnsKeepOrderWithinEachColumn() {
        let notes = (1...6).map { note("n\($0)") }
        let columns = NoteListLogic.columns(notes, tagPropertyID: nil)
        XCTAssertEqual(columns[0].map(\.id), ["n1", "n3", "n5"])
        XCTAssertEqual(columns[1].map(\.id), ["n2", "n4", "n6"])
    }

    func testColumnCounts() {
        let notes = (1...6).map { note("n\($0)") }
        XCTAssertEqual(NoteListLogic.columns(notes, count: 1, tagPropertyID: nil).map { $0.map(\.id) },
                       [["n1", "n2", "n3", "n4", "n5", "n6"]], "1列は並びのまま")
        XCTAssertEqual(NoteListLogic.columns(notes, count: 3, tagPropertyID: nil).map { $0.map(\.id) },
                       [["n1", "n4"], ["n2", "n5"], ["n3", "n6"]])
    }

    func testNoteOrders() {
        let notes = [
            note("a", title: "メモ10", created: 1), note("b", title: "", created: 3), note("c", title: "メモ2", created: 2),
        ]
        func ids(_ order: NoteOrder, manual: [String] = []) -> [String] {
            order.sorted(notes, manualOrder: manual).map(\.id)
        }
        XCTAssertEqual(ids(.edited), ["a", "b", "c"])
        XCTAssertEqual(ids(.createdNewest), ["b", "c", "a"])
        XCTAssertEqual(ids(.createdOldest), ["a", "c", "b"])
        XCTAssertEqual(ids(.title), ["c", "a", "b"], "タイトルが無いものは後ろ")
        XCTAssertEqual(ids(.manual, manual: ["c", "消えたノート", "a"]), ["b", "c", "a"], "並べていないものは先頭")
    }

    func testReorderingFilteredNotesKeepsOthersInPlace() {
        XCTAssertEqual(NoteOrder.merging(["d", "b"], into: ["a", "b", "c", "d"]), ["a", "d", "c", "b"])
        XCTAssertEqual(NoteOrder.merging(["b", "x"], into: ["a", "b"]), ["a", "b", "x"])
    }

    func testHeadlineFallsBackToBody() {
        XCTAssertEqual(NoteListLogic.headline(note("a", preview: [.text("本文")])), "t")
        XCTAssertEqual(NoteListLogic.headline(note("a", preview: [.text(""), .toDo("牛乳", checked: false)], title: "")), "牛乳")
        XCTAssertEqual(NoteListLogic.headline(note("a", title: "")), "無題")
    }

    func testDateLabel() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 19))!
        let thisYear = calendar.date(from: DateComponents(year: 2026, month: 12, day: 8))!
        let lastYear = calendar.date(from: DateComponents(year: 2025, month: 3, day: 1))!

        XCTAssertEqual(NoteListLogic.dateLabel(thisYear, now: now, calendar: calendar), "12/8")
        XCTAssertEqual(NoteListLogic.dateLabel(lastYear, now: now, calendar: calendar), "2025/3/1")
    }
}

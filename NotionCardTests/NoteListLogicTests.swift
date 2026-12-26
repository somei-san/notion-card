import NoteStore
import NotionKit
import XCTest
@testable import NotionCard

final class NoteListLogicTests: XCTestCase {
    private func note(_ id: String, tags: [String] = [], preview: [PreviewLine] = [], title: String = "t",
        created: Date = Date(), edited: Date = Date()) -> NoteSummary {
        NoteSummary(
            id: id,
            title: title,
            url: nil,
            createdTime: created,
            lastEditedTime: edited,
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

    func testSortNotes() {
        func day(_ n: Double) -> Date { Date(timeIntervalSince1970: n * 86400) }
        let notes = [
            note("a", title: "メモ10", created: day(1), edited: day(9)),
            note("b", title: "", created: day(3), edited: day(8)),
            note("c", title: "メモ2", created: day(2), edited: day(7)),
            note("d", title: "メモ2", created: day(2), edited: day(6)),
        ]

        XCTAssertEqual(NoteListLogic.sorted(notes.reversed(), by: .lastEdited).map(\.id), ["a", "b", "c", "d"])
        XCTAssertEqual(NoteListLogic.sorted(notes, by: .created).map(\.id), ["b", "c", "d", "a"], "同じ日時なら更新が新しい順")
        XCTAssertEqual(NoteListLogic.sorted(notes, by: .title).map(\.id), ["c", "d", "a", "b"], "数字は大きさで比べ、無題は最後")
    }

    func testManualOrderPutsNewNotesFirst() {
        let notes = ["a", "b", "c", "d"].enumerated().map {
            note($0.element, edited: Date(timeIntervalSince1970: Double(-$0.offset)))
        }
        XCTAssertEqual(
            NoteListLogic.sorted(notes, by: .manual, manualOrder: ["c", "消えたノート", "a"]).map(\.id), ["b", "d", "c", "a"],
            "並べていないものは、更新が新しい順で先頭"
        )
    }

    func testReorderingFilteredNotesKeepsOthersInPlace() {
        XCTAssertEqual(NoteListLogic.merging(["d", "b"], into: ["a", "b", "c", "d"]), ["a", "d", "c", "b"])
        XCTAssertEqual(NoteListLogic.merging(["b", "x"], into: ["a", "b"]), ["a", "b", "x"])
    }

    func testHeadlineFallsBackToBody() {
        XCTAssertEqual(NoteListLogic.headline(note("a", preview: [.text("本文")])), "t")
        XCTAssertEqual(NoteListLogic.headline(note("a", preview: [.text(""), .toDo("牛乳", checked: false)], title: "")), "牛乳")
        XCTAssertEqual(NoteListLogic.headline(note("a", title: "")), "無題")
    }

    func testSortTagsByRecentSelection() {
        let options = ["料理", "筋トレ", "旅行"].map { SelectOption(id: nil, name: $0, color: .green) }

        XCTAssertEqual(NoteListLogic.sortedTags(options, by: .notion, recent: ["旅行"]).map(\.name), ["料理", "筋トレ", "旅行"])
        XCTAssertEqual(
            NoteListLogic.sortedTags(options, by: .recent, recent: ["旅行", "消えたタグ", "料理"]).map(\.name),
            ["旅行", "料理", "筋トレ"], "まだ選んでいないタグは後ろ。無くなったタグは出さない"
        )
    }

    func testTagCounts() {
        let notes = [note("a", tags: ["料理"]), note("b", tags: ["買い物", "料理"])]
        XCTAssertEqual(NoteListLogic.tagCounts(notes, propertyID: "tag"), ["料理": 2, "買い物": 1])
        XCTAssertTrue(NoteListLogic.tagCounts(notes, propertyID: nil).isEmpty)
    }

    func testColumnsBalanceByEstimatedHeight() {
        let tall = note("tall", preview: Array(repeating: .text("長い行です。長い行です。長い行です。"), count: 8))
        let shorts = (1...3).map { note("s\($0)") }

        let columns = NoteListLogic.columns([tall] + shorts, count: 2, tagPropertyID: "tag", maxLines: 6)

        XCTAssertEqual(columns[0].map(\.id), ["tall"], "背の高いカードの隣に短いカードが並ぶ")
        XCTAssertEqual(columns[1].map(\.id), ["s1", "s2", "s3"])
    }

    func testColumnsKeepOrderWithinEachColumn() {
        let notes = (1...6).map { note("n\($0)") }
        func ids(_ count: Int) -> [[String]] {
            NoteListLogic.columns(notes, count: count, tagPropertyID: nil, maxLines: 6).map { $0.map(\.id) }
        }
        XCTAssertEqual(ids(1), [["n1", "n2", "n3", "n4", "n5", "n6"]])
        XCTAssertEqual(ids(2), [["n1", "n3", "n5"], ["n2", "n4", "n6"]])
        XCTAssertEqual(ids(3), [["n1", "n4"], ["n2", "n5"], ["n3", "n6"]])
    }

    func testColumnCountFollowsWidth() {
        XCTAssertEqual(NoteListLogic.columnCount(width: 0, layout: .grid), 2, "幅が分かる前")
        XCTAssertEqual(NoteListLogic.columnCount(width: 440, layout: .grid), 2, "iPhone")
        XCTAssertEqual(NoteListLogic.columnCount(width: 744, layout: .grid), 3, "iPad miniの縦")
        XCTAssertEqual(NoteListLogic.columnCount(width: 1366, layout: .grid), 5, "13インチの横")
        XCTAssertEqual(NoteListLogic.columnCount(width: 1366, layout: .stack), 1)
    }

    func testLongBodiesCountOnlyShownLines() {
        func height(_ count: Int) -> Double {
            let body = Array(repeating: PreviewLine.text("短い行"), count: count)
            return NoteListLogic.estimatedHeight(note("a", preview: body), tagPropertyID: nil, maxLines: 6)
        }
        XCTAssertLessThan(height(5), height(6))
        XCTAssertEqual(height(6), height(13), "切れて見えない分は数えない")
    }

    func testCardLinesPutOpenToDosFirst() {
        let milk = PreviewLine.toDo("牛乳", checked: true), egg = PreviewLine.toDo("卵", checked: false)
        let rice = PreviewLine.toDo("米", checked: false)
        XCTAssertEqual(NoteListLogic.cardLines([milk, egg, rice], openToDosFirst: true), [egg, rice, milk])
        XCTAssertEqual(NoteListLogic.cardLines([milk, egg, rice], openToDosFirst: false), [milk, egg, rice])
        XCTAssertEqual(
            NoteListLogic.cardLines([.text("買う物"), milk, egg], openToDosFirst: true), [.text("買う物"), milk, egg],
            "文章のあるノートは本文の順のまま"
        )
    }

    func testCutsOnlyBodiesLongerThanTheLimit() {
        let limit = PreviewMetrics.height(lines: 6)
        XCTAssertFalse(FadingCutLayout.fit(contentHeight: PreviewMetrics.height(lines: 5), maxLines: 6).isCut)
        XCTAssertFalse(FadingCutLayout.fit(contentHeight: limit + 4, maxLines: 6).isCut, "行が少し高いだけなら切らない")
        let long = FadingCutLayout.fit(contentHeight: PreviewMetrics.height(lines: 7), maxLines: 6)
        XCTAssertTrue(long.isCut)
        XCTAssertEqual(long.height, limit)

        // 文字を大きくしていても、同じ行数で切る
        let large = PreviewMetrics.height(lines: 6, fontSize: 18)
        XCTAssertGreaterThan(large, limit)
        XCTAssertFalse(FadingCutLayout.fit(contentHeight: large, maxLines: 6, fontSize: 18).isCut)
    }

    func testBlankNote() {
        XCTAssertTrue(NoteListLogic.isBlank(note("a", title: "")))
        XCTAssertTrue(NoteListLogic.isBlank(note("a", preview: [.text(" "), .toDo("", checked: false)], title: "")))
        XCTAssertFalse(NoteListLogic.isBlank(note("a", preview: [.text("本文")], title: "")))
        XCTAssertFalse(NoteListLogic.isBlank(note("a", title: "t")))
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

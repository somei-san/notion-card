import NoteStore
import NotionKit
import XCTest
@testable import NotionCard

final class NoteListLogicTests: XCTestCase {
    private func note(_ id: String, tags: [String] = [], preview: [PreviewLine] = [], title: String = "t") -> NoteSummary {
        NoteSummary(
            id: id,
            title: title,
            url: nil,
            createdTime: Date(),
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

    func testColumnsBalanceByEstimatedHeight() {
        let tall = note("tall", preview: Array(repeating: .text("長い行です。長い行です。長い行です。"), count: 8))
        let shorts = (1...4).map { note("s\($0)") }

        let columns = NoteListLogic.columns([tall] + shorts, tagPropertyID: "tag")

        XCTAssertEqual(columns.left.map(\.id), ["tall"], "背の高いカードの隣に短いカードが並ぶ")
        XCTAssertEqual(columns.right.map(\.id), ["s1", "s2", "s3", "s4"])
    }

    func testColumnsKeepOrderWithinEachColumn() {
        let notes = (1...6).map { note("n\($0)") }
        let columns = NoteListLogic.columns(notes, tagPropertyID: nil)
        XCTAssertEqual(columns.left.map(\.id), ["n1", "n3", "n5"])
        XCTAssertEqual(columns.right.map(\.id), ["n2", "n4", "n6"])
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

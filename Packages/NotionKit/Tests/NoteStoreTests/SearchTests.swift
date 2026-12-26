import NotionKit
import XCTest
@testable import NoteStore

final class SearchTests: XCTestCase {
    private var directory: URL!
    private var notion: FakeNotion!
    private var store: NoteStore!
    private var engine: SyncEngine!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        // 読みは環境で変わらないよう、決めたものを返す
        store = try NoteStore(url: directory.appendingPathComponent("notes.sqlite"), searchIndex: SearchIndex(reader: Self.reader))
        notion = FakeNotion()
        engine = SyncEngine(
            client: NotionClient(
                tokenProvider: StaticTokenProvider("ntn_test"),
                transport: notion,
                rateLimiter: RateLimiter(minimumInterval: .zero),
                sleep: { _ in }
            ),
            store: store
        )
        notion.pages = [
            .init(id: "p1", title: "鶏むね肉の低温調理", lastEdited: "2026-12-18T10:00:00.000Z"),
            .init(id: "p2", title: "買い物リスト", lastEdited: "2026-12-17T10:00:00.000Z"),
            .init(id: "p3", title: "Readable Code", lastEdited: "2026-12-16T10:00:00.000Z"),
        ]
        notion.setBody("p1", [.init(id: "a", type: "paragraph", text: "63℃で90分。氷水で冷やして冷蔵庫へ。")])
        notion.setBody("p2", [.init(id: "b", type: "to_do", text: "鶏むね肉 1kg"), .init(id: "c", type: "to_do", text: "卵")])
        notion.setBody("p3", [.init(id: "d", type: "paragraph", text: "100% 名前に情報を詰め込む")])
        try await engine.sync(dataSourceID: "ds-1")
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testFindsTitleAndBody() async throws {
        let results = try await store.search(dataSourceID: "ds-1", query: "鶏むね肉")
        XCTAssertEqual(results.map(\.id), ["p1", "p2"], "タイトルでも本文でも、新しい順")
        XCTAssertNil(results[0].snippet, "タイトルだけに見つかったときは本文の行を出さない")
        XCTAssertEqual(results[1].snippet, "鶏むね肉 1kg")
    }

    func testFindsOneCharacter() async throws {
        let results = try await store.search(dataSourceID: "ds-1", query: "卵")
        XCTAssertEqual(results.map(\.id), ["p2"])
    }

    func testAllTermsMustMatchAndCaseIsIgnored() async throws {
        let both = try await store.search(dataSourceID: "ds-1", query: "readable　名前")
        XCTAssertEqual(both.map(\.id), ["p3"], "全角の空白でも区切る")
        let none = try await store.search(dataSourceID: "ds-1", query: "鶏むね肉 卵焼き")
        XCTAssertTrue(none.isEmpty)
    }

    func testSymbolsAreLiteral() async throws {
        let results = try await store.search(dataSourceID: "ds-1", query: "%")
        XCTAssertEqual(results.map(\.id), ["p3"])
    }

    func testIndexFollowsEditsAndDeletes() async throws {
        notion.pages[0].lastEdited = "2026-12-19T10:00:00.000Z"
        notion.pages[0].title = "鶏ハム"
        notion.pages.remove(at: 1)
        try await engine.sync(dataSourceID: "ds-1")

        let old = try await store.search(dataSourceID: "ds-1", query: "鶏むね肉")
        XCTAssertTrue(old.isEmpty, "変わったタイトルと消えたページは出ない")
        let renamed = try await store.search(dataSourceID: "ds-1", query: "鶏ハム")
        XCTAssertEqual(renamed.map(\.id), ["p1"])
    }

    func testSnippetTrimsLongLines() {
        let body = String(repeating: "あ", count: 80) + "目印" + String(repeating: "い", count: 80)
        let snippet = SearchQuery.snippet(of: body, hits: [80..<82])
        XCTAssertTrue(snippet.text.hasPrefix("…") && snippet.text.hasSuffix("…"))
        XCTAssertEqual(snippet.hits.map { Self.cut(snippet.text, $0) }, ["目印"])
    }

    // MARK: - 表記の違いと打ち間違い

    func testIgnoresKanaAndReadingDifferences() async throws {
        for query in ["とりむねにく", "トリムネ", "鳥胸肉"] {
            let results = try await search(query)
            XCTAssertEqual(Set(results.map(\.id)), ["p1", "p2"], query)
        }
        let readings = try await search("トリムネ")
        XCTAssertFalse(readings[0].isNear)
        XCTAssertEqual(hits(in: readings.first { $0.id == "p1" }), ["鶏むね肉"], "読みで見つけた言葉の全体に色を付ける")
        let otherKanji = try await search("鳥胸肉")
        XCTAssertTrue(otherKanji.allSatisfy(\.isNear), "読みが同じだけの別の漢字は、近い言葉として出す")

        for query in ["たまご", "タマゴ", "玉子"] {
            let results = try await search(query)
            XCTAssertTrue(results.contains { $0.id == "p2" }, query)
        }
    }

    func testIgnoresLongVowelsAndSmallKana() async throws {
        await addRamen()
        for query in ["らーめん", "らめん", "ラアメン", "チャーシユー", "ﾗｰﾒﾝ"] {
            let results = try await search(query)
            XCTAssertEqual(results.first?.id, "r", query)
        }
        let results = try await search("らめん")
        XCTAssertEqual(hits(in: results.first), ["ラーメン"])
    }

    func testFindsTypos() async throws {
        await addRamen()
        for query in ["チャーシヤ", "ちゃあしゅー", "スケジェール", "readble", "図書感"] {
            let results = try await search(query)
            XCTAssertEqual(results.first?.isNear, true, query)
        }
        let short = try await search("卯")
        XCTAssertTrue(short.isEmpty, "短い言葉は補わない")
        let number = try await search("20261")
        XCTAssertTrue(number.isEmpty, "数字は補わない")
    }

    func testExactMatchesComeBeforeNearOnes() async throws {
        notion.pages.append(.init(id: "old", title: "スケジュール", lastEdited: "2026-12-01T10:00:00.000Z"))
        notion.pages.append(.init(id: "new", title: "スケジェール", lastEdited: "2026-12-19T10:00:00.000Z"))
        try await engine.sync(dataSourceID: "ds-1")
        let results = try await search("スケジュール")
        XCTAssertEqual(results.map(\.id), ["old", "new"])
        XCTAssertEqual(results.map(\.isNear), [false, true])
    }

    func testSplitsAtNo() async throws {
        notion.pages.append(.init(id: "e", title: "展示会 会場レイアウトの相談", lastEdited: "2026-12-19T10:00:00.000Z"))
        try await engine.sync(dataSourceID: "ds-1")
        let results = try await search("展示会のレイアウト")
        XCTAssertEqual(results.map(\.id), ["e"])
        XCTAssertFalse(results[0].isNear)
        XCTAssertEqual(hits(in: results[0]), ["展示会", "レイアウト"])
    }

    #if canImport(Darwin)
    /// iPhoneの辞書で付ける、本物の読み。
    func testSystemReadings() {
        for (text, kana) in [("牛乳", "ぎゅうにゅう"), ("卵", "たまご"), ("図書館", "としょかん"), ("会議", "かいぎ")] {
            XCTAssertEqual(SearchReading.system(text).map(\.kana).joined(), kana)
        }
        let line = SearchLine.lines(title: "", body: "明日は牛乳を買う", reader: SearchReading.system)[1]
        let term = SearchTerm("ぎゅうにゅう", reader: SearchReading.system)!
        XCTAssertEqual(line.find(term)?.hits, [3..<5])
    }

    /// 1,000件のノートに読みを付けて探しても、待たされない（1件300文字）。
    func testManyNotes() async {
        let body = String(repeating: "明日の会議で図書館の予約を確認する。スケジュールも共有する。\n", count: 10)
        let documents = (0..<1000).map { SearchDocument(id: "\($0)", title: "会議のメモ \($0)", body: body + "\($0)") }
        let index = SearchIndex()
        let clock = ContinuousClock()
        let prepared = await clock.measure { await index.prepare(documents) }
        let searched = await clock.measure { _ = await index.matches(documents, query: "すけじぇーるひょう", limit: 200) }
        print("検索の速さ：読み \(prepared)、探す \(searched)")
        XCTAssertLessThan(prepared, .seconds(30))
        XCTAssertLessThan(searched, .seconds(10))
    }
    #endif

    private func search(_ query: String) async throws -> [SearchResult] {
        try await store.search(dataSourceID: "ds-1", query: query)
    }

    private func addRamen() async {
        notion.pages.append(.init(id: "r", title: "ラーメンとチャーシュー", lastEdited: "2026-12-10T10:00:00.000Z"))
        notion.setBody("r", [.init(id: "r1", type: "paragraph", text: "スケジュールは2026年、図書館で確認")])
        _ = try? await engine.sync(dataSourceID: "ds-1")
    }

    private func hits(in result: SearchResult?) -> [String] {
        result.map { result in result.titleHits.map { Self.cut(result.note.title, $0) } } ?? []
    }

    private static func cut(_ text: String, _ range: Range<Int>) -> String {
        String(text[String.Index(utf16Offset: range.lowerBound, in: text) ..< String.Index(utf16Offset: range.upperBound, in: text)])
    }

    private static let reader: SearchReading.Reader = { text in
        let words = ["鶏むね肉": "とりむねにく", "鳥胸肉": "とりむねにく", "卵": "たまご", "玉子": "たまご", "図書館": "としょかん"]
        var found: [SearchReading.Word] = []
        for (word, kana) in words {
            var start = text.startIndex
            while let range = text.range(of: word, range: start..<text.endIndex) {
                found.append(.init(range: range.lowerBound.utf16Offset(in: text) ..< range.upperBound.utf16Offset(in: text), kana: kana))
                start = range.upperBound
            }
        }
        return found.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    /// トグルの中身やコールアウトも本文として探せる（M8）。
    func testFindsTextInsideToggleAndCallout() async throws {
        notion.pages.append(.init(id: "p4", title: "カレー", lastEdited: "2026-12-19T10:00:00.000Z"))
        notion.setBody("p4", [
            .init(id: "t", type: "toggle", text: "作り方", children: [
                .init(id: "t1", type: "to_do", text: "玉ねぎを飴色に炒める"),
            ]),
            .init(id: "c", type: "callout", text: "ルーは火を止めてから"),
        ])
        try await engine.sync(dataSourceID: "ds-1")

        let inToggle = try await store.search(dataSourceID: "ds-1", query: "飴色")
        XCTAssertEqual(inToggle.map(\.id), ["p4"])
        let inCallout = try await store.search(dataSourceID: "ds-1", query: "火を止めて")
        XCTAssertEqual(inCallout.map(\.id), ["p4"])

        let blocks = try await store.blocks(pageID: "p4")
        guard case .toggle = blocks[0].block.content else { return XCTFail("トグルのはず") }
        XCTAssertEqual(blocks[0].children.map(\.block.id), ["t1"], "トグルの中身も保存する")

        let notes = try await store.notes(dataSourceID: "ds-1")
        XCTAssertEqual(notes.first { $0.id == "p4" }?.preview, [.text("作り方"), .text("ルーは火を止めてから")])
    }
}

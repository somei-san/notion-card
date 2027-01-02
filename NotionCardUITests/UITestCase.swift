import XCTest

/// 画面のテストの土台。見本のデータと偽のNotion（NotionCard/Testing）でアプリを起動する。
///
/// 通らない経路：本物のNotion API、Keychain、Face ID、Notionアプリを開くこと、バックグラウンド更新。
@MainActor
class UITestCase: XCTestCase {
    lazy var app = XCUIApplication()

    /// アプリの保存先。テストごとに新しく作り、起動し直しても同じものを渡す。
    private let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("ui-\(UUID().uuidString)", isDirectory: true)

    // async にすると、落ちて途中でやめるときにテストのプロセスごと止まり、やり直しも効かなくなる
    override func setUpWithError() throws {
        continueAfterFailure = false
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let run = testRun, run.failureCount > 0 { Self.saveFailedScreen(name) }
        try? FileManager.default.removeItem(at: directory)
    }

    /// 落ちたときの画面を、CIの成果物に残す。
    private nonisolated static func saveFailedScreen(_ testName: String) {
        guard let output = ProcessInfo.processInfo.environment["SNAPSHOT_OUTPUT"] else { return }
        let folder = URL(fileURLWithPath: output, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let test = testName.filter { $0.isLetter || $0.isNumber }
        let image = MainActor.assumeIsolated { SnapshotImage(XCUIScreen.main.screenshot().image)?.pngData() }
        try? image?.write(to: folder.appendingPathComponent("failed-\(test).png"))
    }

    enum Start {
        /// 接続済みで、見本のデータベースが2つある
        case ready
        /// まだ接続していない
        case fresh
    }

    /// 起動する。起動中なら終わらせてから起動し直す（保存した内容は残る）。
    func launch(_ start: Start = .ready, offline: Bool = false, dark: Bool = false, share: String? = nil) {
        if app.state != .notRunning { app.terminate() }
        app.launchArguments = ["-uiTesting", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        if start == .fresh { app.launchArguments.append("-uiTestingFresh") }
        if offline { app.launchArguments.append("-uiTestingOffline") }
        if dark { app.launchArguments.append("-uiTestingDark") }
        if let share { app.launchArguments += ["-uiTestingShare", share] }
        app.launchEnvironment = [
            "UITEST_DIRECTORY": directory.path,
            "TZ": "Asia/Tokyo",
            // システムのログを写さない。写すと、読むのが遅れたときにアプリが待たされる
            "OS_ACTIVITY_DT_MODE": "NO",
        ]
        app.launch()
    }

    // MARK: - 偽のNotion

    typealias JSON = [String: Any]
    private var notionFile: URL { directory.appendingPathComponent("notion.json") }

    func notion() -> JSON {
        guard let data = try? Data(contentsOf: notionFile) else { return [:] }
        return (try? JSONSerialization.jsonObject(with: data) as? JSON) ?? [:]
    }

    /// Notionにある本文の1行。
    struct NotionLine: Equatable {
        var id: String
        var type: String
        var text: String
        var checked: Bool
    }

    func notionLines(of pageID: String) -> [NotionLine] {
        let blocks = (notion()["children"] as? [String: [JSON]])?[pageID] ?? []
        return blocks.map { block in
            let type = block["type"] as? String ?? ""
            let content = block[type] as? JSON ?? [:]
            let text = (content["rich_text"] as? [JSON] ?? []).compactMap { $0["plain_text"] as? String }.joined()
            return NotionLine(id: block["id"] as? String ?? "", type: type, text: text, checked: content["checked"] as? Bool ?? false)
        }
    }

    /// Notionにある行の、文字ごとの装飾（「太字:朝」「リンク(https://…):朝」のように書く）。装飾の無い文字は入れない。
    func notionStyles(of pageID: String, lineID: String) -> [String] {
        let blocks = (notion()["children"] as? [String: [JSON]])?[pageID] ?? []
        guard let block = blocks.first(where: { $0["id"] as? String == lineID }), let type = block["type"] as? String,
              let items = (block[type] as? JSON)?["rich_text"] as? [JSON] else { return [] }
        return items.compactMap { item in
            let annotations = item["annotations"] as? JSON ?? [:]
            var styles: [String] = []
            if annotations["bold"] as? Bool == true { styles.append("太字") }
            if let color = annotations["color"] as? String, color != "default" { styles.append(color) }
            if let url = ((item["text"] as? JSON)?["link"] as? JSON)?["url"] as? String { styles.append("リンク(\(url))") }
            return styles.isEmpty ? nil : styles.joined(separator: " ") + ":" + (item["plain_text"] as? String ?? "")
        }
    }

    /// Notionでのタグの並び。
    func notionTagOrder() -> [String] {
        let source = (notion()["data_sources"] as? [JSON])?.first { $0["id"] as? String == "notes" }
        let tag = (source?["properties"] as? JSON)?["タグ"] as? JSON
        return ((tag?["multi_select"] as? JSON)?["options"] as? [JSON] ?? []).compactMap { $0["name"] as? String }
    }

    /// Notionでのタグの色。
    func notionTagColors() -> [String: String] {
        let source = (notion()["data_sources"] as? [JSON])?.first { $0["id"] as? String == "notes" }
        let tag = (source?["properties"] as? JSON)?["タグ"] as? JSON
        let options = (tag?["multi_select"] as? JSON)?["options"] as? [JSON] ?? []
        return options.reduce(into: [:]) { colors, option in
            if let name = option["name"] as? String { colors[name] = option["color"] as? String }
        }
    }

    struct NotionPage {
        var id: String
        var title: String
        var tags: [String]
    }

    func notionPages() -> [NotionPage] {
        (notion()["pages"] as? [JSON] ?? []).filter { $0["in_trash"] as? Bool != true }.map { page in
            let values = (page["properties"] as? JSON ?? [:]).values.compactMap { $0 as? JSON }
            return NotionPage(
                id: page["id"] as? String ?? "",
                title: values.flatMap { $0["title"] as? [JSON] ?? [] }.compactMap { $0["plain_text"] as? String }.joined(),
                tags: values.flatMap { $0["multi_select"] as? [JSON] ?? [] }.compactMap { $0["name"] as? String }
            )
        }
    }

    /// Notion側で行を書き換えたことにする。アプリを終わらせてから呼ぶ（動いている間は、アプリが上書きする）。
    func rewriteInNotion(pageID: String, lineID: String, to text: String) throws {
        var state = notion()
        var children = try XCTUnwrap(state["children"] as? [String: [JSON]])
        var blocks = try XCTUnwrap(children[pageID])
        let index = try XCTUnwrap(blocks.firstIndex { $0["id"] as? String == lineID })
        let type = try XCTUnwrap(blocks[index]["type"] as? String)
        var content = try XCTUnwrap(blocks[index][type] as? JSON)
        var item = try XCTUnwrap((content["rich_text"] as? [JSON])?.first)
        item["text"] = ["content": text]
        item["plain_text"] = text
        content["rich_text"] = [item]
        blocks[index][type] = content
        children[pageID] = blocks
        state["children"] = children
        var pages = try XCTUnwrap(state["pages"] as? [JSON])
        let page = try XCTUnwrap(pages.firstIndex { $0["id"] as? String == pageID })
        pages[page]["last_edited_time"] = "2024-12-20T00:00:00.000Z"
        state["pages"] = pages
        try JSONSerialization.data(withJSONObject: state).write(to: notionFile, options: .atomic)
    }

    /// Notionがこうなるまで待つ。送るのは書き終えて数秒たってから。
    func waitForNotion(
        _ what: String, timeout: TimeInterval = 20, file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool
    ) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTFail("Notionに届かない：\(what)", file: file, line: line)
    }

    // MARK: - 画面の操作

    func wait(_ element: XCUIElement, timeout: TimeInterval = 30, file: StaticString = #filePath, line: UInt = #line) {
        // waitForExistence は、もう出ていても1秒かかるので先に見る
        XCTAssertTrue(element.exists || element.waitForExistence(timeout: timeout), "出てこない：\(element)", file: file, line: line)
    }

    func waitToDisappear(_ element: XCUIElement, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(!element.exists || element.waitForNonExistence(timeout: timeout), "消えない：\(element)", file: file, line: line)
    }

    /// 中身がこうなるまで待つ。画面が開いた直後は、まだ空のことがある。
    /// 遅いMacでは、起動して最初の1回が15秒では足りないことがあった。
    func waitForValue(_ element: XCUIElement, _ value: String, file: StaticString = #filePath, line: UInt = #line) {
        wait(element, file: file, line: line)
        let matches = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: element)
        let result = XCTWaiter.wait(for: [matches], timeout: 30)
        XCTAssertEqual(result, .completed, "「\(value)」にならない：\(element.value ?? "")", file: file, line: line)
    }

    func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        wait(element, file: file, line: line)
        element.tap()
    }

    /// 動きが止まるまで待つ。一覧に戻る途中や、カードが並び替わる途中に押すと、隣のカードを押してしまう。
    func waitUntilStill(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        wait(element, file: file, line: line)
        var last = element.frame
        for _ in 0..<20 {
            Thread.sleep(forTimeInterval: 0.5)
            let now = element.exists ? element.frame : .null
            if now == last, element.isHittable { return }
            last = now
        }
        XCTFail("動きが止まらない：\(element)", file: file, line: line)
    }

    func button(containing text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// 一覧のカード。
    func card(_ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    /// 本文の書ける行。
    func textLine(_ text: String) -> XCUIElement {
        app.textViews.matching(NSPredicate(format: "value CONTAINS %@", text)).firstMatch
    }

    var titleField: XCUIElement { app.textViews["タイトル"] }

    func openNote(_ title: String) {
        let card = self.card(title)
        waitUntilStill(card)
        card.tap()
        waitForValue(titleField, title)
    }

    func goBack() {
        app.navigationBars.buttons.firstMatch.tap()
    }

    func backToList() {
        goBack()
        wait(app.buttons["新しいノート"])
    }

    /// 本文の最後に行を足して、書き始める。
    func startNewLine() {
        tap(app.buttons["続きを書く"])
        waitForKeyboard()
    }

    func waitForKeyboard() {
        wait(app.keyboards.firstMatch)
    }

    /// この入力欄にカーソルが入るまで待つ。
    func waitForFocus(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let focused = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasKeyboardFocus == true"), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [focused], timeout: 30), .completed, "カーソルが入らない", file: file, line: line)
    }

    /// カーソルのある行に打つ。
    func type(_ text: String) {
        // 行の種類が変わった直後などは、カーソルが入り直すまで少しかかる
        wait(app.descendants(matching: .textView).matching(NSPredicate(format: "hasKeyboardFocus == true")).firstMatch)
        app.typeText(text)
    }

    /// カーソルのある行の文字を全部選ぶ。書式のボタンが出るまで待つ。
    func selectAllText() {
        // 画面のキーボードが出た直後の1回目は、効かないことがある
        for _ in 0 ..< 3 {
            app.typeKey("a", modifierFlags: .command)
            if app.buttons["太字"].waitForExistence(timeout: 3) { return }
        }
        XCTFail("書式のボタンが出てこない")
    }

    func closeKeyboard() {
        tap(app.buttons["キーボードを閉じる"])
        waitToDisappear(app.keyboards.firstMatch)
    }
}

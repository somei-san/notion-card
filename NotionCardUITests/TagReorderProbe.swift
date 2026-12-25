import XCTest

/// 並べ替えが元に戻る原因を調べるためだけのもの。
final class TagReorderProbe: UITestCase {
    private var environment: [String: String] = [:]
    override var extraEnvironment: [String: String] { environment }

    /// 並べ替え画面のリストの行だけを見る（後ろの一覧にも同じ文字がある）
    private func row(_ name: String) -> XCUIElement {
        app.cells.containing(.staticText, identifier: name).firstMatch
    }

    private func order() -> [String] {
        ["#料理", "#買い物", "#仕事", "#読書"].compactMap { name -> (String, CGFloat)? in
            let text = row(name)
            return text.exists ? (name, text.frame.midY) : nil
        }.sorted { $0.1 < $1.1 }.map(\.0)
    }

    private func run(_ mode: String, animate: Bool, x: CGFloat, press: TimeInterval) {
        environment = ["PROBE_MODE": mode]
        if animate { environment["PROBE_ANIMATE"] = "1" }
        launch()
        tap(app.buttons["タグの一覧"])
        tap(app.buttons["並べ替え"])
        XCTAssertTrue(row("#料理").waitForExistence(timeout: 30))
        let before = order()
        let from = row("#料理").frame
        let to = row("#仕事").frame
        let width = app.frame.width
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let start = origin.withOffset(CGVector(dx: x < 0 ? width + x : x, dy: from.midY))
        let end = origin.withOffset(CGVector(dx: x < 0 ? width + x : x, dy: to.midY + 14))
        start.press(forDuration: press, thenDragTo: end, withVelocity: 150, thenHoldForDuration: 0.4)
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        let after = order()
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.lifetime = .keepAlways
        shot.name = "\(mode)-\(x)-\(press)"; add(shot)
        app.buttons["完了"].tap()
        RunLoop.current.run(until: Date().addingTimeInterval(4))
        print("PROBE mode=\(mode) animate=\(animate) x=\(x) press=\(press) before=\(before) from=\(from) to=\(to) after=\(after) notion=\(notionTagOrder())")
    }

    // 1つ落ちてもほかの結果が残るように分ける
    func test1HandleConstant() { run("constant", animate: true, x: -40, press: 0.2) }
    func test2RowLongPressConstant() { run("constant", animate: true, x: 90, press: 1.0) }
    func test3RowQuickConstant() { run("constant", animate: true, x: 90, press: 0.1) }
    func test4HandleBinding() { run("binding", animate: true, x: -40, press: 0.2) }
    func test5RowLongPressBinding() { run("binding", animate: true, x: 90, press: 1.0) }
    func test6RowLongPressNone() { run("none", animate: true, x: 90, press: 1.0) }
}

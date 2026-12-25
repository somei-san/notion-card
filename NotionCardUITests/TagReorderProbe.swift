import XCTest

/// 並べ替えが元に戻る原因を調べるためだけのもの。
final class TagReorderProbe: UITestCase {
    private var environment: [String: String] = [:]
    override var extraEnvironment: [String: String] { environment }

    private func order() -> [String] {
        ["#料理", "#買い物", "#仕事", "#読書"].compactMap { name -> (String, CGFloat)? in
            let text = app.staticTexts[name].firstMatch
            return text.exists ? (name, text.frame.midY) : nil
        }.sorted { $0.1 < $1.1 }.map(\.0)
    }

    private func run(_ mode: String, animate: Bool, x: CGFloat, press: TimeInterval) {
        environment = ["PROBE_MODE": mode]
        if animate { environment["PROBE_ANIMATE"] = "1" }
        launch()
        tap(app.buttons["タグの一覧"])
        tap(app.buttons["並べ替え"])
        let before = order()
        let from = app.staticTexts["#料理"].firstMatch.frame
        let to = app.staticTexts["#仕事"].firstMatch.frame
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
        print("PROBE mode=\(mode) animate=\(animate) x=\(x) press=\(press) before=\(before) after=\(after) notion=\(notionTagOrder())")
    }

    func testHandle() { for m in ["constant", "binding"] { for a in [true, false] { run(m, animate: a, x: -40, press: 0.2) } } }
    func testRow() { for m in ["constant", "binding", "none"] { for p in [0.1, 1.0] { run(m, animate: true, x: 90, press: p) } } }
}

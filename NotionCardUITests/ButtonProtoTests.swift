import XCTest

/// 見た目を比べる画像を撮るだけ（マージしない枝）。
final class ButtonProtoTests: UITestCase {
    private func shoot(_ name: String) {
        Thread.sleep(forTimeInterval: 1)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testShoot() {
        for mode in ["now", "text", "mix", "symbol"] {
            proto = mode
            launch(dark: true)
            wait(card("朝のトースト"))
            tap(app.buttons["タグの一覧"])
            wait(app.buttons["閉じる"])
            shoot("\(mode)-tags")
            tap(app.buttons["並べ替え"])
            wait(app.buttons["キャンセル"])
            shoot("\(mode)-reorder")
            tap(app.buttons["キャンセル"])
            tap(app.buttons["閉じる"])
            tap(app.buttons["設定"])
            wait(app.buttons["閉じる"])
            shoot("\(mode)-settings")
        }
    }
}

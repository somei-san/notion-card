import XCTest

/// 調査用（マージしない）
final class TraceTests: UITestCase {
    private func note(_ s: String) {
        guard let f = fopen("/tmp/cursor-trace.log", "a") else { return }
        fputs("######## \(s)\n", f); fclose(f)
    }
    private func check(_ text: String) {
        waitForNotion(text) { notionLines(of: "shopping").contains { $0.text == text } }
    }
    private func blank() {
        launch(); openNote("週末の買い物"); tap(app.buttons["項目を追加"]); waitForKeyboard()
    }
    func testA_blankReturn() { note("A"); blank(); type("\n"); note("A type"); type("出発は金曜"); check("出発は金曜") }
    func testB_blankReturnPause() { note("B"); blank(); type("\n"); sleep(6); note("B type"); type("出発は金曜"); check("出発は金曜") }
    func testC_blankNoReturn() { note("C"); blank(); note("C type"); type("出発は金曜"); check("出発は金曜") }
    /// 前からある道：書いた項目の後ろで改行 → 空のToDoでもう一度改行
    func testD_oldRoute() {
        note("D"); blank(); type("牛乳"); type("\n"); type("\n"); note("D type"); type("出発は金曜"); check("出発は金曜")
    }
    func testE_ascii() { note("E"); blank(); type("\n"); note("E type"); type("abcde"); check("abcde") }
}

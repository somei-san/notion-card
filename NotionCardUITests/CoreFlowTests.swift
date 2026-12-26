import XCTest

/// PRごとに確かめる、いちばんよく使う動線（読む・書く・チェックする）。
/// ほかの動線は MoreFlowTests にあり、夜に1回だけ回す。PRの待ち時間を延ばさないため、ここには足さない。
final class CoreFlowTests: UITestCase {
    /// 一覧 → タグで絞り込み → 全文 → 戻る
    func testReadNoteFilteredByTag() {
        launch()
        wait(card("週末の買い物"))

        tap(app.buttons["#料理"])
        waitToDisappear(card("週末の買い物"))
        openNote("基本のカレー")
        wait(textLine("にんじん 1本"))

        backToList()
        // 絞り込みは戻っても残る
        wait(card("朝のトースト"))
        XCTAssertFalse(card("週末の買い物").exists)
        tap(app.buttons["すべて"])
        wait(card("週末の買い物"))
    }

    /// 新しいノートを書く → 一覧に出る → Notionに届く → 起動し直しても読める
    func testWriteNewNote() throws {
        launch()
        wait(card("基本のカレー"))
        tap(app.buttons["新しいノート"])
        waitForKeyboard()
        type("夕飯の候補")
        wait(textLine("夕飯の候補"))
        type("\n")
        // 改行でできた行にカーソルが移るまで待つ（タイトル、1行目、2行目）
        waitForFocus(app.textViews.element(boundBy: 2))
        type("水餃子")
        wait(textLine("水餃子"))
        closeKeyboard()
        backToList()
        wait(card("夕飯の候補"))

        waitForNotion("新しいノート") {
            guard let page = notionPages().first(where: { $0.title == "夕飯の候補" }) else { return false }
            return notionLines(of: page.id).map(\.text) == ["夕飯の候補", "水餃子"]
        }

        launch(offline: true)
        openNote("夕飯の候補")
        wait(textLine("水餃子"))
    }

    /// 買い物リストにチェックを付ける → Notionに届く → 開き直しても付いている
    func testCheckToDo() {
        launch()
        openNote("週末の買い物")
        let milk = app.buttons["牛乳"]
        waitForValue(milk, "未完了")
        milk.tap()
        // 初めてチェックしたときだけ、並び順をNotionにも反映するか聞かれる
        let onlyInApp = button(containing: "このアプリの表示だけ")
        tap(onlyInApp)
        waitToDisappear(onlyInApp)
        wait(app.buttons["チェック済み 2件"])
        waitForValue(milk, "完了")
        waitForNotion("牛乳のチェック") {
            notionLines(of: "shopping").first { $0.id == "milk" }?.checked == true
        }

        goBack()
        openNote("週末の買い物")
        waitForValue(milk, "完了")
    }
}

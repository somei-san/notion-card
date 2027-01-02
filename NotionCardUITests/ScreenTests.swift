import XCTest

/// 各画面の見た目を、基準の画像と比べる（夜に1回）。画面を足したら、ここにも足す。
final class ScreenTests: UITestCase {
    /// 読む画面と設定（ライト）
    func testReading() {
        launch()
        wait(card("朝のトースト"))
        assertScreen("list")

        tap(app.buttons["#料理"])
        waitToDisappear(card("週末の買い物"))
        assertScreen("list-filtered")
        tap(app.buttons["すべて"])
        tap(app.buttons["タグの一覧"])
        wait(app.buttons["閉じる"])
        assertScreen("tag-list")
        tap(app.buttons["タグを編集"])
        tap(app.buttons["#仕事 の色"])
        waitUntilStill(app.buttons["色 青"])
        assertScreen("tag-edit")
        tap(app.buttons["キャンセル"])
        tap(app.buttons["閉じる"])

        openNote("基本のカレー")
        assertScreen("note")
        backToList()
        openNote("週末の買い物")
        assertScreen("checklist")
        backToList()

        // 書けない形式（太字・コールアウト・表・コード・画像など）
        openNote("定例の準備")
        assertScreen("blocks")
        app.swipeUp()
        assertScreen("blocks-bottom")
        backToList()

        tap(app.buttons["検索"])
        let field = app.searchFields.firstMatch
        tap(field)
        field.typeText("玉ねぎ")
        wait(button(containing: "基本のカレー"))
        // 日本語を打ったあとの変換候補の段と、キーボードの下の段は、回すたびに出方が変わる
        let screen = app.frame
        assertScreen("search", masking: [CGRect(x: 0, y: 530, width: screen.width, height: screen.height - 530)])
    }

    func testSettings() {
        launch()
        wait(card("朝のトースト"))
        tap(app.buttons["データベースを切り替え：ノート"])
        wait(app.buttons["データベースを追加"])
        assertScreen("database-switcher")
        tap(app.buttons["閉じる"])

        tap(app.buttons["設定"])
        let synced = app.staticTexts["最終同期"]
        wait(synced)
        assertScreen("database-settings", masking: [row(synced)])
        tap(app.buttons["アプリ全体"])
        wait(app.buttons["データベースを追加"])
        assertScreen("app-settings")

        // 文字を大きくすると、一覧も開いたノートも大きくなる（issue #142）
        let reset = app.buttons["初期値に戻す"]
        XCTAssertFalse(reset.isEnabled)
        app.sliders["文字の大きさ"].adjust(toNormalizedSliderPosition: 1)
        XCTAssertTrue(reset.isEnabled)
        tap(app.buttons["閉じる"])
        wait(card("朝のトースト"))
        assertScreen("home-large-text")
        openNote("定例の準備")
        assertScreen("detail-large-text")
        backToList()
        tap(app.buttons["設定"])
        tap(app.buttons["アプリ全体"])
        tap(reset)
        XCTAssertFalse(reset.isEnabled)
    }

    /// 初めてチェックしたときの説明
    func testCheckExplanation() {
        launch()
        openNote("週末の買い物")
        tap(app.buttons["牛乳"])
        wait(button(containing: "このアプリの表示だけ"))
        assertScreen("check-explanation")
    }

    /// 初回の接続からデータベースの追加まで
    func testSetup() {
        launch(.fresh)
        let token = app.secureTextFields.firstMatch
        wait(token)
        assertScreen("connect")
        tap(token)
        token.typeText("demo-token")
        tap(app.buttons["接続する"])
        wait(button(containing: "仕事メモ"))
        assertScreen("add-database")
    }

    /// 書いているとき：キーボードの上のバー、タグと日付の候補、カレンダー
    func testWriting() {
        launch()
        openNote("旅行の計画")
        startNewLine()
        type("持ち物")
        wait(textLine("持ち物"))
        assertScreen("writing", masking: [editedAt()])

        type(" #")
        wait(app.buttons["タグ 買い物 を付ける"])
        assertScreen("writing-tag", masking: [editedAt()])
        type(XCUIKeyboardKey.delete.rawValue)

        type("@")
        let today = button(containing: "今日")
        wait(today)
        // 右側の日付は毎日変わる
        assertScreen("writing-date", masking: [editedAt(), detail(of: today), detail(of: button(containing: "明日"))])
        type(XCUIKeyboardKey.delete.rawValue)
        closeKeyboard()
        backToList()

        openNote("定例の準備")
        let line = textLine("までに資料を出す")
        wait(line)
        line.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 30, dy: 10)).tap()
        let time = app.switches["時刻も入れる"]
        wait(time)
        assertScreen("calendar")
        // 行の右端にあるつまみを押す
        time.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: -20, dy: 0)).tap()
        wait(app.buttons["9時"])
        assertScreen("calendar-time", masking: [editedAt()])
    }

    /// 文字を選んでいるとき：書式のボタンと、文字の色
    func testFormatting() {
        launch()
        openNote("旅行の計画")
        startNewLine()
        type("持ち物")
        wait(textLine("持ち物"))
        selectAllText()
        tap(app.buttons["太字"])
        assertScreen("format", masking: [editedAt()])
        tap(app.buttons["文字の色"])
        tap(app.buttons["背景の色 黄"])
        assertScreen("format-color", masking: [editedAt()])
        tap(app.buttons["リンク"])
        wait(app.alerts.textFields.firstMatch)
        assertScreen("format-link", masking: [editedAt()])
    }

    /// 付けた装飾の見た目：コード（行の先頭と途中）と、日本語の斜体
    func testDecoratedText() {
        launch()
        openNote("旅行の計画")
        for (text, button) in [("npm install", "コード"), ("予約のメモ", "コード"), ("海辺の宿 inn", "斜体")] {
            startNewLine()
            type(text)
            wait(textLine(text))
            selectAllText()
            tap(app.buttons[button])
            closeKeyboard()
        }
        assertScreen("decorated", masking: [editedAt()])
    }

    /// コールアウトの絵文字と色を選ぶ画面
    func testCalloutLook() {
        launch()
        openNote("定例の準備")
        tap(app.buttons["コールアウトの絵文字と色"])
        wait(app.buttons["色 緑"])
        assertScreen("callout-look", masking: [editedAt()])
    }

    /// 共有ボタンから出る小さな画面
    func testShare() {
        launch(share: "page")
        wait(app.staticTexts["基本のカレーの作り方"])
        tap(app.buttons["share-tag-料理"])
        assertScreen("share-page")

        launch(share: "photo")
        tap(app.buttons["入れる先：新しいノート"])
        wait(app.textFields["ノートを探す"])
        assertScreen("share-destination")
        tap(app.buttons["share-note-基本のカレー"])
        wait(app.buttons["入れる先：基本のカレー"])
        assertScreen("share-photo")
    }

    func testTagPicker() {
        launch()
        openNote("基本のカレー")
        tap(app.buttons["タグ：料理"])
        wait(app.buttons["#買い物"])
        assertScreen("tag-picker")
    }

    /// 同期できないときと、Notionの内容に合わせたとき
    func testSyncProblems() throws {
        launch()
        wait(card("朝のトースト"))
        waitForLocalCopy()

        launch(offline: true)
        let synced = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", "同期できていません")).firstMatch
        wait(synced)
        assertScreen("list-offline", masking: [row(synced)])
        app.terminate()

        try makeConflict()
        assertScreen("list-merged")
        openNote("旅行の計画")
        let banner = button(containing: "合わせる前の自分の文章を見る")
        wait(banner)
        assertScreen("note-merged")
        banner.tap()
        let label = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "本文を書き換えた")).firstMatch
        wait(label)
        assertScreen("kept-text", masking: [row(label)])
    }

    func testDark() {
        launch(dark: true)
        wait(card("朝のトースト"))
        assertScreen("list-dark")
        openNote("基本のカレー")
        assertScreen("note-dark")
        backToList()
        openNote("週末の買い物")
        assertScreen("checklist-dark")
    }

    // MARK: -

    /// 本文を端末に取り込み終わるまで待つ。最後に取り込むのは、いちばん古いノート。
    private func waitForLocalCopy() {
        openNote("朝のトースト")
        wait(textLine("バターは焼く前にぬる"))
        backToList()
    }

    /// タイトルの下の編集日時。書くと今の時刻に変わる。
    private func editedAt() -> CGRect {
        row(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "編集日時")).firstMatch)
    }

    /// その場所の、画面の幅いっぱいの行。
    private func row(_ element: XCUIElement) -> CGRect {
        let frame = element.frame
        return CGRect(x: 0, y: frame.minY - 2, width: app.frame.width, height: frame.height + 4)
    }

    /// 候補の行の右側。
    private func detail(of element: XCUIElement) -> CGRect {
        let frame = element.frame
        return CGRect(x: frame.midX, y: frame.minY + 2, width: frame.width / 2, height: frame.height - 4)
    }
}

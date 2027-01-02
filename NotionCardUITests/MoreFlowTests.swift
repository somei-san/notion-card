import XCTest

/// 夜に1回だけ確かめる動線。CoreFlowTests と ScreenTests はPRごとに回る。
final class MoreFlowTests: UITestCase {
    /// 短いノートの画面のいちばん下を押す → 書かずに閉じればNotionは変わらない → 書くと最後の行になる（issue #160）
    func testWriteBelowShortNote() {
        launch()
        openNote("読みたい本")
        let books = { self.notionLines(of: "books").map(\.text) }
        let before = books()
        let bottom = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.93))
        bottom.tap()
        waitForKeyboard()
        closeKeyboard()
        XCTAssertFalse(app.navigationBars.buttons["元に戻す"].exists, "書いていなければ、変えたことにしない")

        bottom.tap()
        waitForKeyboard()
        type("宇宙の話")
        // 先に閉じた空の行が残っていれば、ここで1行多くなる
        waitForNotion("足した行") { books() == before + ["宇宙の話"] }
        tap(app.navigationBars.buttons["元に戻す"])
        waitForNotion("足す前") { books() == before }
    }

    /// 初回：トークンを入れる → データベースを選ぶ → 絞り込みの項目を選ぶ → 一覧
    func testConnectAndAddDatabase() {
        launch(.fresh)
        let token = app.secureTextFields.firstMatch
        tap(token)
        token.typeText("wrong-token")
        tap(app.buttons["接続する"])
        wait(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "トークンが無効です")).firstMatch)

        // 伏せ字の欄は、押し直してから打つと前の文字が消える
        app.navigationBars.firstMatch.tap()
        token.tap()
        token.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12) + "demo-token")
        tap(app.buttons["接続する"])

        // マルチセレクトが2つあるので、選ぶまで終われない
        tap(button(containing: "仕事メモ"))
        let done = app.buttons["完了"]
        wait(done)
        XCTAssertFalse(done.isEnabled)
        tap(button(containing: "種類"))
        done.tap()
        wait(app.buttons["データベースを切り替え：仕事メモ"])
        wait(card("打ち合わせのメモ"))
    }

    /// 共有ボタンから：新しいノートにする、今あるノートの末尾に写真を足す
    func testShare() {
        launch(share: "page")
        tap(app.buttons["share-tag-料理"])
        tap(app.buttons["完了"])
        waitForNotion("共有したページ") {
            notionPages().contains { $0.title == "基本のカレーの作り方" && $0.tags == ["料理"] }
        }
        wait(card("基本のカレーの作り方"))

        launch(share: "photo")
        tap(app.buttons["入れる先：新しいノート"])
        tap(app.textFields["ノートを探す"])
        app.typeText("旅行")
        tap(app.buttons["share-note-旅行の計画"])
        wait(app.buttons["入れる先：旅行の計画"])
        tap(app.buttons["完了"])
        waitForNotion("足した写真") { notionLines(of: "trip").last?.type == "image" }
    }

    /// 本文：書き換える、行を足す、行頭の記法とAaで種類を変える、消す
    func testEditBody() {
        launch()
        openNote("読みたい本")
        startNewLine()
        type("- ")
        type("宇宙の話")
        wait(textLine("宇宙の話"))
        waitForNotion("足した箇条書き") {
            notionLines(of: "books").last.map { $0.type == "bulleted_list_item" && $0.text == "宇宙の話" } ?? false
        }

        tap(app.buttons["行の種類"])
        tap(button(containing: "見出し"))
        waitForNotion("見出しに変えた行") {
            notionLines(of: "books").last.map { $0.type == "heading_2" && $0.text == "宇宙の話" } ?? false
        }

        // 全部消してから、もう一度消すと行ごと消える
        type(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4))
        type(XCUIKeyboardKey.delete.rawValue)
        type(XCUIKeyboardKey.delete.rawValue)
        closeKeyboard()
        waitForNotion("消した行") { notionLines(of: "books").count == 2 }
        XCTAssertEqual(notionLines(of: "books").map(\.text), ["星の図鑑", "はじめての編み物"])
    }

    /// 「```」でコードを、「Aa」でコールアウトを作る。改行は枠の中で続き、空の行のあとの改行で枠の外へ出る
    func testWriteCodeAndCallout() {
        launch()
        openNote("読みたい本")
        startNewLine()
        type("```")
        type("a = 1")
        type("\n")
        type("#b")
        type("\n\n\n")
        type("next")
        waitForNotion("コードと、その下の行") {
            notionLines(of: "books").suffix(2).map { "\($0.type):\($0.text)" } == ["code:a = 1\n#b", "paragraph:next"]
        }

        tap(app.buttons["行の種類"])
        tap(button(containing: "コールアウト"))
        type("\n")
        type("second")
        type("\n\n")
        type("after")
        closeKeyboard()
        waitForNotion("コールアウトと、その下の行") {
            notionLines(of: "books").suffix(2).map { "\($0.type):\($0.text)" } == ["callout:next\nsecond", "paragraph:after"]
        }
    }

    /// 前からあるコールアウトを、押した所から書き直す
    func testEditCallout() {
        launch()
        openNote("定例の準備")
        let callout = textLine("会議室は3階")
        wait(callout)
        callout.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        waitForFocus(callout)
        type("!")
        closeKeyboard()
        waitForNotion("書き直したコールアウト") {
            notionLines(of: "meeting").contains { $0.type == "callout" && $0.text == "会議室は3階!" }
        }
    }

    /// コールアウトの絵文字を押して、絵文字と色を変える
    func testCalloutLook() {
        launch()
        openNote("定例の準備")
        tap(app.buttons["コールアウトの絵文字と色"])
        tap(app.buttons["🍜"])
        tap(app.buttons["色 緑"])
        waitForNotion("絵文字と色") {
            let blocks = (notion()["children"] as? [String: [JSON]])?["meeting"] ?? []
            let callout = blocks.first { $0["id"] as? String == "meeting-callout" }?["callout"] as? JSON
            return (callout?["icon"] as? JSON)?["emoji"] as? String == "🍜" && callout?["color"] as? String == "green_background"
        }
        XCTAssertTrue(app.buttons["🍜"].isSelected)
    }

    /// 箇条書きの字下げを上げ下げする。足したばかりの行は聞かずに、前からある行は確認してから動かし、続けて書ける
    func testShiftIndent() {
        launch()
        openNote("読みたい本")
        startNewLine()
        XCTAssertFalse(app.buttons["字下げする"].exists, "普通の行では出さない")
        type("- ")
        type("宇宙の話")
        tap(app.buttons["字下げする"])
        waitForNotion("字下げした行") { notionLines(of: "books-2").map(\.text) == ["宇宙の話"] }
        XCTAssertFalse(app.alerts.firstMatch.exists)
        type("と星")
        waitForNotion("続けて書いた文字") { notionLines(of: "books-2").map(\.text) == ["宇宙の話と星"] }

        tap(textLine("はじめての編み物"))
        waitForFocus(textLine("はじめての編み物"))
        tap(app.buttons["字下げする"])
        tap(app.alerts.buttons["キャンセル"])
        waitForFocus(textLine("はじめての編み物"))
        XCTAssertEqual(notionLines(of: "books").map(\.text), ["星の図鑑", "はじめての編み物"])
        tap(app.buttons["字下げする"])
        tap(app.alerts.buttons["動かす"])
        waitForNotion("中の行ごと字下げ") {
            notionLines(of: "books").map(\.text) == ["星の図鑑"] && notionLines(of: "books-1").map(\.text) == ["はじめての編み物"]
        }
        waitForFocus(textLine("はじめての編み物"))
        tap(app.buttons["字下げを戻す"])
        tap(app.alerts.buttons["動かす"])
        waitForNotion("元の字下げ") { notionLines(of: "books").map(\.text) == ["星の図鑑", "はじめての編み物"] }
        let moved = notionLines(of: "books").last?.id ?? ""
        waitForNotion("中の行も一緒") { notionLines(of: moved).map(\.text) == ["宇宙の話と星"] }
    }

    /// 戻す：打った文字、改行で足した行、消した行、チェックを、1つずつ戻す
    func testUndo() {
        launch()
        openNote("読みたい本")
        let undo = app.buttons["元に戻す"]
        XCTAssertFalse(undo.exists, "何も変えていなければ出さない")
        let books = { self.notionLines(of: "books").map(\.text) }
        tap(textLine("はじめての編み物"))
        waitForFocus(textLine("はじめての編み物"))
        XCTAssertFalse(undo.exists)

        type("\n")
        type("宇宙の話")
        waitForNotion("足した行") { books() == ["星の図鑑", "はじめての編み物", "宇宙の話"] }
        tapUntilGone(undo)
        waitForNotion("足す前") { books() == ["星の図鑑", "はじめての編み物"] }
        waitForFocus(textLine("はじめての編み物"))

        // 送り終えた行を消して、作り直す
        type("\n")
        type("海の話")
        waitForNotion("足した行") { books().last == "海の話" }
        type(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 3))
        waitForNotion("消した文字") { books().last == "" }
        tap(undo)
        waitForNotion("戻した文字") { books().last == "海の話" }
        closeKeyboard()
        XCTAssertTrue(undo.exists, "キーボードを閉じても戻せる")
        goBack()

        openNote("週末の買い物")
        let milk = app.buttons["牛乳"]
        waitForValue(milk, "未完了")
        milk.tap()
        let onlyInApp = button(containing: "このアプリの表示だけ")
        tap(onlyInApp)
        waitToDisappear(onlyInApp)
        waitForValue(milk, "完了")
        tap(undo)
        waitForValue(milk, "未完了")
        waitForNotion("戻したチェック") { notionLines(of: "shopping").first { $0.id == "milk" }?.checked == false }
        waitToDisappear(undo)
    }

    /// 打った文字は、間が空くと分けて戻るので、戻すものが無くなるまで押す。
    private func tapUntilGone(_ button: XCUIElement) {
        for _ in 0..<10 where button.exists { button.tap() }
        waitToDisappear(button)
    }

    /// 画像を足す：貼り付けると書いている行のすぐ下に入り、「戻す」で消える。「Aa」からは写真を選ぶ画面が開く
    func testAddImage() {
        launch()
        openNote("旅行の計画")
        let before = notionLines(of: "trip").map(\.type)
        let line = textLine("海の近く")
        tap(line)
        waitForFocus(line)
        UIPasteboard.general.image = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 200)).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 300, height: 200))
        }
        // ⌘V は、同じシミュレーターで2回目から届かないことがある。iPhoneでの操作と同じように、長く押して出るメニューから貼り付ける
        line.press(forDuration: 1)
        tap(app.descendants(matching: .any).matching(NSPredicate(format: "label IN %@", ["ペースト", "Paste"])).firstMatch)
        waitForNotion("貼り付けた画像") { notionLines(of: "trip").map(\.type).filter { $0 == "image" }.count == before.filter { $0 == "image" }.count + 1 }
        let types = notionLines(of: "trip").map(\.type)
        XCTAssertEqual(types.firstIndex(of: "image"), 1, "書いている行のすぐ下")
        wait(app.buttons["画像"])
        waitForFocus(line)

        // 閉じて読み直しても出る。「戻す」で消える
        closeKeyboard()
        wait(app.buttons["画像"])
        XCTAssertFalse(app.staticTexts["画像を読み込めませんでした"].exists)
        tap(app.buttons["元に戻す"])
        waitForNotion("元の本文") { notionLines(of: "trip").map(\.type) == before }

        // 「Aa」の「画像」で、写真を選ぶ画面が開く。やめると、書いていた行に戻る
        tap(line)
        waitForFocus(line)
        tap(app.buttons["行の種類"])
        tap(app.buttons["画像"])
        let cancel = app.buttons.matching(NSPredicate(format: "label IN %@", ["キャンセル", "Cancel", "閉じる"])).firstMatch
        tap(cancel)
        waitForFocus(line)
    }

    /// 本文の画像：長く押したメニューで消して、「戻す」で戻せる。下のすき間を押すと、そこに書ける
    func testDeleteImageAndWriteBelow() {
        launch()
        openNote("定例の準備")
        let photo = app.buttons["会場の写真"]
        let below = app.buttons["画像の下に書く"]
        for _ in 0 ..< 6 where !(below.exists && below.isHittable) { app.swipeUp() }
        waitUntilStill(photo)
        let before = notionLines(of: "meeting")
        func deletePhoto() {
            photo.press(forDuration: 1)
            tap(app.buttons["削除"])
            waitToDisappear(photo)
        }
        deletePhoto()
        tap(app.navigationBars.buttons["元に戻す"])
        wait(photo)
        XCTAssertEqual(notionLines(of: "meeting"), before)

        // すき間とメニューのどちらからでも書ける。空の行があれば、足さずにそこへ移る
        waitUntilStill(photo)
        below.tap()
        waitForKeyboard()
        type("席は6つ")
        waitForNotion("画像の下の文字") { notionLines(of: "meeting").map(\.text).last == "席は6つ" }
        XCTAssertEqual(notionLines(of: "meeting").count, before.count + 1)
        closeKeyboard()
        waitUntilStill(photo)
        photo.press(forDuration: 1)
        tap(app.buttons["下に文字を書く"])
        waitForFocus(textLine("席は6つ"))
        closeKeyboard()

        // 閉じると、Notionからも消える
        waitUntilStill(photo)
        deletePhoto()
        backToList()
        waitForNotion("消した画像") { !notionLines(of: "meeting").contains { $0.type == "image" } }
        XCTAssertEqual(notionLines(of: "meeting").count, before.count)
    }

    /// 段組みの中を書く：改行した行は同じ列に入り、列の先頭で消しても前の列とつながらない
    func testEditColumns() {
        launch()
        wait(card("基本のカレー"))
        tap(app.buttons["データベースを切り替え：ノート"])
        tap(button(containing: "仕事メモ"))
        openNote("打ち合わせのメモ")

        let left = textLine("会場を探す")
        wait(left)
        left.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.4)).tap()
        waitForFocus(left)
        type("\n")
        type("予約する")
        waitForNotion("左の列に足した行") {
            notionLines(of: "minutes-left").map(\.text) == ["会場を探す", "予約する"]
        }

        let right = textLine("案内を送る")
        right.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 1, dy: 10)).tap()
        waitForFocus(right)
        type(XCUIKeyboardKey.delete.rawValue)
        type("早めに")
        closeKeyboard()
        waitForNotion("右の列の行") { notionLines(of: "minutes-right").map(\.text) == ["早めに案内を送る"] }
        XCTAssertEqual(notionLines(of: "minutes-left").map(\.text), ["会場を探す", "予約する"])
        XCTAssertEqual(notionLines(of: "minutes").count, 2, "ページのすぐ下には足さない")
    }

    /// 文字の上下の余白を押しても、1回で書き始められる。書いている途中でも、1回でほかの行へ移れる
    func testOneTapStartsWriting() {
        launch()
        openNote("週末の買い物")
        // チェックボックスの高さが、行の高さと同じ。その右の、文字の上下の余白を押す
        func tapRow(_ name: String, _ y: CGFloat) {
            let box = app.buttons[name]
            wait(box)
            box.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: y)).withOffset(CGVector(dx: 60, dy: 0)).tap()
            let line = textLine(name)
            let focused = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasKeyboardFocus == true"), object: line)
            XCTAssertEqual(XCTWaiter.wait(for: [focused], timeout: 5), .completed, "「\(name)」の行の高さ \(y) を押しても、書き始められない")
        }
        tapRow("牛乳", 0.1)
        waitForKeyboard()
        tapRow("卵", 0.9)
        tapRow("食パン", 0.5)
        tapRow("牛乳", 0.02)
        tapRow("牛乳", 0.9)
        tapRow("卵", 0.1)
        closeKeyboard()
        tapRow("食パン", 0.9)
        waitForKeyboard()
    }

    /// キーボードが出ていないときも、ほかの行を書いているときも、押した文字の所にカーソルが付く（行や言葉の端に寄らない）
    func testTapPlacesCursorAtTouchedCharacter() {
        launch()
        openNote("旅行の計画")
        // 本文は16ptの全角なので、1文字の幅も16pt。文字と文字の境目を押す
        let line = textLine("海")
        func tapBody(after characters: CGFloat) {
            line.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 16 * characters, dy: 10)).tap()
            waitForFocus(line)
        }
        wait(line)
        tapBody(after: 7)
        type("1")
        waitForValue(line, "海の近くに泊ま1って、朝は市場へ行く。帰りに温泉にも寄りたい。")

        closeKeyboard()
        tapBody(after: 3)
        type("2")
        waitForValue(line, "海の近2くに泊ま1って、朝は市場へ行く。帰りに温泉にも寄りたい。")

        tap(titleField)
        waitForFocus(titleField)
        tapBody(after: 1)
        type("3")
        waitForValue(line, "海3の近2くに泊ま1って、朝は市場へ行く。帰りに温泉にも寄りたい。")
    }

    /// 文字を選んで、太字・色・リンクを付ける → Notionに届く → 続けて書ける
    func testFormatText() {
        launch()
        openNote("旅行の計画")
        startNewLine()
        type("宿の候補")
        wait(textLine("宿の候補"))
        waitForNotion("足した行") { notionLines(of: "trip").last?.text == "宿の候補" }
        let line = notionLines(of: "trip").last?.id ?? ""

        selectAllText()
        tap(app.buttons["太字"])
        tap(app.buttons["文字の色"])
        tap(app.buttons["文字の色 赤"])
        waitForNotion("太字と赤") { notionStyles(of: "trip", lineID: line) == ["太字 red:宿の候補"] }

        tap(app.buttons["太字"])
        tap(app.buttons["文字の色 既定"])
        // 色のボタンをもう一度押すと、キーボードに戻る
        tap(app.buttons["文字の色"])
        waitForKeyboard()
        waitForNotion("外した装飾") { notionStyles(of: "trip", lineID: line).isEmpty }

        tap(app.buttons["リンク"])
        let url = app.alerts.textFields.firstMatch
        wait(url)
        url.typeText("example.com/inn")
        tap(app.alerts.buttons["付ける"])
        waitForNotion("リンク") { notionStyles(of: "trip", lineID: line) == ["リンク(https://example.com/inn):宿の候補"] }
        // 窓が閉じたら、リンクの後ろから書き続けられる（続きはリンクにならない）
        type("あり")
        waitForNotion("続き") {
            notionLines(of: "trip").last?.text == "宿の候補あり"
                && notionStyles(of: "trip", lineID: line) == ["リンク(https://example.com/inn):宿の候補"]
        }
    }

    /// コードを付けても、付けた文字を選び直しても、書式のボタンが出ている
    func testFormatCode() {
        launch()
        openNote("旅行の計画")
        startNewLine()
        type("宿の候補")
        wait(textLine("宿の候補"))
        selectAllText()
        tap(app.buttons["コード"])
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertTrue(app.buttons["コード"].exists, "コードを付けたら、書式のボタンが消えた")
        XCTAssertTrue(app.buttons["コード"].isSelected)

        closeKeyboard()
        let line = textLine("宿の候補")
        line.tap()
        waitForKeyboard()
        line.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 25, dy: 10)).doubleTap()
        XCTAssertTrue(app.buttons["コード"].waitForExistence(timeout: 5), "2回タップで選んでも、書式のボタンが出ない")
    }

    /// 「0 / 1 完了」は、ToDoだけのノートでだけ出す
    func testProgressOnlyOnChecklist() {
        let progress = app.descendants(matching: .any).matching(NSPredicate(format: "label MATCHES %@", "\\d+ / \\d+ 完了.*")).firstMatch
        launch()
        openNote("週末の買い物")
        wait(progress)
        backToList()
        openNote("朝のトースト")
        wait(app.buttons["バターを買う"])
        XCTAssertFalse(progress.exists)
    }

    /// 「＋」で出した空の項目は、改行でも「Aa」でも普通の行に戻せる。普通の行には並べ替えのつまみを出さない
    func testLeaveChecklistFromBlankItem() {
        launch()
        openNote("週末の買い物")
        tap(app.buttons["項目を追加"])
        waitForKeyboard()
        type("\n")
        type("出発は金曜")
        waitForNotion("改行で普通の行にした項目") {
            notionLines(of: "shopping").contains { $0.type == "paragraph" && $0.text == "出発は金曜" }
        }
        wait(handle("食パン"))
        XCTAssertFalse(handle("出発は金曜").exists)
    }

    /// 書いた項目のあとで2回改行して普通の行に戻し、続けて打っても、文字の順が入れ替わらない
    func testTypeRightAfterLeavingChecklist() {
        launch()
        openNote("週末の買い物")
        tap(app.buttons["項目を追加"])
        waitForKeyboard()
        type("豆腐")
        type("\n")
        type("\n")
        type("出発は金曜")
        waitForNotion("2回の改行で普通の行にした項目") {
            notionLines(of: "shopping").contains { $0.type == "paragraph" && $0.text == "出発は金曜" }
        }
    }

    /// 箇条書きの「•」を少し押してつかみ、動かす。すぐ離せば、行の先頭から書き始める
    func testDragListItem() {
        launch()
        openNote("基本のカレー")
        let names = { self.notionLines(of: "curry").map(\.text) }
        let onion = handle("玉ねぎ 2個")
        wait(onion)
        onion.press(forDuration: 0.6, thenDragTo: handle("じゃがいも 3個"), withVelocity: .slow, thenHoldForDuration: 0.3)
        tap(app.alerts.buttons["キャンセル"])
        waitToDisappear(app.alerts.firstMatch)
        // 元の場所へ戻る動きが終わるまで待つ
        waitUntilStill(textLine("玉ねぎ 2個"))
        XCTAssertLessThan(textLine("玉ねぎ 2個").frame.minY, textLine("にんじん 1本").frame.minY, "やめたら元の場所")

        onion.press(forDuration: 0.6, thenDragTo: handle("じゃがいも 3個"), withVelocity: .slow, thenHoldForDuration: 0.3)
        tap(app.alerts.buttons["動かす"])
        waitForNotion("動かした箇条書き") {
            Array(names().dropFirst(2).prefix(3)) == ["にんじん 1本", "じゃがいも 3個", "玉ねぎ 2個"]
        }
        handle("にんじん 1本").tap()
        waitForFocus(textLine("にんじん 1本"))
        type("赤い")
        waitForNotion("行の先頭に書いた文字") { names().contains("赤いにんじん 1本") }
    }

    /// 文章と混ざったToDoは、四角を少し押してつかみ、動かす。すぐ離せば、チェックが変わるだけ
    func testDragToDoAmongText() {
        launch()
        openNote("朝のトースト")
        let toDo = { self.notionLines(of: "toast").first { $0.text == "バターを買う" } }
        wait(handle("バターを買う"))
        // つまみと四角が重なっているので、要素ではなく、指で触る場所を押す
        let box = app.buttons["バターを買う"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        box.tap()
        waitForValue(app.buttons["バターを買う"], "完了")
        waitForNotion("短く押したチェック") { toDo()?.checked == true }

        let top = textLine("バターは焼く前にぬる。").coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.2))
        box.press(forDuration: 0.6, thenDragTo: top, withVelocity: .slow, thenHoldForDuration: 0.3)
        tap(app.alerts.buttons["動かす"])
        waitForNotion("動かしたToDo") {
            notionLines(of: "toast").map(\.text) == ["バターを買う", "バターは焼く前にぬる。"]
        }
        XCTAssertEqual(toDo()?.checked, true, "動かしただけでは、チェックは変わらない")
    }

    /// 並べ替えのつまみ。
    private func handle(_ text: String) -> XCUIElement {
        app.descendants(matching: .any)["\(text)を並び替える"]
    }

    /// 「＋」で出した空の項目の種類を「Aa」で変える
    func testChangeKindOfBlankItem() {
        launch()
        openNote("週末の買い物")
        tap(app.buttons["項目を追加"])
        waitForKeyboard()
        tap(app.buttons["行の種類"])
        tap(button(containing: "見出し"))
        type("来週の分")
        waitForNotion("見出しにした項目") {
            notionLines(of: "shopping").contains { $0.type == "heading_2" && $0.text == "来週の分" }
        }
    }

    /// `#` でタグを付ける → タグの画面で外す
    func testTags() {
        launch()
        openNote("旅行の計画")
        startNewLine()
        type("#買")
        tap(app.buttons["タグ 買い物 を付ける"])
        wait(app.buttons["タグ：買い物"])
        closeKeyboard()
        waitForNotion("付けたタグ") { notionPages().first { $0.id == "trip" }?.tags == ["買い物"] }

        tap(app.buttons["タグ：買い物"])
        let row = app.buttons["#買い物"]
        waitForValue(row, "付いている")
        // 名前の所を押しても変わらない（issue #147）
        row.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).withOffset(CGVector(dx: -200, dy: 0)).tap()
        waitForValue(row, "付いている")
        // 押しても並びは変わらず、もう一度押すと元に戻る
        let place = row.frame
        row.tap()
        waitForValue(row, "付いていない、変更あり")
        XCTAssertEqual(row.frame, place, "行は動かない")
        row.tap()
        waitForValue(row, "付いている")
        row.tap()
        waitForValue(row, "付いていない、変更あり")
        goBack()
        wait(app.buttons["タグ：なし"])
        waitForNotion("外したタグ") { notionPages().first { $0.id == "trip" }?.tags == [] }
        XCTAssertFalse(notionLines(of: "trip").contains { $0.text.contains("#") })
    }

    /// タグ画面での付け外しも、ノートの「戻す」で1つずつ戻せる
    func testUndoTagChanges() {
        launch()
        openNote("旅行の計画")
        let undo = app.navigationBars.buttons["元に戻す"]
        XCTAssertFalse(undo.exists)
        tap(app.buttons["タグ：なし"])
        for name in ["#料理", "#仕事"] {
            let row = app.buttons[name]
            waitForValue(row, "付いていない")
            row.tap()
            waitForValue(row, "付いている、変更あり")
        }
        app.buttons["#料理"].tap()
        waitForValue(app.buttons["#料理"], "付いていない")
        goBack()
        wait(app.buttons["タグ：仕事"])
        tap(undo)
        wait(app.buttons["タグ：仕事、料理"])
        tap(undo)
        wait(app.buttons["タグ：料理"])
        tap(undo)
        wait(app.buttons["タグ：なし"])
        waitToDisappear(undo)
    }

    /// 最後の1件からタグを外す → 画面を閉じるとすぐ聞かれる → 元に戻す → もう一度外して削除（issue #19）
    func testRemoveEmptiedTag() {
        launch()
        openNote("読みたい本")
        func detach() {
            tap(app.buttons["タグ：読書"])
            let row = app.buttons["#読書"]
            waitForValue(row, "付いている")
            row.tap()
            waitForValue(row, "付いていない、変更あり")
            XCTAssertFalse(app.alerts.firstMatch.exists, "付け外しの途中では聞かない")
            goBack()
        }
        detach()
        let alert = app.alerts["タグ「#読書」を一覧から削除しますか？"]
        wait(alert, timeout: 3)
        tap(alert.buttons["タグを削除"])
        // 右上の「戻す」と同じ名前なので、IDで探す
        tap(app.buttons["undo-tag-removal"])

        // 元に戻したタグは、また付けられる
        tap(app.buttons["タグ：なし"])
        let row = app.buttons["#読書"]
        waitForValue(row, "付いていない")
        row.tap()
        goBack()
        detach()
        wait(alert, timeout: 3)
        tap(alert.buttons["タグを削除"])
        waitForNotion("削除したタグ") { notionTagOrder() == ["料理", "買い物", "仕事"] }
        XCTAssertTrue(notionPages().contains { $0.id == "books" }, "ノートは消えない")
    }

    /// 一覧のカードのタグを押すと、ノートは開かずに、そのタグの一覧になる（issue #146）
    func testCardTagOpensTagList() {
        launch()
        wait(card("週末の買い物"))
        tap(app.buttons["#料理 の一覧を開く"].firstMatch)
        waitToDisappear(card("週末の買い物"))
        wait(card("基本のカレー"))
        wait(card("朝のトースト"))
        XCTAssertTrue(app.buttons["#料理"].isSelected)
        // カードのほかの所は、今までどおりノートを開く
        openNote("基本のカレー")
        wait(textLine("にんじん 1本"))
    }

    /// 開いたノートのタグを押すと、ノートを閉じてそのタグの一覧になる。検索から開いたノートでも同じ
    func testNoteTagOpensTagList() {
        launch()
        openNote("基本のカレー")
        tap(app.buttons["#料理 の一覧を開く"])
        wait(card("朝のトースト"))
        waitToDisappear(card("週末の買い物"))
        XCTAssertTrue(app.buttons["#料理"].isSelected)

        tap(app.buttons["検索"])
        let field = app.searchFields.firstMatch
        tap(field)
        field.typeText("牛乳")
        tap(button(containing: "週末の買い物"))
        waitForValue(titleField, "週末の買い物")
        tap(app.buttons["#買い物 の一覧を開く"])
        wait(card("週末の買い物"))
        waitToDisappear(card("基本のカレー"))
        XCTAssertTrue(app.buttons["#買い物"].isSelected)
        // 戻ったあとも、検索とノートを今までどおり開ける
        tap(app.buttons["検索"])
        wait(app.searchFields.firstMatch)
        app.searchFields.firstMatch.typeText("牛乳")
        tap(button(containing: "週末の買い物"))
        waitForValue(titleField, "週末の買い物")
        goBack()
        wait(app.staticTexts["1件"])
    }

    /// タグを横に送っても、左端の「#」は同じ場所に残って押せる
    func testTagListButtonStays() {
        launch()
        let button = app.buttons["タグの一覧"]
        let first = app.buttons["すべて"]
        wait(first)
        let frame = button.frame
        let firstX = first.frame.minX
        app.buttons["#買い物"].firstMatch.swipeLeft()
        XCTAssertLessThan(first.frame.minX, firstX, "タグは動く")
        XCTAssertEqual(button.frame, frame, "「#」は動かない")
        tap(button)
        wait(app.buttons["タグを編集"])
    }

    /// タグの並べ替え：左の点は触ってすぐ、行の文字は少し長く押すと動く。なぞるだけでは動かない
    func testReorderTags() {
        launch()
        tap(app.buttons["タグの一覧"])
        tap(app.buttons["タグを編集"])
        let names = ["#料理", "#買い物", "#仕事", "#読書"]
        // 後ろの一覧にも同じ名前のチップがあるので、行だけの名前で探す
        func row(_ name: String) -> XCUIElement { app.descendants(matching: .any)["並べ替え：\(name)"].firstMatch }
        func order() -> [String] { names.sorted { row($0).frame.midY < row($1).frame.midY } }
        func drag(_ name: String, to target: String, x: CGFloat, press: TimeInterval) {
            let origin = app.coordinate(withNormalizedOffset: .zero)
            let from = origin.withOffset(CGVector(dx: x, dy: row(name).frame.midY))
            let to = origin.withOffset(CGVector(dx: x, dy: row(target).frame.midY))
            from.press(forDuration: press, thenDragTo: to, withVelocity: 200, thenHoldForDuration: 0.3)
        }
        wait(row("#料理"))
        XCTAssertEqual(order(), names)

        drag("#料理", to: "#仕事", x: 28, press: 0.05)
        XCTAssertEqual(order(), ["#買い物", "#仕事", "#料理", "#読書"], "左の点")
        drag("#読書", to: "#買い物", x: 200, press: 0.8)
        XCTAssertEqual(order(), ["#読書", "#買い物", "#仕事", "#料理"], "行の文字を長く押す")
        drag("#読書", to: "#仕事", x: 200, press: 0)
        XCTAssertEqual(order(), ["#読書", "#買い物", "#仕事", "#料理"], "すばやくなぞる")

        tap(app.buttons["完了"])
        waitForNotion("変えたタグの並び") { notionTagOrder() == ["読書", "買い物", "仕事", "料理"] }
    }

    /// タグの色：右の丸を押して選ぶと、並びと一緒にNotionへ送る。ノートのタグの色も変わる
    func testRecolorTag() {
        launch()
        tap(app.buttons["タグの一覧"])
        tap(app.buttons["タグを編集"])
        tap(app.buttons["#買い物 の色"])
        XCTAssertTrue(app.buttons["色 緑"].waitForExistence(timeout: 30))
        XCTAssertTrue(app.buttons["色 緑"].isSelected)
        // 開いた色の下にある行も、つかむ所がずれない
        func row(_ name: String) -> XCUIElement { app.descendants(matching: .any)["並べ替え：\(name)"].firstMatch }
        waitUntilStill(row("#読書"))
        let origin = app.coordinate(withNormalizedOffset: .zero)
        origin.withOffset(CGVector(dx: 28, dy: row("#読書").frame.midY)).press(
            forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: 28, dy: row("#仕事").frame.midY - 8)),
            withVelocity: 200, thenHoldForDuration: 0.3
        )
        XCTAssertLessThan(row("#読書").frame.midY, row("#仕事").frame.midY)

        tap(app.buttons["色 赤"])
        XCTAssertEqual(app.buttons["#買い物 の色"].value as? String, "赤")
        tap(app.buttons["完了"])
        waitForNotion("変えたタグの色") { notionTagColors()["買い物"] == "red" }
        XCTAssertEqual(notionTagColors()["料理"], "orange", "ほかの色はそのまま")
        XCTAssertEqual(notionTagOrder(), ["料理", "買い物", "読書", "仕事"])
    }

    /// タグを「すべて」の上へ動かすと、開き直したときにその一覧から始まる。Notionの並びは変えない
    func testFirstTag() {
        launch()
        tap(app.buttons["タグの一覧"])
        tap(app.buttons["タグを編集"])
        func row(_ name: String) -> XCUIElement { app.descendants(matching: .any)["並べ替え：\(name)"].firstMatch }
        wait(row("#仕事"))
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let from = origin.withOffset(CGVector(dx: 28, dy: row("#仕事").frame.midY))
        let to = origin.withOffset(CGVector(dx: 28, dy: row("すべて").frame.midY))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: 200, thenHoldForDuration: 0.3)
        XCTAssertLessThan(row("#仕事").frame.midY, row("すべて").frame.midY)
        tap(app.buttons["完了"])

        let first = app.buttons["#仕事"].firstMatch
        waitUntilStill(first)
        XCTAssertLessThan(first.frame.minX, app.buttons["すべて"].frame.minX)
        XCTAssertEqual(notionTagOrder(), ["料理", "買い物", "仕事", "読書"])

        launch()
        wait(card("定例の準備"))
        XCTAssertTrue(first.isSelected)
        XCTAssertFalse(card("週末の買い物").exists)
    }

    /// 外観を変えると、開いている設定の画面もその場で変わる
    func testAppearanceChangesOpenSettings() throws {
        launch()
        wait(card("週末の買い物"))
        tap(app.buttons["設定"])
        tap(app.buttons["アプリ全体"])
        wait(app.buttons["ダーク"])
        XCTAssertGreaterThan(try brightness(), 0.8)
        tap(app.buttons["ダーク"])
        try waitForBrightness("設定の画面が暗くなる") { $0 < 0.3 }
        tap(app.buttons["ライト"])
        try waitForBrightness("設定の画面が明るくなる") { $0 > 0.8 }
    }

    private func waitForBrightness(_ what: String, _ condition: (Double) -> Bool) throws {
        let deadline = Date().addingTimeInterval(20)
        while try !condition(brightness()) {
            if Date() > deadline { return XCTFail("変わらない：\(what)") }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
    }

    /// 画面の左端の、まん中の高さの明るさ（0が黒、1が白）。設定の画面では、その下地に当たる
    private func brightness() throws -> Double {
        let image = try XCTUnwrap(XCUIScreen.main.screenshot().image.cgImage)
        let spot = try XCTUnwrap(image.cropping(to: CGRect(x: 6, y: image.height / 2, width: 4, height: 4)))
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(spot, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return Double(Int(pixel[0]) + Int(pixel[1]) + Int(pixel[2])) / (3 * 255)
    }

    /// 設定の「最初に開くタグ」で決めても、そのタグの一覧から始まる。「決めない」でやめる
    func testFirstTagInSettings() {
        launch()
        wait(card("週末の買い物"))
        tap(app.buttons["設定"])
        tap(button(containing: "最初に開くタグ"))
        // 後ろの一覧のチップではなく、開いたメニューの項目を押す
        tap(app.collectionViews.buttons["#仕事"].firstMatch)
        tap(app.buttons["閉じる"])
        let first = app.buttons["#仕事"].firstMatch
        waitUntilStill(first)
        XCTAssertLessThan(first.frame.minX, app.buttons["すべて"].frame.minX)

        launch()
        wait(card("定例の準備"))
        XCTAssertTrue(first.isSelected)
        XCTAssertFalse(card("週末の買い物").exists)

        tap(app.buttons["設定"])
        tap(button(containing: "最初に開くタグ"))
        tap(app.collectionViews.buttons["決めない"].firstMatch)
        tap(app.buttons["閉じる"])
        waitUntilStill(app.buttons["すべて"])
        XCTAssertLessThan(app.buttons["すべて"].frame.minX, first.frame.minX)
    }

    /// `@` で今日の日付を入れる
    func testDateMention() {
        launch()
        openNote("旅行の計画")
        startNewLine()
        type("@")
        tap(button(containing: "今日"))
        type("予約")
        closeKeyboard()
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Tokyo")
        formatter.dateFormat = "yyyy-MM-dd"
        let today = formatter.string(from: Date())
        waitForNotion("今日の日付") { notionLines(of: "trip").last?.text == "\(today) 予約" }
    }

    /// 検索 → 結果を開く
    func testSearch() {
        launch()
        wait(card("基本のカレー"))
        tap(app.buttons["検索"])
        let field = app.searchFields.firstMatch
        tap(field)
        field.typeText("にんじん")
        tap(button(containing: "基本のカレー"))
        waitForValue(titleField, "基本のカレー")
        // 開いたノートから戻ると、検索の結果が残っている
        goBack()
        wait(app.staticTexts["1件"])
    }

    /// ひらがなの読みでも、打ち間違えても見つかる
    func testLooseSearch() {
        launch()
        wait(card("基本のカレー"))
        tap(app.buttons["検索"])
        let field = app.searchFields.firstMatch
        tap(field)
        field.typeText("きほんのかれー")
        wait(button(containing: "基本のカレー"))
        wait(app.staticTexts["1件"])
        field.typeText(XCUIKeyboardKey.delete.rawValue + XCUIKeyboardKey.delete.rawValue + "ね")
        wait(app.staticTexts["近い言葉で見つかったノート 1件"])
        wait(button(containing: "基本のカレー"))
    }

    /// 検索の結果が出ているとき、欄の右の×で一覧に戻る
    func testCloseSearch() {
        search("にんじん")
        // iOS 18は「キャンセル」、iOS 26は「閉じる」
        let names = ["キャンセル", "閉じる", "Cancel", "Close", "close"]
        tap(app.buttons.matching(NSPredicate(format: "label IN %@", names)).firstMatch)
        waitUntilStill(app.buttons["新しいノート"])
        XCTAssertFalse(app.searchFields.firstMatch.exists)
    }

    /// 検索の結果が出ているとき、画面の左の端から右へなぞっても一覧に戻る
    func testSwipeBackFromSearch() {
        search("にんじん")
        let edge = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.35))
        edge.press(forDuration: 0.05, thenDragTo: edge.withOffset(CGVector(dx: 320, dy: 0)))
        waitUntilStill(app.buttons["新しいノート"])
        XCTAssertFalse(app.searchFields.firstMatch.exists)
    }

    private func search(_ text: String) {
        launch()
        wait(card("基本のカレー"))
        tap(app.buttons["検索"])
        let field = app.searchFields.firstMatch
        tap(field)
        field.typeText(text)
        wait(app.staticTexts["1件"])
    }

    /// データベースを切り替える → 起動し直しても同じデータベース
    func testSwitchDatabase() {
        launch()
        wait(card("基本のカレー"))
        tap(app.buttons["データベースを切り替え：ノート"])
        tap(button(containing: "仕事メモ"))
        wait(app.buttons["データベースを切り替え：仕事メモ"])
        wait(card("打ち合わせのメモ"))
        XCTAssertFalse(card("基本のカレー").exists)

        launch()
        wait(app.buttons["データベースを切り替え：仕事メモ"])
        wait(card("打ち合わせのメモ"))
    }

    /// オフラインで書く → 送れていない印が出る → つながったら送る
    func testWriteOfflineThenSend() {
        launch()
        openNote("読みたい本")
        wait(textLine("星の図鑑"))

        launch(offline: true)
        openNote("読みたい本")
        startNewLine()
        type("山の写真集")
        closeKeyboard()
        backToList()
        wait(app.buttons.matching(NSPredicate(
            format: "label BEGINSWITH %@ AND label CONTAINS %@", "読みたい本", "まだNotionへ送れていません"
        )).firstMatch)
        XCTAssertEqual(notionLines(of: "books").count, 2)

        launch()
        waitForNotion("オフラインで書いた行") { notionLines(of: "books").last?.text == "山の写真集" }
        waitToDisappear(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "まだNotionへ送れていません")).firstMatch)
    }

    /// 同じ行をNotionでも書き換えていた → Notionに合わせる → 自分の文章を本文の末尾に足す
    func testNotionWinsAndKeptTextIsAppended() throws {
        try makeConflict()
        openNote("旅行の計画")
        wait(textLine("山へ行く"))
        tap(button(containing: "合わせる前の自分の文章を見る"))
        wait(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "帰りに寄る場所")).firstMatch)
        tap(app.buttons["本文の末尾に足す"])
        // 後ろの一覧の知らせにも「閉じる」がある
        tap(app.navigationBars["合わせる前の自分の文章"].buttons["閉じる"])
        waitForNotion("末尾に足した自分の文章") {
            let lines = notionLines(of: "trip").map(\.text)
            return lines.count == 2 && lines[0] == "山へ行くことにした。" && lines[1].contains("帰りに寄る場所")
        }
    }
}

extension UITestCase {
    /// オフラインで「旅行の計画」を書き換え、その間にNotionでも同じ行を書き換えて、つないでからノートを開く。
    func makeConflict() throws {
        launch()
        openNote("旅行の計画")
        let line = textLine("海の近く")
        wait(line)

        launch(offline: true)
        openNote("旅行の計画")
        tap(line)
        waitForKeyboard()
        type("帰りに寄る場所")
        closeKeyboard()
        backToList()
        wait(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "まだNotionへ送れていません")).firstMatch)
        app.terminate()

        try rewriteInNotion(pageID: "trip", lineID: "trip-1", to: "山へ行くことにした。")
        launch()
        wait(app.buttons.matching(NSPredicate(
            format: "label BEGINSWITH %@ AND label CONTAINS %@", "旅行の計画", "Notionに合わせました"
        )).firstMatch)
    }
}

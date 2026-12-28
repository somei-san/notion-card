import NoteStore
import NotionKit
import SwiftUI
import UIKit
import XCTest
@testable import NotionCard

/// 行の先頭で削除して前の行とつながるとき、キーボードが途中で隠れない。全文画面をそのまま出して確かめる。
@MainActor
final class BackspaceFocusTests: XCTestCase {
    private var directory: URL!
    private var window: UIWindow!

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
        try? FileManager.default.removeItem(at: directory)
    }

    private func openNote(_ pageID: String) async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let notion = DemoNotion(url: directory.appendingPathComponent("notion.json"), isOffline: false)
        let tokenStore = InMemoryTokenStore()
        try tokenStore.save(DemoNotion.token)
        let model = AppModel(
            tokenStore: tokenStore,
            settingsStore: InMemorySettingsStore(),
            noteStore: try NoteStore(url: directory.appendingPathComponent("notes.sqlite")),
            imageCache: ImageCache(directory: directory.appendingPathComponent("Images", isDirectory: true)),
            imageTransport: notion,
            shareContainer: nil
        ) {
            NotionClient(tokenProvider: $0, transport: notion, rateLimiter: RateLimiter(minimumInterval: .zero))
        }
        _ = try await model.addDatabase(dataSourceID: "notes")
        model.finishSetup()
        await model.syncNow()
        await model.waitForNotesReload()
        let note = try XCTUnwrap(model.note(id: pageID))
        XCTAssertTrue(note.isBodyStored)

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: NavigationStack {
            NoteDetailView(note: note, tagPropertyID: nil)
        }.environment(model).environment(NetworkMonitor()))
        window.makeKeyAndVisible()
    }

    private func field(_ lineID: String) -> LineUITextView? {
        func find(in view: UIView) -> LineUITextView? {
            if let field = view as? LineUITextView, field.lineID == lineID { return field }
            return view.subviews.lazy.compactMap { find(in: $0) }.first
        }
        return find(in: window)
    }

    /// 本物のキーボードの代わりに、同じ場所へただの面を出す。隠れたときの知らせは、キーボードと同じように届く。
    /// iOS 26の遅いMacでは、シミュレーターのキーボードのプロセスとの接続が切れて、iOSが入力をやめさせることがある。
    /// ここで見たいのは行を移る順番なので、キーボードそのものは使わない。
    private func useKeyboardStandIn() {
        func apply(to view: UIView) {
            if let field = view as? LineUITextView {
                field.inputView = UIView(frame: CGRect(x: 0, y: 0, width: 0, height: 260))
            }
            view.subviews.forEach(apply)
        }
        apply(to: window)
    }

    private func wait(_ what: String, line: UInt = #line, until condition: () -> Bool) async throws {
        for _ in 0 ..< 100 where !condition() { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertTrue(condition(), what, line: line)
    }

    /// 箇条書きの下の本文の先頭で削除して、箇条書きに入る。
    func testKeyboardStaysWhenJoiningBulletAbove() async throws {
        try await openNote("books")
        try await wait("本文が出る") { field("books-2")?.text == "はじめての編み物" }
        useKeyboardStandIn()
        let ended = NotificationCenter.default.addObserver(forName: UITextView.textDidEndEditingNotification, object: nil, queue: nil) { _ in
            let stack = Thread.callStackSymbols.dropFirst(2).prefix(25)
            print("error: TRACE end lost=\(stack.contains { $0.contains("queue_failedConnection") })")
        }
        defer { NotificationCenter.default.removeObserver(ended) }
        let line = try XCTUnwrap(field("books-2"))
        line.selectedRange = NSRange(location: 0, length: 0)
        XCTAssertTrue(line.becomeFirstResponder())
        try await Task.sleep(for: .seconds(1))
        // 箇条書きを、まず普通の本文に戻す
        line.deleteBackward()
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertTrue(line.isFirstResponder)

        var hides = 0
        let observer = NotificationCenter.default.addObserver(
            forName: UIResponder.keyboardWillHideNotification, object: nil, queue: nil
        ) { _ in hides += 1 }
        defer { NotificationCenter.default.removeObserver(observer) }

        line.deleteBackward()
        try await wait("前の行とつながる") { field("books-2") == nil && field("books-1")?.text == "星の図鑑はじめての編み物" }
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertEqual(hides, 0, "キーボードが隠れた回数")
        let joined = try XCTUnwrap(field("books-1"))
        XCTAssertTrue(joined.isFirstResponder)
        XCTAssertEqual(joined.selectedRange, NSRange(location: 4, length: 0), "カーソルはつなぎ目")

        joined.insertText("と")
        try await wait("続けて書ける") { joined.text == "星の図鑑とはじめての編み物" }
    }
}

import NotionKit
import SwiftUI
import UIKit
import XCTest
@testable import NotionCard

/// 日本語の変換中（未確定）の文字の扱い。実際の画面と同じく、ウィンドウに出した入力欄で確かめる。
@MainActor
final class MarkedTextTests: XCTestCase {
    @MainActor
    private final class Box: ObservableObject {
        @Published var text = ""
        @Published var focusedID: String?
        /// 送信の終わりなど、文字と関係のない画面の更新
        @Published var tick = 0
    }

    private struct Host: View {
        @ObservedObject var box: Box

        var body: some View {
            VStack {
                Text("\(box.tick)")
                LineTextView(
                    id: "title",
                    text: $box.text,
                    // 画面の更新が入力欄まで届くように、見た目も変える
                    dimmed: box.tick % 2 == 1,
                    placeholder: "タイトル",
                    focusedID: $box.focusedID,
                    cursorRequest: .constant(nil),
                    toolbar: KeyboardToolbar(current: .paragraph, onPick: { _ in }, onDone: {}),
                    allowsDates: true
                )
            }
        }
    }

    private var window: UIWindow!
    private var box: Box!
    private var field: LineUITextView!

    override func setUp() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        box = Box()
        window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: Host(box: box))
        window.makeKeyAndVisible()
        await settle { Self.find(in: window) != nil }
        field = try XCTUnwrap(Self.find(in: window))
        let focus = FocusRecorder(field)
        XCTAssertTrue(field.becomeFirstResponder())
        await settle { field.isFirstResponder }
        focus.assertFocused("書き始めている")
    }

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
    }

    private static func find(in view: UIView) -> LineUITextView? {
        if let found = view as? LineUITextView { return found }
        for subview in view.subviews {
            if let found = find(in: subview) { return found }
        }
        return nil
    }

    private func settle() async {
        try? await Task.sleep(for: .milliseconds(300))
    }

    /// 遅いMac(CI)では300ミリ秒で画面の更新が終わらないことがあるので、条件がそろうまで最大10秒待つ
    private func settle(until condition: () -> Bool) async {
        await settle()
        let deadline = ContinuousClock.now + .seconds(10)
        while !condition(), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    private func mark(_ text: String) {
        field.setMarkedText(text, selectedRange: NSRange(location: (text as NSString).length, length: 0))
    }

    func testPlaceholderHidesWhileConverting() async {
        XCTAssertFalse(field.placeholderLabel.isHidden)

        mark("てすて")
        XCTAssertTrue(field.placeholderLabel.isHidden, "変換が始まった時点で消える")

        box.tick += 1
        await settle()
        XCTAssertTrue(field.placeholderLabel.isHidden, "変換中に画面が更新されても出てこない")

        mark("")
        await settle()
        XCTAssertFalse(field.placeholderLabel.isHidden, "全部消したらまた出る")
    }

    func testConvertingTextSurvivesUpdatesAndIsWrittenOnCommit() async {
        mark("てすて")
        box.tick += 1
        await settle()
        XCTAssertEqual(field.text, "てすて", "画面が更新されても変換中の文字は消えない")
        XCTAssertNotNil(field.markedTextRange)
        XCTAssertEqual(box.text, "", "途中の文字は書き込まない（送られない）")

        field.unmarkText()
        await settle()
        XCTAssertEqual(box.text, "てすて", "確定したら書き込む")
        XCTAssertEqual(field.text, "てすて")
    }

    func testConvertingTextIsKeptWhenKeyboardCloses() async {
        mark("てすて")
        await settle()

        box.focusedID = nil
        await settle()

        XCTAssertFalse(field.isFirstResponder)
        XCTAssertEqual(box.text, "てすて", "変換中のままキーボードを閉じても残る")
        XCTAssertEqual(field.text, "てすて")
    }

    // MARK: - `@` で入れる日付（issue #51）

    private var coordinator: LineTextView.Coordinator {
        get throws { try XCTUnwrap(field.delegate as? LineTextView.Coordinator) }
    }

    private let christmas = DateMention(start: "2026-12-25")

    func testDateCandidatesAppearWhileConvertingAndReplaceTheMark() async throws {
        mark("@")
        await settle()
        XCTAssertEqual(try coordinator.dateCandidates.map(\.title), ["今日", "明日"], "確定する前から候補を出す")
        XCTAssertEqual(field.bar.height, KeyboardToolbar.height(rows: 3), "縦に3行")
        XCTAssertNotNil(field.markedTextRange, "候補を出しても変換は切れない")

        try coordinator.insertDate(christmas, in: field)
        await settle()

        XCTAssertNil(field.markedTextRange)
        XCTAssertEqual(box.text, christmas.token + " ")
        XCTAssertEqual(field.textWithDates, box.text)
        XCTAssertEqual(field.selectedRange, NSRange(location: 2, length: 0))
        XCTAssertEqual(field.bar.height, KeyboardToolbar.height(rows: 1))
    }

    func testBackspaceRemovesWholeDate() async {
        box.text = "あ" + christmas.token
        await settle()
        field.selectedRange = NSRange(location: 2, length: 0)

        field.deleteBackward()
        await settle()

        XCTAssertEqual(box.text, "あ")
    }

    func testCalendarOpensOnDateAndReturnsToKeyboard() async throws {
        box.text = christmas.token + " まで"
        await settle()
        field.selectedRange = NSRange(location: 3, length: 0)
        await settle()

        try coordinator.openCalendar(at: 0, in: field)
        await settle()
        XCTAssertEqual(try coordinator.calendar?.returnsToKeyboard, true)
        XCTAssertNotNil(field.inputView)
        XCTAssertEqual(field.selectedRange.location, 3, "カーソルの位置は覚えておく")
        XCTAssertEqual(box.text, christmas.token + " まで", "開いただけでは変わらない")

        try coordinator.closeCalendar(in: field)
        await settle()
        XCTAssertNil(field.inputView)
        XCTAssertTrue(field.isFirstResponder)
        XCTAssertEqual(field.selectedRange.location, 3)
    }

    func testCalendarWithoutKeyboardClosesCompletely() async throws {
        box.text = christmas.token
        box.focusedID = nil
        await settle(until: { !field.isFirstResponder })
        XCTAssertFalse(field.isFirstResponder)

        try coordinator.openCalendar(at: 0, in: field)
        await settle(until: { field.isFirstResponder })
        XCTAssertEqual(try coordinator.calendar?.returnsToKeyboard, false)
        XCTAssertTrue(field.isFirstResponder)

        box.focusedID = nil
        await settle(until: { !field.isFirstResponder && field.inputView == nil })
        XCTAssertFalse(field.isFirstResponder)
        XCTAssertNil(try coordinator.calendar)
        XCTAssertNil(field.inputView)
    }

    func testDateIsFoundByTapPosition() async throws {
        box.text = christmas.token + " までに返す"
        await settle()
        let start = field.beginningOfDocument
        let date = try XCTUnwrap(field.textRange(from: start, to: XCTUnwrap(field.position(from: start, offset: 1))))
        let rect = field.firstRect(for: date)
        XCTAssertEqual(field.dateLocation(at: CGPoint(x: rect.midX, y: rect.midY)), 0)
        XCTAssertNil(field.dateLocation(at: CGPoint(x: rect.maxX + 30, y: rect.midY)))
    }
}

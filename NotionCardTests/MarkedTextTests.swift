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
                    cursorRequest: .constant(nil)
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
        await settle()
        field = try XCTUnwrap(Self.find(in: window))
        field.becomeFirstResponder()
        await settle()
        XCTAssertTrue(field.isFirstResponder)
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
}

import NoteStore
import NotionKit
import SwiftUI
import UIKit
import XCTest
@testable import NotionCard

/// 日本語の変換を確定した文字で行の種類が変わるとき（「・」で箇条書き、「【】」でToDo）。
@MainActor
final class ComposingShortcutTests: XCTestCase {
    /// 行の中身を外から見るための入れ物
    @MainActor
    private final class Mirror {
        var block: EditableBlock
        init(_ block: EditableBlock) { self.block = block }
    }

    /// 全文画面と同じく、行の中身は `@State` で持つ
    private struct Host: View {
        let mirror: Mirror
        @State var block: EditableBlock
        @State private var focusedID: String?
        @State private var cursorRequest: LineTextView.CursorRequest?

        var body: some View {
            EditableLineRow(
                id: "0",
                block: block,
                number: 1,
                text: Binding(get: { block.text }, set: {
                    let draft = block.replacingText(with: $0)
                    if let converted = LineEditing.applyingShortcut(draft) {
                        block = converted
                        cursorRequest = .init(id: "0", offset: 0)
                    } else { block = draft }
                    mirror.block = block
                }),
                focusedID: $focusedID,
                cursorRequest: $cursorRequest,
                toolbar: KeyboardToolbar(current: block.kind, onPick: { _ in }, onDone: {}),
                onToggle: {},
                onReturn: { _ in },
                onBackspaceAtStart: {},
                currentBlock: { block }
            )
        }
    }

    private var window: UIWindow!
    private var mirror: Mirror!
    private var field: LineUITextView!

    private func start(_ text: String = "") async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let block = EditableBlock(kind: .paragraph, text: text)
        mirror = Mirror(block)
        window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: Host(mirror: mirror, block: block))
        window.makeKeyAndVisible()
        for _ in 0 ..< 100 where Self.find(in: window) == nil { try await Task.sleep(for: .milliseconds(100)) }
        field = try XCTUnwrap(Self.find(in: window))
        XCTAssertTrue(field.becomeFirstResponder())
        field.selectedRange = NSRange(location: 0, length: 0)
        // カーソルを動かした直後に変換を始めると、iOSのキーボードが変換を取り消すことがある
        try await Task.sleep(for: .seconds(1))
    }

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
    }

    private static func find(in view: UIView) -> LineUITextView? {
        (view as? LineUITextView) ?? view.subviews.lazy.compactMap { find(in: $0) }.first
    }

    private func mark(_ text: String) {
        field.setMarkedText(text, selectedRange: NSRange(location: (text as NSString).length, length: 0))
    }

    private func assertLine(_ kind: EditableBlock.Kind, _ text: String, cursor: Int, line: UInt = #line) async throws {
        for _ in 0 ..< 50 where field.text != text { try await Task.sleep(for: .milliseconds(100)) }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(mirror.block, EditableBlock(kind: kind, text: text), "行の中身", line: line)
        XCTAssertEqual(field.text, text, "見えている文字", line: line)
        XCTAssertEqual(field.selectedRange, NSRange(location: cursor, length: 0), "カーソル", line: line)
        XCTAssertTrue(field.isFirstResponder, "書いている途中のまま", line: line)
    }

    func testCommittingMarkAndTextTogetherKeepsCursorAtEnd() async throws {
        try await start()
        mark("・かいもの")
        field.insertText("・買い物")
        try await assertLine(.bulletedListItem, "買い物", cursor: 3)
    }

    func testCommittingBracketsBecomesToDo() async throws {
        try await start()
        mark("【】")
        field.insertText("【】")
        try await assertLine(.toDo, "", cursor: 0)
    }

    /// 「・」の確定と同時に、次の変換が始まる
    func testNextConversionRightAfterMark() async throws {
        try await start()
        mark("・")
        field.insertText("・")
        mark("か")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNotNil(field.markedTextRange, "種類が変わっても、次の変換は切れない")
        mark("かいもの")
        field.insertText("買い物")
        try await assertLine(.bulletedListItem, "買い物", cursor: 3)

        mark("めも")
        field.insertText("メモ")
        try await assertLine(.bulletedListItem, "買い物メモ", cursor: 5)
    }

    /// 確定のたびに次の変換が始まり、記法を消す間が無いまま続く
    func testConversionsInARowAfterMark() async throws {
        try await start()
        mark("・")
        field.insertText("・")
        mark("か")
        try await Task.sleep(for: .milliseconds(300))
        field.insertText("買い物")
        mark("め")
        try await Task.sleep(for: .milliseconds(300))
        field.insertText("メモ")
        try await assertLine(.bulletedListItem, "買い物メモ", cursor: 5)
    }

    func testCancellingNextConversionRemovesMark() async throws {
        try await start()
        mark("・")
        field.insertText("・")
        mark("か")
        try await Task.sleep(for: .milliseconds(300))
        mark("")
        try await assertLine(.bulletedListItem, "", cursor: 0)
    }

    func testMarkBeforeExistingTextKeepsCursorAtStart() async throws {
        try await start("牛乳")
        mark("・")
        field.insertText("・")
        try await assertLine(.bulletedListItem, "牛乳", cursor: 0)
    }
}

import NoteStore
import NotionKit
import SwiftUI
import UIKit
import XCTest
@testable import NotionCard

/// 書ける行は、文字の上下の余白を押しても書き始められる（行の中に、押しても何も起きない所を作らない）。
@MainActor
final class TapAreaTests: XCTestCase {
    private static let kinds: [EditableBlock.Kind] = [
        .paragraph, .heading1, .heading2, .heading3, .bulletedListItem, .numberedListItem, .toDo, .quote,
    ]

    private struct Host: View {
        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(TapAreaTests.kinds.enumerated()), id: \.offset) { index, kind in
                    EditableLineRow(
                        id: "\(index)",
                        block: EditableBlock(kind: kind, text: "牛乳を買う"),
                        number: 1,
                        text: .constant("牛乳を買う"),
                        focusedID: .constant(nil),
                        cursorRequest: .constant(nil),
                        toolbar: KeyboardToolbar(current: .paragraph, onPick: { _ in }, onDone: {}),
                        onToggle: {},
                        onReturn: { _ in },
                        onBackspaceAtStart: {}
                    )
                }
            }
        }
    }

    func testWholeRowHeightStartsWriting() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: Host())
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        var fields: [LineUITextView] = []
        for _ in 0 ..< 100 where fields.count < Self.kinds.count {
            try await Task.sleep(for: .milliseconds(100))
            fields = Self.fields(in: window)
        }
        XCTAssertEqual(fields.count, Self.kinds.count)
        window.layoutIfNeeded()
        // 行は隙間なく並ぶので、入力欄どうしの間に空きがあれば、押しても書き始められない高さになる
        let frames = fields.map { $0.convert($0.bounds, to: nil) }.sorted { $0.minY < $1.minY }
        for (index, (above, below)) in zip(frames, frames.dropFirst()).enumerated() {
            // 1行のToDoは文字の高さで決まるので、行（48pt）より上下に2ptほど小さい。そこは行の背景で受ける
            XCTAssertLessThanOrEqual(below.minY - above.maxY, 2, "\(Self.kinds[index]) と \(Self.kinds[index + 1]) の間")
        }
    }

    @MainActor
    private final class Box: ObservableObject {
        @Published var block = EditableBlock(kind: .paragraph, text: "牛乳を買う")
        @Published var focusedID: String?
    }

    private struct ChangingHost: View {
        @ObservedObject var box: Box

        var body: some View {
            EditableLineRow(
                id: "0",
                block: box.block,
                number: 1,
                text: .constant("牛乳を買う"),
                focusedID: $box.focusedID,
                cursorRequest: .constant(nil),
                toolbar: KeyboardToolbar(current: .paragraph, onPick: { _ in }, onDone: {}),
                onToggle: {},
                onReturn: { _ in },
                onBackspaceAtStart: {}
            )
        }
    }

    /// 空の箇条書きで改行したときや、行頭に「- 」と打ったときなど、行の種類が変わってもキーボードが隠れない（issue #95）。
    func testKeyboardStaysWhenKindChanges() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let box = Box()
        window.rootViewController = UIHostingController(rootView: ChangingHost(box: box))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        for _ in 0 ..< 100 where Self.fields(in: window).isEmpty { try await Task.sleep(for: .milliseconds(100)) }
        let field = try XCTUnwrap(Self.fields(in: window).first)
        XCTAssertTrue(field.becomeFirstResponder())
        try await Task.sleep(for: .milliseconds(700))

        var hides = 0
        let observer = NotificationCenter.default.addObserver(
            forName: UIResponder.keyboardWillHideNotification, object: nil, queue: nil
        ) { _ in hides += 1 }
        defer { NotificationCenter.default.removeObserver(observer) }
        for kind in Self.kinds.dropFirst() + [.paragraph] {
            box.block = box.block.converted(to: kind)
            try await Task.sleep(for: .milliseconds(200))
            XCTAssertTrue(Self.fields(in: window).first === field, "\(kind)：入力欄が同じまま")
            XCTAssertTrue(field.isFirstResponder, "\(kind)：書いている途中のまま")
        }
        XCTAssertEqual(hides, 0, "キーボードが隠れた回数")
    }

    /// 行の間隔は、iPhoneのNotionの画像から測った値に合わせる。
    func testLineSpacingMatchesNotion() {
        for (kind, next, distance) in [
            (EditableBlock.Kind.paragraph, BodyText.Next.text, 40.2), (.paragraph, .list, 40.2), (.quote, .text, 40.2),
            (.bulletedListItem, .list, 30), (.numberedListItem, .list, 30), (.bulletedListItem, .text, 40.2),
        ] {
            let one = rowHeight(kind, "牛乳を買う", next: next)
            let two = rowHeight(kind, "牛乳を買う\n卵を買う", next: next)
            XCTAssertEqual(two - one, 24, accuracy: 0.7, "\(kind)：折り返した行の間")
            XCTAssertEqual(one, distance, accuracy: 0.7, "\(kind)：次の行まで")
        }
    }

    /// iPhoneの文字サイズの設定が小さくても、本文は縮めない。大きければ広げる。
    func testBodyTextNeverShrinks() {
        let small = UITraitCollection(preferredContentSizeCategory: .small)
        let large = UITraitCollection(preferredContentSizeCategory: .accessibilityLarge)
        XCTAssertEqual(BodyText.scaled(16, compatibleWith: small), 16)
        XCTAssertGreaterThan(BodyText.scaled(16, compatibleWith: large), 16)
    }

    /// 一覧の文字も、大きい設定では広げ、小さい設定では縮めない。特大の設定では広げるのを止める。
    func testListTextFollowsLargerSettingsUpToALimit() {
        XCTAssertEqual(ListText.scaled(13, for: .xSmall), 13)
        XCTAssertEqual(ListText.scaled(13, for: .large), 13)
        XCTAssertGreaterThan(ListText.scaled(13, for: .xLarge), 13)
        XCTAssertEqual(ListText.scaled(13, for: .accessibility5), ListText.scaled(13, for: .xxxLarge))
    }

    private func rowHeight(_ kind: EditableBlock.Kind, _ text: String, next: BodyText.Next) -> CGFloat {
        let row = EditableLineRow(
            id: "0",
            block: EditableBlock(kind: kind, text: text),
            number: 1,
            text: .constant(text),
            focusedID: .constant(nil),
            cursorRequest: .constant(nil),
            toolbar: KeyboardToolbar(current: .paragraph, onPick: { _ in }, onDone: {}),
            next: next,
            onToggle: {},
            onReturn: { _ in },
            onBackspaceAtStart: {}
        )
        return UIHostingController(rootView: row).sizeThatFits(in: CGSize(width: 345, height: 2000)).height
    }

    private static func fields(in view: UIView) -> [LineUITextView] {
        ((view as? LineUITextView).map { [$0] } ?? []) + view.subviews.flatMap { fields(in: $0) }
    }
}

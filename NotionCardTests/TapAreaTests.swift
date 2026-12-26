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

        let frames = fields.map { $0.convert($0.bounds, to: nil) }
        let top = try XCTUnwrap(frames.map(\.minY).min())
        let bottom = try XCTUnwrap(frames.map(\.maxY).max())
        let x = try XCTUnwrap(frames.first).midX
        let dead = stride(from: top + 1, to: bottom - 1, by: 2).filter { y in
            !(window.hitTest(CGPoint(x: x, y: y), with: nil) is LineUITextView)
        }
        XCTAssertEqual(dead, [], "押しても書き始められない高さがある（行の範囲 \(top)〜\(bottom)）")

        // 1行のToDoは、行の高さ48ptのどこを押しても書ける
        let toDo = try XCTUnwrap(fields.first { $0.lineID == "\(Self.kinds.firstIndex(of: .toDo) ?? -1)" })
        XCTAssertGreaterThanOrEqual(toDo.bounds.height, 44)
    }

    private static func fields(in view: UIView) -> [LineUITextView] {
        ((view as? LineUITextView).map { [$0] } ?? []) + view.subviews.flatMap { fields(in: $0) }
    }
}

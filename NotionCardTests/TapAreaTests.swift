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

    private static func fields(in view: UIView) -> [LineUITextView] {
        ((view as? LineUITextView).map { [$0] } ?? []) + view.subviews.flatMap { fields(in: $0) }
    }
}

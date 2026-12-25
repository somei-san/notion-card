import NoteStore
import NotionKit
import SwiftUI
import UIKit
import XCTest
@testable import NotionCard

/// 太字やリンクのある行を書く（issue #18）。実際の画面と同じく、ウィンドウに出した入力欄で確かめる。
@MainActor
final class DecoratedLineTests: XCTestCase {
    @MainActor
    private final class Box: ObservableObject {
        @Published var block: EditableBlock
        @Published var focusedID: String?
        var opened: [URL] = []
        var linkRange: Range<Int>?

        init(_ block: EditableBlock) { self.block = block }
    }

    private struct Host: View {
        @ObservedObject var box: Box

        var body: some View {
            LineTextView(
                id: "line",
                text: Binding(get: { box.block.text }, set: { box.block = box.block.replacingText(with: $0) }),
                focusedID: $box.focusedID,
                cursorRequest: .constant(nil),
                toolbar: KeyboardToolbar(current: .paragraph, onPick: { _ in }, onDone: {}),
                currentBlock: { box.block },
                onStyle: { box.block = $0 },
                onLink: { range, _ in box.linkRange = range },
                allowsDates: true
            )
            .environment(\.openURL, OpenURLAction { url in
                box.opened.append(url)
                return .handled
            })
        }
    }

    private var window: UIWindow!
    private var box: Box!
    private var field: LineUITextView!

    /// 「卵を**必ず**買う お店」（「お店」はリンク）
    override func setUp() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        box = Box(try Self.line())
        window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: Host(box: box))
        window.makeKeyAndVisible()
        await settle()
        field = try XCTUnwrap(Self.find(in: window))
    }

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
    }

    private static func line() throws -> EditableBlock {
        func piece(_ text: String, bold: Bool = false, link: String? = nil) -> String {
            """
            {"type":"text","plain_text":"\(text)","href":\(link.map { "\"\($0)\"" } ?? "null"),
             "annotations":{"bold":\(bold),"italic":false,"strikethrough":false,"underline":false,"code":false,"color":"default"}}
            """
        }
        let pieces = [piece("卵を"), piece("必ず", bold: true), piece("買う "), piece("お店", link: "https://example.com/shop")]
        let json = """
        {"object":"block","id":"line","type":"paragraph","has_children":false,"last_edited_time":"2026-12-24T11:00:00.000Z",
         "paragraph":{"color":"default","rich_text":[\(pieces.joined(separator: ","))]}}
        """
        return try XCTUnwrap(EditableBlock(Block.decode(json: Data(json.utf8))))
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

    private func isBold(_ location: Int) -> Bool {
        let font = field.textStorage.attribute(.font, at: location, effectiveRange: nil) as? UIFont
        return font?.fontDescriptor.symbolicTraits.contains(.traitBold) == true
    }

    private func link(_ location: Int) -> String? {
        field.textStorage.attribute(.noteLink, at: location, effectiveRange: nil) as? String
    }

    private func rect(of range: NSRange) throws -> CGRect {
        let start = try XCTUnwrap(field.position(from: field.beginningOfDocument, offset: range.location))
        let end = try XCTUnwrap(field.position(from: start, offset: range.length))
        return field.firstRect(for: try XCTUnwrap(field.textRange(from: start, to: end)))
    }

    func testShowsDecoration() {
        XCTAssertEqual(field.text, "卵を必ず買う お店")
        XCTAssertEqual((0 ..< 9).map(isBold), [false, false, true, true, false, false, false, false, false])
        XCTAssertNil(link(6))
        XCTAssertEqual(link(7), "https://example.com/shop")
    }

    func testTypingInBoldStaysBoldAndKeepsCursor() async {
        field.becomeFirstResponder()
        await settle()
        field.selectedRange = NSRange(location: 3, length: 0)
        field.insertText("ー")
        await settle()

        XCTAssertEqual(field.text, "卵を必ーず買う お店")
        XCTAssertEqual(box.block, try Self.line().replacingText(with: "卵を必ーず買う お店"))
        XCTAssertTrue(isBold(3))
        XCTAssertFalse(isBold(5))
        XCTAssertEqual(link(8), "https://example.com/shop")
        XCTAssertEqual(field.selectedRange, NSRange(location: 4, length: 0))
    }

    func testConvertingTextInBoldIsBoldAfterCommit() async {
        field.becomeFirstResponder()
        await settle()
        field.selectedRange = NSRange(location: 4, length: 0)
        // カーソルを動かした直後に変換を始めると、iOS 27 のキーボードが遅れて変換を取り消す（素の UITextView でも起きる）
        try? await Task.sleep(for: .milliseconds(1500))
        field.setMarkedText("ぜったい", selectedRange: NSRange(location: 4, length: 0))
        await settle()
        XCTAssertNotNil(field.markedTextRange)
        field.unmarkText()
        await settle()

        XCTAssertEqual(box.block.text, "卵を必ずぜったい買う お店")
        XCTAssertTrue(isBold(7))
        XCTAssertFalse(isBold(8))
    }

    func testTypingAfterLinkIsNotLink() async {
        field.becomeFirstResponder()
        await settle()
        field.selectedRange = NSRange(location: 9, length: 0)
        await settle()
        XCTAssertNil(field.typingAttributes[.noteLink])
        field.insertText("へ")
        await settle()

        XCTAssertEqual(box.block.text, "卵を必ず買う お店へ")
        XCTAssertEqual(link(8), "https://example.com/shop")
        XCTAssertNil(link(9))
    }

    // MARK: - 書式のボタン（issue #45）

    private var coordinator: LineTextView.Coordinator {
        get throws { try XCTUnwrap(field.delegate as? LineTextView.Coordinator) }
    }

    /// 書き始めて、書式のボタンが使えるようになるまで待つ（遅いMacでは、ウィンドウを出した直後はまだ書き始められないことがある）。
    private func focus() async {
        let deadline = ContinuousClock.now + .seconds(30)
        while !field.isFirstResponder, ContinuousClock.now < deadline {
            field.becomeFirstResponder()
            await settle()
        }
        await settle()
    }

    private func select(_ range: NSRange) async {
        field.selectedRange = range
        let deadline = ContinuousClock.now + .seconds(30)
        while (field.delegate as? LineTextView.Coordinator)?.selectedStyle == nil, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
        await settle()
    }

    func testFormatButtonsAppearOnlyWhileSelecting() async throws {
        await focus()
        XCTAssertNil(field.toolbarHost.rootView.formatting)

        await select(NSRange(location: 2, length: 2))
        let formatting = try XCTUnwrap(field.toolbarHost.rootView.formatting)
        XCTAssertTrue(formatting.style.bold)
        formatting.onLink()
        XCTAssertEqual(box.linkRange, 2 ..< 4)

        field.selectedRange = NSRange(location: 4, length: 0)
        await settle()
        XCTAssertNil(field.toolbarHost.rootView.formatting)
    }

    /// 入力がいったん途切れて戻っても、文字を選んだままなら書式のボタンを出す。
    func testFormatButtonsReturnWithFocus() async throws {
        await focus()
        await select(NSRange(location: 0, length: 2))
        field.resignFirstResponder()
        XCTAssertNil(field.toolbarHost.rootView.formatting)
        field.becomeFirstResponder()
        await settle()
        try XCTSkipIf(field.selectedRange.length == 0, "このiOSでは、途切れると選択も消える")
        XCTAssertNotNil(field.toolbarHost.rootView.formatting)
    }

    func testFormatButtonKeepsSelectionAndToggles() async throws {
        await focus()
        await select(NSRange(location: 0, length: 4))
        XCTAssertEqual(try coordinator.selectedStyle?.style.bold, false, "一部だけ太字なら付いていない")

        try coordinator.toggleStyle(\.bold, in: field)
        await settle()
        XCTAssertEqual(box.block.commonStyle(in: 0 ..< 4).bold, true)
        XCTAssertTrue(isBold(0))
        XCTAssertFalse(isBold(4))
        XCTAssertEqual(field.selectedRange, NSRange(location: 0, length: 4))

        try coordinator.toggleStyle(\.bold, in: field)
        await settle()
        XCTAssertFalse(isBold(2))
        XCTAssertEqual(box.block.text, "卵を必ず買う お店")
        XCTAssertEqual(link(7), "https://example.com/shop", "ほかの文字はそのまま")
    }

    /// コードを付けても選んだままで、書式のボタンが残る。選び直しても出る。
    func testCodeKeepsSelectionAndFormatButtons() async throws {
        await focus()
        await select(NSRange(location: 0, length: 4))
        try coordinator.toggleStyle(\.code, in: field)
        await settle()
        XCTAssertEqual(box.block.commonStyle(in: 0 ..< 4).code, true)
        XCTAssertEqual(field.selectedRange, NSRange(location: 0, length: 4))
        XCTAssertEqual(field.toolbarHost.rootView.formatting?.style.code, true)
        // 文字の後ろに、角丸の囲みを1つ描く
        XCTAssertEqual(field.codeBoxes.count, 1)
        XCTAssertGreaterThan(try XCTUnwrap(field.codeBoxes.first).frame.height, 12)

        field.selectedRange = NSRange(location: 4, length: 0)
        await settle()
        await select(NSRange(location: 1, length: 2))
        XCTAssertEqual(field.toolbarHost.rootView.formatting?.style.code, true)
    }

    /// 囲みは、行のどこにあっても、隣が日本語でも英数字でも、文字の左右に同じくらいの余白を付ける。
    func testCodeBoxSurroundsText() async throws {
        await focus()
        for (before, code, after) in [
            ("", "予約", "を見る"), ("まず", "予約", "を見る"), ("まず", "予約", ""),
            ("5", "予約", "の奥"), ("use", "予約", "now"), ("まず", "npm", "を打つ"), ("use", "npm", "now"),
        ] {
            let name = "\(before)[\(code)]\(after)"
            box.block = box.block.replacingText(with: "")
            box.block = box.block.replacingText(with: before + code + after)
            await settle()
            let range = NSRange(location: before.utf16.count, length: code.utf16.count)
            await select(range)
            try coordinator.toggleStyle(\.code, in: field)
            await settle()
            field.selectedRange = NSRange(location: 0, length: 0)
            await settle()
            field.layoutIfNeeded()

            XCTAssertEqual(field.codeBoxes.count, 1, name)
            let frame = try XCTUnwrap(field.codeBoxes.first, name).frame
            let text = try XCTUnwrap(redInk(), "赤い文字が見つからない \(name)")
            // 文字そのものの左右にも、1pt前後の空きがある
            let (left, right) = (text.lowerBound - frame.minX, frame.maxX - text.upperBound)
            XCTAssertTrue((3 ... 5.5).contains(left), "左の余白 \(left) \(name)")
            XCTAssertTrue((3 ... 5.5).contains(right), "右の余白 \(right) \(name)")
        }
    }

    /// 画面に描かれた赤い文字の、左端と右端。
    private func redInk() -> ClosedRange<CGFloat>? {
        let scale: CGFloat = 3
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        let bounds = field.bounds
        let image = UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in
            field.drawHierarchy(in: bounds, afterScreenUpdates: true)
        }
        guard let cgImage = image.cgImage else { return nil }
        let (width, height) = (cgImage.width, cgImage.height)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        let columns = (0 ..< width).filter { x in
            (0 ..< height).contains { y in
                let i = (y * width + x) * 4
                return Int(pixels[i]) > Int(pixels[i + 1]) + 60 && Int(pixels[i]) > Int(pixels[i + 2]) + 60
            }
        }
        guard let first = columns.first, let last = columns.last else { return nil }
        return CGFloat(first) / scale ... CGFloat(last + 1) / scale
    }

    /// 日本語のフォントには斜体が無いので、傾けて描く。
    func testItalicSlantsJapanese() async throws {
        await focus()
        await select(NSRange(location: 0, length: 4))
        try coordinator.toggleStyle(\.italic, in: field)
        await settle()
        func slant(_ location: Int) -> CGFloat {
            guard let font = field.textStorage.attribute(.font, at: location, effectiveRange: nil) as? UIFont else { return 0 }
            return CTFontGetMatrix(font as CTFont).c
        }
        XCTAssertGreaterThan(slant(0), 0.1)
        XCTAssertGreaterThan(slant(2), 0.1, "太字でも傾く")
        XCTAssertTrue(isBold(2))
        XCTAssertEqual(slant(4), 0)

        try coordinator.toggleStyle(\.italic, in: field)
        await settle()
        XCTAssertEqual(slant(0), 0)
    }

    func testColorsReplaceKeyboardUntilSelectionEnds() async throws {
        await focus()
        await select(NSRange(location: 0, length: 2))
        try coordinator.openColors(in: field)
        await settle()
        XCTAssertNotNil(field.inputView)
        XCTAssertEqual(field.selectedRange, NSRange(location: 0, length: 2))

        try coordinator.setColor(.redBackground, in: field)
        await settle()
        XCTAssertEqual(box.block.commonStyle(in: 0 ..< 2).color, .redBackground)
        XCTAssertNotNil(field.inputView, "続けて選び直せる")

        field.selectedRange = NSRange(location: 1, length: 0)
        await settle()
        XCTAssertNil(field.inputView, "選ぶのをやめたらキーボードに戻る")
        XCTAssertTrue(field.isFirstResponder)
    }

    func testTapOnLinkOpensAndRightMarginDoesNot() async throws {
        let rect = try rect(of: NSRange(location: 7, length: 2))
        let onLink = CGPoint(x: rect.midX, y: rect.midY)
        let url = try XCTUnwrap(field.link(at: onLink))
        XCTAssertNil(field.link(at: CGPoint(x: rect.maxX + 20, y: rect.midY)), "右の余白はカーソルを入れる")
        XCTAssertNil(field.link(at: CGPoint(x: 4, y: rect.midY)))

        field.onLinkTap?(url)
        XCTAssertEqual(box.opened, [URL(string: "https://example.com/shop")])
        XCTAssertFalse(field.isFirstResponder)
    }

    func testLongPressOnLinkStartsWriting() async throws {
        let rect = try rect(of: NSRange(location: 7, length: 2))
        field.placeCursor(at: CGPoint(x: rect.midX, y: rect.midY))
        await settle()
        XCTAssertTrue(field.isFirstResponder)
        XCTAssertEqual(field.selectedRange, NSRange(location: 8, length: 0))
        XCTAssertEqual(box.opened, [])
    }
}

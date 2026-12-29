import NotionKit
import SwiftUI
import UIKit
import XCTest
@testable import NotionCard

/// キーボードの上のバーと、画面の下の余白。実際の画面と同じく、ウィンドウに出した入力欄で確かめる。
@MainActor
final class KeyboardBarTests: XCTestCase {
    @MainActor
    private final class Box: ObservableObject {
        @Published var texts = ["", DateMention(start: "2026-12-25").token + " まで"]
        @Published var focusedID: String?
        @Published var cursorRequest: LineTextView.CursorRequest?
    }

    private struct Host: View {
        @ObservedObject var box: Box

        var body: some View {
            ScrollView {
                VStack {
                    ForEach(box.texts.indices, id: \.self) { index in
                        LineTextView(
                            id: "\(index)",
                            text: $box.texts[index],
                            focusedID: $box.focusedID,
                            cursorRequest: $box.cursorRequest,
                            toolbar: KeyboardToolbar(current: .paragraph, onPick: { _ in }, onDone: {}),
                            allowsDates: true
                        )
                    }
                }
            }
            .overlay(alignment: .bottom) { Guide().frame(height: 52) }
            .modifier(KeyboardInset())
        }
    }

    /// 全文画面の下に出す案内の代わり
    private struct Guide: UIViewRepresentable {
        final class Marker: UIView {}

        func makeUIView(context: Context) -> Marker { Marker() }
        func updateUIView(_ view: Marker, context: Context) {}
    }

    private var window: UIWindow!
    private var box: Box!
    private var fields: [LineUITextView] = []
    private var scroll: UIScrollView!

    override func setUp() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        box = Box()
        window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: Host(box: box))
        window.makeKeyAndVisible()
        await settle()
        // 遅いMac（CIなど）では、入力欄が出るまでに時間がかかることがある
        for _ in 0 ..< 100 where Self.all(LineUITextView.self, in: window).count < 2 {
            try await Task.sleep(for: .milliseconds(100))
        }
        fields = Self.all(LineUITextView.self, in: window)
            .sorted { $0.convert(CGPoint.zero, to: nil).y < $1.convert(CGPoint.zero, to: nil).y }
        XCTAssertEqual(fields.count, 2)
        scroll = try XCTUnwrap(Self.all(UIScrollView.self, in: window).first { !($0 is UITextView) })
    }

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
    }

    private static func all<T: UIView>(_ type: T.Type, in view: UIView) -> [T] {
        ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { all(type, in: $0) }
    }

    /// 画面の下の余白がバーの上端とそろうまで待つ。動きが終わるまでの時間は実行機で変わるため
    /// （そろわなければ、続く確認で失敗する）。
    /// バーの高さが変わるときは `barHeight` を渡す。変わる前の高さのままでも、余白はそろっているため。
    private func settle(barHeight: CGFloat? = nil) async {
        try? await Task.sleep(for: .milliseconds(700))
        for _ in 0 ..< 50 {
            let bar = fields.first { $0.isFirstResponder }?.bar
            let isBarReady = barHeight == nil || bar?.bounds.height == barHeight
            guard let scroll, !isBarReady || abs(scroll.adjustedContentInset.bottom - expectedInset) > 0.5 else { return }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    private func focus(_ index: Int) async {
        fields[index].becomeFirstResponder()
        await settle()
        XCTAssertTrue(fields[index].isFirstResponder)
    }

    /// 画面の下の余白が、バーの上端とそろっているか。
    private func assertInsetMatchesBar(_ field: LineUITextView, height: CGFloat, _ message: String, line: UInt = #line) {
        XCTAssertEqual(field.bar.bounds.height, height, accuracy: 0.5, message, line: line)
        let measured = Self.all(KeyboardHeightView.self, in: window).first?.measurements ?? "測るビューが無い"
        XCTAssertEqual(scroll.adjustedContentInset.bottom, expectedInset, accuracy: 0.5, "\(message)（\(measured)、スクロールの枠 \(scroll.convert(scroll.bounds, to: nil))、contentInset \(scroll.contentInset.bottom)、safeArea \(scroll.safeAreaInsets.bottom)）", line: line)
        let guide = Self.all(Guide.Marker.self, in: window).first
        XCTAssertEqual(
            guide.map { window.bounds.height - $0.convert($0.bounds, to: nil).maxY } ?? -1, expectedInset, accuracy: 0.5,
            "\(message)：下の案内がバーのすぐ上にある", line: line
        )
    }

    /// 書いている行のバーの上端から下。書いていなければ、ホームバーの分だけ。
    private var expectedInset: CGFloat {
        let bar = fields.first { $0.isFirstResponder }?.bar
        let top = bar.map { $0.convert($0.bounds, to: nil).minY } ?? window.bounds.height
        return max(window.bounds.height - top, window.safeAreaInsets.bottom)
    }

    func testInsetFollowsBarAcrossLinesAndHeights() async throws {
        let row = KeyboardToolbar.height(rows: 1), dates = KeyboardToolbar.height(rows: 3)
        await focus(0)
        assertInsetMatchesBar(fields[0], height: row, "書き始めたとき")
        await focus(1)
        assertInsetMatchesBar(fields[1], height: row, "ほかの行へ移ったとき")
        await focus(0)
        assertInsetMatchesBar(fields[0], height: row, "戻ったとき")

        fields[0].setMarkedText("@", selectedRange: NSRange(location: 1, length: 0))
        await settle(barHeight: dates)
        assertInsetMatchesBar(fields[0], height: dates, "日付の候補を出したとき")
        XCTAssertNotNil(fields[0].markedTextRange, "高さが変わっても変換は切れない")

        fields[0].setMarkedText("あ", selectedRange: NSRange(location: 1, length: 0))
        await settle(barHeight: row)
        assertInsetMatchesBar(fields[0], height: row, "候補が消えたとき")
        XCTAssertNotNil(fields[0].markedTextRange)
        XCTAssertEqual(fields[0].text, "あ")
    }

    /// 画面の更新で行を書き始める直前に、ほかの行を押したとき。
    func testLaterFocusWinsOverPendingFocus() async {
        box.focusedID = "0"
        window.layoutIfNeeded()
        XCTAssertFalse(fields[0].isFirstResponder)
        await focus(1)
        XCTAssertEqual(box.focusedID, "1")
    }

    /// 改行で下に行ができて、そこへ移るとき、キーボードが途中で隠れない（issue #95）。
    func testKeyboardStaysWhileMovingToNewLine() async throws {
        await focus(0)
        var hides = 0
        let observer = NotificationCenter.default.addObserver(
            forName: UIResponder.keyboardWillHideNotification, object: nil, queue: nil
        ) { _ in hides += 1 }
        defer { NotificationCenter.default.removeObserver(observer) }

        for index in 2 ..< 5 {
            box.texts.append("")
            box.cursorRequest = .init(id: "\(index)", offset: 0)
            box.focusedID = "\(index)"
            for _ in 0 ..< 50 where LineUITextView.focused?.lineID != "\(index)" {
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTAssertEqual(LineUITextView.focused?.lineID, "\(index)", "新しい行へ移る")
            XCTAssertEqual(box.focusedID, "\(index)")
        }
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertEqual(hides, 0, "キーボードが隠れた回数")

        // 閉じるときは、ちゃんと隠れる
        box.focusedID = nil
        for _ in 0 ..< 50 where LineUITextView.focused != nil { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertNil(LineUITextView.focused)
    }

    func testInsetFollowsCalendar() async throws {
        let field = fields[1]
        let coordinator = try XCTUnwrap(field.delegate as? LineTextView.Coordinator)
        await focus(1)
        coordinator.openCalendar(at: 0, in: field)
        await settle()
        assertInsetMatchesBar(field, height: KeyboardToolbar.height(rows: 1), "カレンダーを開いたとき")
        coordinator.closeCalendar(in: field)
        await settle()
        assertInsetMatchesBar(field, height: KeyboardToolbar.height(rows: 1), "キーボードに戻ったとき")

        box.focusedID = nil
        await settle()
        XCTAssertFalse(field.isFirstResponder)
        XCTAssertEqual(scroll.adjustedContentInset.bottom, window.safeAreaInsets.bottom, accuracy: 0.5, "閉じたら余白も無くなる")

        coordinator.openCalendar(at: 0, in: field)
        await settle(barHeight: 0)
        assertInsetMatchesBar(field, height: 0, "カレンダーだけを開いたとき")
    }

    /// 「Aa」が丸いボタンの上下の中央にあるか（上へずれると、上側が切れる）。
    func testBarContentIsCentered() async throws {
        await focus(0)
        let bar = fields[0].bar
        let button = CGRect(
            x: KeyboardToolbar.sideMargin, y: KeyboardToolbar.topMargin,
            width: KeyboardToolbar.rowHeight, height: KeyboardToolbar.rowHeight
        )
        // 丸の内側だけを見る
        let rows = try Self.rows(of: bar, in: button.insetBy(dx: 8, dy: 8)) { pixel, corner in
            zip(pixel, corner).contains { abs(Int($0) - Int($1)) > 60 }
        }
        let first = try XCTUnwrap(rows.first), last = try XCTUnwrap(rows.last)
        XCTAssertEqual((first + last) / 2, button.midY, accuracy: 4)
    }

    /// 2つの丸いボタンの間を押すと、後ろの本文に届く。ボタンの上では届かない。
    func testTouchesBetweenButtonsReachTheText() async throws {
        await focus(0)
        let bar = fields[0].bar
        let y = KeyboardToolbar.topMargin + KeyboardToolbar.rowHeight / 2
        let hit = { (x: CGFloat) in bar.hitTest(CGPoint(x: x, y: y), with: nil) }
        let button = KeyboardToolbar.sideMargin + KeyboardToolbar.rowHeight / 2
        XCTAssertNil(hit(bar.bounds.midX), "間を押したとき")
        // iOS 26までは、キーボードを載せているiOSの部品がバーの後ろで受け取ってしまい、本文までは届かない
        if #available(iOS 27, *) {
            let barWindow = try XCTUnwrap(bar.window)
            XCTAssertNil(barWindow.hitTest(bar.convert(CGPoint(x: bar.bounds.midX, y: y), to: nil), with: nil), "本文まで届く")
        }
        XCTAssertNotNil(hit(button), "左のボタンを押したとき")
        XCTAssertNotNil(hit(bar.bounds.width - button), "閉じるボタンを押したとき")
    }

    func testClearButtonKeepsItsTextWithTime() async throws {
        let calendar = UIHostingController(rootView: DateCalendarView(
            date: DateMention(start: "2026-12-25T09:00:00+09:00"), onChange: { _ in }, onClear: {}, onClose: {}
        ))
        calendar.safeAreaRegions = []
        let height = DateCalendarView.height(showsGrabber: false)
        let view = try XCTUnwrap(calendar.view)
        view.frame = CGRect(x: 0, y: 0, width: 390, height: height)
        window.rootViewController?.view.addSubview(view)
        await settle()
        let columns = try Self.columns(of: view, in: CGRect(x: 0, y: height - 50, width: 390, height: 50)) { pixel, _ in
            Int(pixel[0]) > Int(pixel[1]) + 80 && Int(pixel[0]) > Int(pixel[2]) + 80
        }
        let first = try XCTUnwrap(columns.first, "「クリア」の赤い文字がある"), last = try XCTUnwrap(columns.last)
        XCTAssertGreaterThan(last - first, 35, "3文字ぶんの幅がある")
    }

    // MARK: - 描いた画像を調べる

    private typealias Match = (_ pixel: [UInt8], _ corner: [UInt8]) -> Bool

    private static func rows(of view: UIView, in rect: CGRect, where match: Match) throws -> [CGFloat] {
        try points(of: view, in: rect, where: match).map(\.y).sorted()
    }

    private static func columns(of view: UIView, in rect: CGRect, where match: Match) throws -> [CGFloat] {
        try points(of: view, in: rect, where: match).map(\.x).sorted()
    }

    /// 条件に合う点（`view` の座標）。`corner` は範囲の左上の色＝下地。
    private static func points(of view: UIView, in rect: CGRect, where match: Match) throws -> [CGPoint] {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(bounds: view.bounds, format: format).image { context in
            // 下地が透けるので、白い紙の上に描く
            UIColor.white.setFill()
            context.fill(view.bounds)
            view.drawHierarchy(in: view.bounds, afterScreenUpdates: true)
        }
        let width = Int(view.bounds.width), height = Int(view.bounds.height)
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(try XCTUnwrap(image.cgImage), in: CGRect(x: 0, y: 0, width: width, height: height))
        let bytes = [UInt8](Data(bytes: try XCTUnwrap(context.data), count: width * height * 4))
        let pixel = { (x: Int, y: Int) in Array(bytes[(y * width + x) * 4 ..< (y * width + x) * 4 + 3]) }
        let corner = pixel(Int(rect.minX), Int(rect.minY))
        return (Int(rect.minY) ..< Int(rect.maxY)).flatMap { y in
            (Int(rect.minX) ..< Int(rect.maxX)).compactMap { x in
                match(pixel(x, y), corner) ? CGPoint(x: x, y: y) : nil
            }
        }
    }
}

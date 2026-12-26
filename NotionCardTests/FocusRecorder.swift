import UIKit
import XCTest
@testable import NotionCard

/// 入力欄が書いている状態でなくなったとき、何がそうしたかを残す。
/// iOS 26の遅いMacでまれに起きるが、重くして繰り返しても再現せず、原因が分かっていない（12/27）。
/// 結果のまとめには `error:` の行だけが出るので、呼び出し元は1行ずつ失敗として出す。
@MainActor
final class FocusRecorder {
    private final class Log: @unchecked Sendable {
        var lines: [String] = []
    }

    private let field: LineUITextView
    private let log = Log()
    private var observers: [NSObjectProtocol] = []

    init(_ field: LineUITextView) {
        self.field = field
        let log = log
        func observe(_ name: Notification.Name, object: Any?, _ label: String, withCallers: Bool = false) {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: nil) { _ in
                log.lines.append(label)
                if withCallers { log.lines += Thread.callStackSymbols.dropFirst(3).prefix(25) }
            })
        }
        observe(UITextView.textDidBeginEditingNotification, object: field, "書き始めた")
        observe(UITextView.textDidEndEditingNotification, object: field, "手放した。呼び出し元：", withCallers: true)
        observe(UIWindow.didResignKeyNotification, object: nil, "どれかのウィンドウがキーでなくなった")
        observe(UIApplication.willResignActiveNotification, object: nil, "アプリが手前でなくなった")
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    func assertFocused(_ message: String, file: StaticString = #filePath, line: UInt = #line) {
        guard !field.isFirstResponder else { return }
        XCTFail("\(message)（キーのウィンドウ：\(field.window?.isKeyWindow ?? false)）", file: file, line: line)
        for entry in log.lines { XCTFail(entry, file: file, line: line) }
    }
}

import UIKit
import XCTest
@testable import NotionCard

/// 入力欄が書いている状態でなくなったとき、何がそうしたかを残す。
/// iOS 26の遅いMacでは、シミュレーターのキーボードのプロセスとの接続が切れて、iOSが手放すことがある（12/27に記録）。
/// アプリのせいではないので、その場合だけは書き始め直す。ほかの理由で手放したら失敗にする。
/// 結果のまとめには `error:` の行だけが出るので、呼び出し元は1行ずつ失敗として出す。
@MainActor
final class FocusRecorder {
    private final class Log: @unchecked Sendable {
        var lines: [String] = []
        /// 最後に手放したのが、キーボードのプロセスとの接続が切れたせいか
        var isKeyboardServiceLost = false
        var hasLostKeyboardService = false
    }

    private let field: LineUITextView?
    private let log = Log()
    private var observers: [NSObjectProtocol] = []

    /// 記録してからこれまでに、一度でも接続が切れて手放したか
    var hasLostKeyboardService: Bool { log.hasLostKeyboardService }
    /// 記録した行。落ちたときに理由が分かるように出す
    var lines: [String] { log.lines }

    /// - Parameter field: 見る入力欄。行を移るテストでは nil にして、全部の入力欄を見る
    init(_ field: LineUITextView?) {
        self.field = field
        let log = log
        func observe(_ name: Notification.Name, object: Any?, _ label: String, withCallers: Bool = false) {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: nil) { _ in
                log.lines.append(label)
                guard withCallers else { return }
                let callers = Thread.callStackSymbols.dropFirst(3).prefix(25)
                log.lines += callers
                log.isKeyboardServiceLost = callers.contains { $0.contains("_UIRemoteKeyboards queue_failedConnection") }
                if log.isKeyboardServiceLost { log.hasLostKeyboardService = true }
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
        guard let field else { return XCTFail("見る入力欄が無い", file: file, line: line) }
        if !field.isFirstResponder, log.isKeyboardServiceLost { field.becomeFirstResponder() }
        guard !field.isFirstResponder else { return }
        XCTFail("\(message)（キーのウィンドウ：\(field.window?.isKeyWindow ?? false)）", file: file, line: line)
        for entry in log.lines { XCTFail(entry, file: file, line: line) }
    }
}

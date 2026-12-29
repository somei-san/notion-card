import SwiftUI

/// 画面の上のバーの操作ボタン。文字ではなく記号で出す。読み上げには文字の名前を使う。
/// iPhoneの設定「枠線を表示」がオンでも、記号なら下線が付かず、枠の中で窮屈にならない。
struct BarSymbolButton: View {
    enum Symbol: String {
        /// 画面を閉じる、変更を捨ててやめる
        case close = "xmark"
        /// 変更を残して終える
        case done = "checkmark"
        case reorder = "arrow.up.arrow.down"
    }

    private let title: String
    private let symbol: Symbol
    private let action: () -> Void

    init(_ title: String, _ symbol: Symbol, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol.rawValue)
        }
        .accessibilityLabel(title)
    }
}

import SwiftUI

/// 見た目を比べるための試作（マージしない枝）。環境変数 BUTTON_PROTO = now / text / mix / symbol
struct ProtoButton: View {
    enum Kind { case close, cancel, done, sort }
    let title: String
    let kind: Kind
    let action: () -> Void

    static let mode = ProcessInfo.processInfo.environment["BUTTON_PROTO"] ?? "now"

    init(_ title: String, _ kind: Kind, action: @escaping () -> Void) {
        self.title = title
        self.kind = kind
        self.action = action
    }

    private var symbol: String? {
        switch (Self.mode, kind) {
        case ("mix", .close), ("symbol", .close), ("symbol", .cancel): "xmark"
        case ("mix", .sort), ("symbol", .sort): "arrow.up.arrow.down"
        case ("symbol", .done): "checkmark"
        default: nil
        }
    }

    var body: some View {
        if let symbol {
            Button(action: action) { Image(systemName: symbol) }.accessibilityLabel(title)
        } else if Self.mode == "now" {
            Button(title, action: action)
        } else {
            Button(action: action) { Text(title).padding(.horizontal, 8) }
        }
    }
}

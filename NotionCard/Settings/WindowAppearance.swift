import SwiftUI
import UIKit

/// 選んだ外観を、ウインドウにも付ける。
/// `preferredColorScheme` だけだと、先に開いているシート（設定の画面）は、開き直すまで前の色のまま残る。
struct WindowAppearance: ViewModifier {
    let appearance: Appearance

    func body(content: Content) -> some View {
        content
            .preferredColorScheme(appearance.colorScheme)
            .onChange(of: appearance) { _, new in
                for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
                    for window in scene.windows { Self.apply(new, to: window) }
                }
            }
    }

    /// 開いているシートは、自分の色の指定を持っていることがあるので、重なった画面にも順に付ける。
    @MainActor
    static func apply(_ appearance: Appearance, to window: UIWindow) {
        window.overrideUserInterfaceStyle = appearance.interfaceStyle
        var presented = window.rootViewController?.presentedViewController
        while let screen = presented {
            screen.overrideUserInterfaceStyle = appearance.interfaceStyle
            presented = screen.presentedViewController
        }
    }
}

extension Appearance {
    var interfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .system: .unspecified
        case .light: .light
        case .dark: .dark
        }
    }
}

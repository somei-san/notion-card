import NotionKit
import SwiftUI
import UIKit

extension Color {
    /// ライトとダークで値を変える色。
    init(light: UInt32, dark: UInt32) {
        self.init(UIColor { traits in
            UIColor(rgb: traits.userInterfaceStyle == .dark ? dark : light)
        })
    }
}

extension UIColor {
    convenience init(rgb: UInt32, alpha: CGFloat = 1) {
        self.init(
            red: CGFloat((rgb >> 16) & 0xFF) / 255,
            green: CGFloat((rgb >> 8) & 0xFF) / 255,
            blue: CGFloat(rgb & 0xFF) / 255,
            alpha: alpha
        )
    }
}

/// 画面の色（モック「カード一覧」と同じ値）。カードは色分けしない（仕様4.1）。
enum Palette {
    static let ground = Color(light: 0xF6F5F2, dark: 0x121212)
    static let text = Color(light: 0x1F1F1F, dark: 0xECECEC)
    static let sub = Color(light: 0x5C5C5C, dark: 0xB4B4B4)
    static let faint = Color(light: 0x767676, dark: 0x8A8A8A)
    /// 日付（@6月21日）の `@`
    static let dateMark = Color(light: 0xA3A29E, dark: 0x6E6E6E)
    static let card = Color(light: 0xFFFFFF, dark: 0x1E1E1E)
    static let cardBorder = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.08) : UIColor(white: 0, alpha: 0.06)
    })
    static let banner = Color(light: 0xECEAE4, dark: 0x2A2A2A)
    /// 並び替えでつまんだ行の板（半分透かして使う）
    static let lifted = Color(light: 0xECEAE4, dark: 0x3A3A3A)
    static let codeBackground = Color(light: 0xF3F2EF, dark: 0x1E1E1E)
    /// 文の中のコード（Notionに近い、赤い文字と灰色の地）
    static let inlineCodeText = Color(light: 0xC7352B, dark: 0xFF7B72)
    static let inlineCodeBackground = Color(light: 0xECEBE8, dark: 0x333333)
    static let line = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.14) : UIColor(white: 0, alpha: 0.1)
    })
    /// 検索で見つかった言葉の背景
    static let searchHit = Color(light: 0xFFE9A8, dark: 0x5A4A1A)
    /// 全文の背景
    static let page = Color(light: 0xFFFFFF, dark: 0x121212)

    // 同期の知らせ（issue #25、モック「同期の見せ方（案）」）
    /// 同期できないときの薄い1行
    static let quiet = Color(light: 0x6B6B6B, dark: 0x8C8C8C)
    /// 対応が要る知らせ（接続切れ・送れない・何日も同期できない）
    static let warnAccent = Color(light: 0xA65A00, dark: 0xF5B36B)
    static let warnBackground = Color(light: 0xFFF6E5, dark: 0x2E2616)
    /// 情報の知らせ（Notionに合わせた）
    static let infoAccent = Color(light: 0x1F55C4, dark: 0x8DB4FF)
    static let infoBackground = Color(light: 0xEEF4FF, dark: 0x1C2638)
    /// 色つきのボタンの上の文字
    static let onAccent = Color(light: 0xFFFFFF, dark: 0x1F1F1F)
}

/// Notionの選択肢の色を、アプリの色に置き換える（仕様4.2）。
struct TagColors {
    /// チップの丸
    let dot: Color
    /// カードの中の小さなチップの背景
    let background: Color
    /// カードの中の小さなチップの文字
    let foreground: Color

    static func of(_ color: NotionColor) -> TagColors {
        switch color {
        case .orange, .orangeBackground:
            return TagColors(0xE8890C, light: 0xFFF1DB, dark: 0x3A2E1C, fgL: 0xA65A00, fgD: 0xF5B36B)
        case .blue, .blueBackground:
            return TagColors(0x2F6FEB, light: 0xE3EEFF, dark: 0x1E2B40, fgL: 0x1F55C4, fgD: 0x8DB4FF)
        case .green, .greenBackground:
            return TagColors(0x1F9D55, light: 0xE4F5E8, dark: 0x1E3326, fgL: 0x167A41, fgD: 0x7FD3A0)
        case .purple, .purpleBackground:
            return TagColors(0x8A4FE0, light: 0xF1E8FF, dark: 0x2E2440, fgL: 0x6B36B8, fgD: 0xC3A4F5)
        case .red, .redBackground:
            return TagColors(0xD64545, light: 0xFFE6E6, dark: 0x3D2222, fgL: 0xB03030, fgD: 0xF29A9A)
        case .yellow, .yellowBackground:
            return TagColors(0xB8A000, light: 0xFFF8C4, dark: 0x38351A, fgL: 0x7A6A00, fgD: 0xE6D36A)
        case .pink, .pinkBackground:
            return TagColors(0xD6458F, light: 0xFFE5F2, dark: 0x3D2231, fgL: 0xB0306F, fgD: 0xF29AC6)
        case .brown, .brownBackground:
            return TagColors(0x9A6B4F, light: 0xF4EAE3, dark: 0x33281F, fgL: 0x7A4F36, fgD: 0xD9B49C)
        case .gray, .grayBackground, .default:
            return TagColors(0x8A8A8A, light: 0xEFEFEC, dark: 0x262626, fgL: 0x555555, fgD: 0xC4C4C4)
        }
    }

    private init(_ dot: UInt32, light: UInt32, dark: UInt32, fgL: UInt32, fgD: UInt32) {
        self.dot = Color(UIColor(rgb: dot))
        background = Color(light: light, dark: dark)
        foreground = Color(light: fgL, dark: fgD)
    }
}

import SwiftUI
import UIKit

/// 一覧と検索結果の文字の大きさ。アプリの設定の倍率（`TextScale`）を掛ける。全文（`BodyText`）と同じく、iPhoneの文字サイズの設定が大きければ広げ、小さくても縮めない。
enum ListText {
    /// ここより大きい設定（アクセシビリティの特大サイズ）でも、この大きさで止める。2列のカードに文字が入らなくなるため
    static let largest: DynamicTypeSize = .xxxLarge

    static func scaled(_ size: CGFloat, for type: DynamicTypeSize, scale: CGFloat = TextScale.current) -> CGFloat {
        let category = UIContentSizeCategory(min(type, largest))
        return BodyText.scaled(size * scale, compatibleWith: UITraitCollection(preferredContentSizeCategory: category))
    }
}

private struct ListFont: ViewModifier {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.textScale) private var textScale
    let size: CGFloat
    let weight: Font.Weight

    func body(content: Content) -> some View {
        content.font(.system(size: ListText.scaled(size, for: typeSize, scale: textScale), weight: weight))
    }
}

extension View {
    /// 一覧の文字。`size` は標準の設定での大きさ。
    func listFont(_ size: CGFloat, weight: Font.Weight = .regular) -> some View {
        modifier(ListFont(size: size, weight: weight))
    }
}

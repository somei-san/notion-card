import SwiftUI
import UIKit

/// 一覧と検索結果の文字の大きさ。全文（`BodyText`）と同じく、iPhoneの文字サイズの設定が大きければ広げ、小さくても縮めない。
enum ListText {
    /// ここより大きい設定（アクセシビリティの特大サイズ）でも、この大きさで止める。2列のカードに文字が入らなくなるため
    static let largest: DynamicTypeSize = .xxxLarge

    static func scaled(_ size: CGFloat, for type: DynamicTypeSize) -> CGFloat {
        let category = UIContentSizeCategory(min(type, largest))
        return BodyText.scaled(size, compatibleWith: UITraitCollection(preferredContentSizeCategory: category))
    }
}

private struct ListFont: ViewModifier {
    @Environment(\.dynamicTypeSize) private var typeSize
    let size: CGFloat
    let weight: Font.Weight

    func body(content: Content) -> some View {
        content.font(.system(size: ListText.scaled(size, for: typeSize), weight: weight))
    }
}

extension View {
    /// 一覧の文字。`size` は標準の設定での大きさ。
    func listFont(_ size: CGFloat, weight: Font.Weight = .regular) -> some View {
        modifier(ListFont(size: size, weight: weight))
    }
}

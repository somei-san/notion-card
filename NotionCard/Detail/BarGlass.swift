import SwiftUI

/// キーボードの上のボタンや候補の下地。後ろの本文が、キーボードと同じように透ける（docs/editing.md 2.2）。
extension View {
    /// `id` を付けると、同じ `id` の下地どうしが、切り替わるときに形をつなげて変わる（iOS 26から）。
    @ViewBuilder
    func barGlass(_ shape: some Shape, id: String? = nil, in namespace: Namespace.ID) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26, *) {
            glassEffect(.regular, in: shape).glassEffectID(id, in: namespace)
        } else {
            barMaterial(shape)
        }
        #else
        barMaterial(shape)
        #endif
    }

    /// キーボードの代わりに出すもの（カレンダー、文字の色）の下地。
    /// iOS 26からは、キーボードと同じ下地をiOSが後ろに敷く。重ねて敷くと、二重に見えて色も変わる。
    @ViewBuilder
    func inputPanelBackground() -> some View {
        if #available(iOS 26, *) {
            self
        } else {
            barMaterial(UnevenRoundedRectangle(topLeadingRadius: 26, topTrailingRadius: 26, style: .continuous))
        }
    }

    private func barMaterial(_ shape: some Shape) -> some View {
        background(.regularMaterial, in: shape)
            .overlay(shape.stroke(Palette.line, lineWidth: 0.5))
    }
}

/// 離れた下地どうしを、切り替わるときに形をつなげて動かすための入れ物。
struct BarGlassGroup<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        #if compiler(>=6.2)
        if #available(iOS 26, *) {
            GlassEffectContainer { content }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

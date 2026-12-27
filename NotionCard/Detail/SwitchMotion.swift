import SwiftUI
import UIKit

/// 操作で表示が切り替わるときの動き（docs/spec.md 4.12、issue #137）。
/// 秒数は、どの場面でも同じにする。変えるときはここだけを直す。
enum SwitchMotion {
    static let duration: TimeInterval = 0.25

    /// `withAnimation` に渡す動き。iOSの「視差効果を減らす」がオンなら、動かさずに切り替える。
    static func animation(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .easeInOut(duration: duration)
    }

    /// 入力欄の文字の見た目を、前の見た目から溶けるように変える。文字の見た目を変える直前に呼ぶ。
    /// 入力欄そのものには触らないので、カーソル、選んだ範囲、キーボードはそのまま残る。
    @MainActor
    static func fade(_ view: UIView) {
        guard view.window != nil, !UIAccessibility.isReduceMotionEnabled else { return }
        let fade = CATransition()
        fade.type = .fade
        fade.duration = duration
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        view.layer.add(fade, forKey: "SwitchMotion.fade")
    }
}

/// 「チェック済み」を開くと、上の行から順に下へ伸びるように出る。閉じるときは下の行から消える。
/// 入力欄を切り抜くとカーソルや囲みが欠けるので、切り抜かずに、薄さと位置だけを変える。
struct UnrollEffect: ViewModifier, Animatable {
    /// 0で閉じている、1で開いている
    var progress: CGFloat
    /// 上から何番目の行か
    var index: Int
    var count: Int

    nonisolated var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content
            .opacity(Self.visibility(progress: progress, index: index, count: count))
            .offset(y: (1 - progress) * -16)
    }

    /// その行がどこまで見えているか（0〜1）。上の行から順に1になる。
    /// 行が多いときに下の行が最後の一瞬で出ないよう、順番の差は全体の半分までに収める。
    nonisolated static func visibility(progress: CGFloat, index: Int, count: Int) -> CGFloat {
        let delay = count > 1 ? 0.5 * CGFloat(index) / CGFloat(count - 1) : 0
        return min(max((progress - delay) / 0.5, 0), 1)
    }
}

extension AnyTransition {
    static func unroll(index: Int, count: Int) -> AnyTransition {
        .modifier(
            active: UnrollEffect(progress: 0, index: index, count: count),
            identity: UnrollEffect(progress: 1, index: index, count: count)
        )
    }
}

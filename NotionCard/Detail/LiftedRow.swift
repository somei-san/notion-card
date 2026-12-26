import SwiftUI

/// つまんだ行の浮いた見た目と、並び替えの動き（docs/editing.md 2.6、issue #88）。
enum ReorderMotion {
    /// よける行と、離した行が収まる動き。少しだけ弾む
    static let settle = Animation.spring(response: 0.32, dampingFraction: 0.72)
    /// つかんだ行が浮く動き
    static let lift = Animation.spring(response: 0.26, dampingFraction: 0.62)
    static let liftedScale: CGFloat = 1.035
}

extension View {
    /// つかんでいる間、行を少し大きくして、下の行が透けて見える板に載せる。
    /// 指についていくずれ（offset）より内側に付ける。
    /// - Parameter inset: 板の左右の余白。負なら行の外へ広げる
    func lifted(_ isLifted: Bool, inset: CGFloat, reduceMotion: Bool) -> some View {
        background {
            if isLifted {
                LiftedPlate().padding(.horizontal, inset).transition(.opacity)
            }
        }
        .scaleEffect(isLifted && !reduceMotion ? ReorderMotion.liftedScale : 1)
        .animation(reduceMotion ? nil : ReorderMotion.lift, value: isLifted)
    }
}

/// 半分透ける板。影は板の外だけに付ける（板に透けて、色がにごらないように）。
private struct LiftedPlate: View {
    private let shape = RoundedRectangle(cornerRadius: 12)
    /// 影が広がる幅
    private let shadowReach: CGFloat = 40

    var body: some View {
        shape
            .fill(Palette.lifted.opacity(0.5))
            .overlay { shape.strokeBorder(Palette.line, lineWidth: 1) }
            .background {
                shape
                    .fill(.black)
                    .shadow(color: .black.opacity(0.28), radius: 12, y: 8)
                    .mask {
                        Rectangle()
                            .padding(-shadowReach)
                            .overlay { shape.blendMode(.destinationOut) }
                            .compositingGroup()
                    }
            }
    }
}

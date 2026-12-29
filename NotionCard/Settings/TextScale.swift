import SwiftUI

/// アプリの設定で選ぶ、文字の大きさ（issue #142）。一覧のカードも開いたノートも、同じ割合で変える。
/// iPhoneの文字サイズの設定が大きいときは、その大きさにさらに掛ける。
enum TextScale {
    /// 選べる段階。まん中が、はじめの大きさ
    static let steps: [CGFloat] = [0.85, 0.9, 0.95, 1, 1.1, 1.2, 1.35]
    static let standard = 3

    /// いま選んでいる倍率。`AppModel` が、設定を読んだときと変えたときに入れる。
    /// 開いたノートの寸法（`BodyText`）が使う。設定の後ろに見えている一覧は、すぐ変わるように環境の値（`textScale`）を使う。
    static var current: CGFloat = 1

    /// 段階の番号から倍率。範囲の外なら、はじめの大きさ。
    static func scale(step: Int) -> CGFloat {
        steps.indices.contains(step) ? steps[step] : 1
    }
}

private struct TextScaleKey: EnvironmentKey {
    static var defaultValue: CGFloat { TextScale.current }
}

extension EnvironmentValues {
    var textScale: CGFloat {
        get { self[TextScaleKey.self] }
        set { self[TextScaleKey.self] = newValue }
    }
}

/// アプリの設定の「文字の大きさ」：つまみ、見本、「初期値に戻す」。
struct TextScaleSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let step = model.settings.textSizeStep
        Section("文字の大きさ") {
            Slider(
                value: Binding(get: { Double(step) }, set: { try? model.setTextSizeStep(Int($0.rounded())) }),
                in: 0...Double(TextScale.steps.count - 1),
                step: 1
            ) {
                Text("文字の大きさ")
            } minimumValueLabel: {
                Text("あ").font(.system(size: 14)).accessibilityHidden(true)
            } maximumValueLabel: {
                Text("あ").font(.system(size: 24)).accessibilityHidden(true)
            }
            .accessibilityValue("\(TextScale.steps.count)段階の\(step + 1)")
            VStack(alignment: .leading, spacing: 6) {
                Text("基本のカレー").font(.system(size: BodyText.scaled(BodyText.heading3), weight: .bold))
                Text("弱火で30分煮込むのがこつ。").font(.system(size: BodyText.scaled(BodyText.size)))
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("見本")
            Button("初期値に戻す") { try? model.setTextSizeStep(TextScale.standard) }
                .disabled(step == TextScale.standard)
        }
        .sensoryFeedback(.selection, trigger: step)
    }
}

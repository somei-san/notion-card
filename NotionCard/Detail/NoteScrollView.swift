import SwiftUI

/// 全文画面のスクロール。中身の下は、画面の下の端までどこを押しても続きを書ける（issue #160）。
///
/// 高さはキーボードの開け閉めで細かく変わるので、ノートの画面全体を描き直さないよう、ここだけで持つ。
struct NoteScrollView<Content: View>: View {
    /// 中身の下を押したとき。書けないノートでは nil
    let onTapBelow: (() -> Void)?
    @ViewBuilder let content: Content
    @State private var height: CGFloat = 0

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                // 下の余白と高さを分け合って、本文が縮まないように
                content.fixedSize(horizontal: false, vertical: true)
                if let onTapBelow {
                    Color.clear
                        // 長いノートでも、いちばん下まで送れば押せる広さを残す
                        .frame(maxWidth: .infinity, minHeight: 280, maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .onTapGesture(perform: onTapBelow)
                        .accessibilityElement()
                        .accessibilityLabel("続きを書く")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { onTapBelow() }
                } else {
                    Color.clear.frame(height: 40)
                }
            }
            .frame(minHeight: height, alignment: .top)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
    }
}

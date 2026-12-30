import SwiftUI

/// 0件になったタグの「タグを残す／タグを削除」と、削除したあとの「元に戻す」（docs/editing.md 2.3.1）。
/// 一覧でも全文でも出せるよう、画面全体の上に重ねる。
struct TagCleanupPrompt: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        let state = model.tagCleanup
        content
            .alert(
                "タグ\(state.question?.label ?? "")を一覧から削除しますか？",
                isPresented: Binding(get: { state.question != nil }, set: { _ in })
            ) {
                Button("タグを削除", role: .destructive) { Task { await model.removeEmptiedTags() } }
                Button("タグを残す", role: .cancel) { model.keepEmptiedTags() }
            } message: {
                Text("このタグが付いたノートはもうありません。Notionのタグの一覧からも消えます。ノートは消えません。")
            }
            .overlay(alignment: .bottom) {
                if let tags = state.undoable {
                    bar("タグ\(tags.label)を削除しました") {
                        Button("元に戻す") { Task { await model.undoTagRemoval() } }
                            .accessibilityIdentifier("undo-tag-removal")
                            .font(.system(size: 14, weight: .semibold))
                            .frame(minHeight: 44)
                    }
                } else if let message = state.message {
                    bar(message) { EmptyView() }
                }
            }
            .animation(.easeOut(duration: 0.2), value: state)
    }

    private func bar(_ text: String, @ViewBuilder action: () -> some View) -> some View {
        HStack(spacing: 12) {
            Text(text)
                .font(.system(size: 14))
                .frame(maxWidth: .infinity, alignment: .leading)
            action()
        }
        .foregroundStyle(Palette.ground)
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .frame(minHeight: 48)
        .background(Palette.text, in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 14)
        // 一覧の右下の＋にかからない高さ
        .padding(.bottom, 88)
        .transition(.opacity)
    }
}

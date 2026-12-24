import SwiftUI

/// 0件になったタグの「消す／残す」と、消したあとの「元に戻す」（docs/editing.md 2.3.1）。
/// 一覧でも全文でも出せるよう、画面全体の上に重ねる。
struct TagCleanupPrompt: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        let state = model.tagCleanup
        content
            .alert(
                "\(state.question?.label ?? "")が付いたノートがなくなりました",
                isPresented: Binding(get: { state.question != nil }, set: { _ in })
            ) {
                Button("消す", role: .destructive) { Task { await model.removeEmptiedTags() } }
                Button("残す", role: .cancel) { model.keepEmptiedTags() }
            } message: {
                Text("Notionのタグの一覧からも消えます。")
            }
            .overlay(alignment: .bottom) {
                if let tags = state.undoable {
                    bar("\(tags.label)を消しました") {
                        Button("元に戻す") { Task { await model.undoTagRemoval() } }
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

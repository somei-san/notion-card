import SwiftUI

/// 行を動かすと作り直しになる。そのとき残るものと無くなるもの（docs/editing.md 2.6）。「動かした」などに続けて使う。
enum MovedLine {
    static let explanation = "行の文字と@日付はそのまま残ります。リマインドが付いている場合は解除されます。行の右端に出る期限と、コメントは消えます。その行へのリンクは、ページ全体へのリンクになります。元には戻せません。"
}

/// チェックした項目をNotionの本文でも下へ移してよいか、初めてチェックしたときに聞く内容（docs/editing.md 2.8）。
struct SinkQuestion: Equatable {
    let pageID: String
    let blockIDs: Set<String>
    /// 答える前にノートを閉じたか
    let closed: Bool

    static let title = "チェックした項目を、Notionでも下へ移しますか？"
    static let message = "文字と@日付は残りますが、リマインドは解除され、行の期限とコメントは消えます。元には戻せません。あとから設定で変えられます。"
    /// 設定でオンにするときの、くわしい説明
    static let explanation = "ノートを閉じたときなどに、このアプリでチェックを変えた項目を移します。\n\n移した" + MovedLine.explanation
}

/// チェックした直後に、ノートの上に出す。ノートを閉じても残るよう、画面全体の上に重ねる。
struct SinkQuestionPrompt: ViewModifier {
    @Environment(AppModel.self) private var model
    @State private var isReady = false

    func body(content: Content) -> some View {
        content
            // 項目が下へ動くのを見せてから聞く
            .task(id: model.sinkQuestion == nil) {
                isReady = false
                guard model.sinkQuestion != nil else { return }
                try? await Task.sleep(for: .milliseconds(500))
                if !Task.isCancelled { isReady = true }
            }
            .alert(
                SinkQuestion.title,
                // タグの「消す／残す」と重なったら、そちらが済んでから出す
                isPresented: Binding(
                    get: { isReady && model.sinkQuestion != nil && model.tagCleanup.question == nil },
                    set: { _ in }
                )
            ) {
                Button("移す") { Task { await model.answerSinkQuestion(moves: true) } }
                Button("移さない", role: .cancel) { Task { await model.answerSinkQuestion(moves: false) } }
            } message: {
                Text(SinkQuestion.message)
            }
    }
}

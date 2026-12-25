import SwiftUI

/// チェックした項目をNotionの本文でも下へ移してよいか、初めて移すときに聞く内容（docs/editing.md 2.8）。
struct SinkQuestion: Equatable {
    let pageID: String
    let blockIDs: Set<String>

    static let title = "Notionの本文でも下へ移しますか？"
    static let explanation = "ノートを閉じたときなどに、このアプリでチェックを変えた項目を移します。移した行の期限、リマインド、コメントは消えます。その行へのリンクは、ページ全体へのリンクになります。元には戻せません。"
}

/// ノートを閉じたあとに出すので、画面全体の上に重ねる。
struct SinkQuestionPrompt: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content.alert(
            SinkQuestion.title,
            // タグの「消す／残す」と重なったら、そちらが済んでから出す
            isPresented: Binding(
                get: { model.sinkQuestion != nil && model.tagCleanup.question == nil },
                set: { _ in }
            ),
            presenting: model.sinkQuestion
        ) { question in
            Button("移す") { Task { await model.answerSinkQuestion(question, moves: true) } }
            Button("移さない", role: .cancel) { Task { await model.answerSinkQuestion(question, moves: false) } }
        } message: { _ in
            Text(SinkQuestion.explanation + "\n\nこの確認は1回だけです。あとからアプリの設定で変えられます。")
        }
    }
}

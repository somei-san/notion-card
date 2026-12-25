import SwiftUI

/// 行を動かすと作り直しになる。そのとき残るものと無くなるもの（docs/editing.md 2.6）。「動かした」などに続けて使う。
enum MovedLine {
    static let explanation = "行の文字と@日付はそのまま残ります。リマインドが付いている場合は解除されます。行の右端に出る期限と、コメントは消えます。その行へのリンクは、ページ全体へのリンクになります。元には戻せません。"
}

/// チェックした項目をNotionの本文でも下へ移してよいか、初めて移すときに聞く内容（docs/editing.md 2.8）。
struct SinkQuestion: Equatable {
    let pageID: String
    let blockIDs: Set<String>

    static let title = "Notionの本文でも下へ移しますか？"
    static let explanation = "ノートを閉じたときなどに、このアプリでチェックを変えた項目を移します。\n\n移した" + MovedLine.explanation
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

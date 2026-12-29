import SwiftUI

/// 行を動かすと作り直しになる。そのとき残るものと無くなるもの（docs/editing.md 2.6）。「動かした」などに続けて使う。
enum MovedLine {
    static let explanation = "行の文字と@日付はそのまま残ります。リマインドが付いている場合は解除されます。行の右端に出る期限と、コメントは消えます。その行へのリンクは、ページ全体へのリンクになります。消えたものは元に戻せません。"
}

/// チェックした項目は下に移動する。その並び順をNotionのページにも反映するかを、初めてチェックしたときに聞く（docs/editing.md 2.8）。
struct SinkQuestion: Equatable {
    let pageID: String
    let blockIDs: Set<String>
    /// 答える前にノートを閉じたか
    let closed: Bool

    /// 設定でオンにするときに知らせる内容
    static let settingTitle = "並び順をNotionのページにも反映しますか？"
    static let settingMessage = "ノートを閉じたときなどに、このアプリでチェックを変えた項目を移動します。\n\n移動した" + MovedLine.explanation
}

/// チェックした直後に、ノートの上に出す。ノートを閉じても残るよう、画面全体の上に重ねる。
struct SinkQuestionPrompt: ViewModifier {
    @Environment(AppModel.self) private var model
    @State private var isPresented = false

    func body(content: Content) -> some View {
        content
            .task(id: canAsk) {
                guard canAsk else { return setPresented(false) }
                // 項目が下へ動くのを見せてから聞く
                try? await Task.sleep(for: .milliseconds(500))
                if !Task.isCancelled { setPresented(true) }
            }
            .fullScreenCover(isPresented: $isPresented) {
                SinkQuestionDialog { reflects in
                    Task { await model.answerSinkQuestion(moves: reflects) }
                }
                .presentationBackground(.clear)
            }
    }

    /// タグの「消す／残す」と重なったら、そちらが済んでから出す
    private var canAsk: Bool { model.sinkQuestion != nil && model.tagCleanup.question == nil }

    /// 下からせり上がる動きを付けない（真ん中に出す説明なので）。
    private func setPresented(_ value: Bool) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { isPresented = value }
    }
}

/// 説明と、反映する先の2つの選択。標準のアラートには動く絵を入れられないので、自前で作る。
private struct SinkQuestionDialog: View {
    let onAnswer: (_ reflects: Bool) -> Void

    @State private var isShown = false

    var body: some View {
        ZStack {
            Color.black.opacity(0.4)
                .ignoresSafeArea()
                .accessibilityHidden(true)
            // 文字を大きくしていて入りきらないときだけ、送って読めるようにする
            ViewThatFits(in: .vertical) {
                card
                ScrollView { card }
            }
            .padding(.vertical, 12)
        }
        .opacity(isShown ? 1 : 0)
        .onAppear { withAnimation(.easeOut(duration: 0.2)) { isShown = true } }
        .accessibilityAddTraits(.isModal)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("チェックした項目は、下に移動します")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, 12)
            SinkDemo()
                .padding(.bottom, 16)
            Text("この並び順を、どこに反映しますか？")
                .font(.subheadline.weight(.bold))
                .padding(.bottom, 10)
            VStack(spacing: 8) {
                choice("このアプリの表示だけ", detail: "Notionの並びは変わりません", reflects: false)
                choice(
                    "Notionのページにも反映",
                    detail: "移動した行のコメント、リマインダー、右端の期限は消えて、元に戻せません。文字と日付は残ります",
                    reflects: true
                )
            }
            Text("あとから設定で変えられます")
                .font(.footnote)
                .foregroundStyle(Palette.sub)
                .frame(maxWidth: .infinity)
                .padding(.top, 12)
        }
        .foregroundStyle(Palette.text)
        .padding(20)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 24))
        .frame(maxWidth: 360)
        .padding(.horizontal, 24)
    }

    private func choice(_ title: String, detail: String, reflects: Bool) -> some View {
        Button {
            onAnswer(reflects)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(Palette.sub)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(Palette.banner, in: RoundedRectangle(cornerRadius: 12))
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }
}

/// チェックした項目が下へ動く様子。答えるまで繰り返す。
private struct SinkDemo: View {
    private enum Step { case open, checked, moved }

    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @State private var step = Step.open

    private static let rowHeight: CGFloat = 34
    private static let headerHeight: CGFloat = 26

    var body: some View {
        ZStack(alignment: .topLeading) {
            row("牛乳", isChecked: step != .open)
                .offset(y: step == .moved ? Self.rowHeight * 2 + Self.headerHeight : 0)
            row("卵", isChecked: false)
                .offset(y: step == .moved ? 0 : Self.rowHeight)
            row("食パン", isChecked: false)
                .offset(y: step == .moved ? Self.rowHeight : Self.rowHeight * 2)
            VStack(alignment: .leading, spacing: 0) {
                Palette.line.frame(height: 1)
                Text("チェック済み 1件")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.sub)
                    .frame(height: Self.headerHeight - 1)
            }
            .offset(y: Self.rowHeight * 2)
            .opacity(step == .moved ? 1 : 0)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: Self.rowHeight * 3 + Self.headerHeight, alignment: .top)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Palette.ground, in: RoundedRectangle(cornerRadius: 14))
        .accessibilityHidden(true)
        .task { await play() }
    }

    private func row(_ text: String, isChecked: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: isChecked ? "checkmark.square.fill" : "square")
                .font(.system(size: 17))
            Text(text)
                .font(.system(size: 14))
                .strikethrough(isChecked)
        }
        .foregroundStyle(isChecked ? Palette.faint : Palette.text)
        .frame(height: Self.rowHeight)
    }

    private func play() async {
        // 動きを減らす設定のときは、動いたあとの形だけを見せる
        guard !reducesMotion, UIView.areAnimationsEnabled else {
            step = .moved
            return
        }
        do {
            while true {
                try await Task.sleep(for: .milliseconds(700))
                step = .checked
                try await Task.sleep(for: .milliseconds(400))
                withAnimation(.easeInOut(duration: 0.5)) { step = .moved }
                try await Task.sleep(for: .milliseconds(2000))
                step = .open
            }
        } catch {
            // 閉じたら終わる
        }
    }
}

/// 入力欄から書き込んだ文字のうち、画面の更新でまだ返ってきていないものを覚える。
///
/// 続けて速く打つと、画面の更新は1文字ずつ遅れて来る。「出発は」まで打ったあとに「出」の更新が来たとき、
/// そのまま入力欄に出すと、打った文字が一度消えてカーソルも戻り、次の文字が途中に入る。
/// 遅れて来た更新かどうかを、ここで見分ける。
struct WrittenTexts {
    /// 画面の更新で最後に見た文字
    private var seen: String?
    /// 書き込む前の文字と、そのあと書き込んだ文字（古い順）。最後のものが返ってきたら空にする
    private var waiting: [String] = []

    /// 入力欄から書き込んだ。`text` は書き込んだあとの本文の文字（記法が消えたあとなど）。
    mutating func wrote(_ text: String) {
        if waiting.isEmpty, let seen { waiting = [seen] }
        waiting.append(text)
    }

    /// 画面の更新で来た文字が、もっと新しい文字を書き込む前のものなら true。
    mutating func isOutdated(_ text: String) -> Bool {
        seen = text
        guard let index = waiting.lastIndex(of: text) else {
            // 書き込んだ覚えのない文字：ほかの所で変わった
            waiting = []
            return false
        }
        if index == waiting.count - 1 {
            waiting = []
            return false
        }
        waiting.removeFirst(index)
        return true
    }
}

import NotionKit

/// 書いている途中の `#タグ`（docs/editing.md 2.3）。位置は文字数（Character）で数える。
struct HashtagQuery: Equatable {
    /// `#` の位置
    var start: Int
    /// カーソルの位置（`#タグ` の終わり）
    var end: Int
    /// `#` のあとに打った文字
    var name: String

    /// チップに変えてよいか。空、数字だけ（`#1`）は変えない。
    var isConvertible: Bool {
        !name.isEmpty && !name.allSatisfy(\.isNumber)
    }
}

/// `#タグ` → マルチセレクトの判定（docs/editing.md 2.3）。画面に依らないのでテストできる。
enum TagInput {
    static func isHash(_ character: Character) -> Bool {
        character == "#" || character == "＃"
    }

    /// カーソルの直前が `#タグ` を打っている途中なら、その範囲。
    /// `#` が行頭か空白の直後で、`#` からカーソルまでに空白が無いとき。`C#` は対象外。
    static func query(in text: String, cursor: Int) -> HashtagQuery? {
        let characters = Array(text)
        guard cursor > 0, cursor <= characters.count else { return nil }
        var index = cursor - 1
        while index >= 0 {
            let character = characters[index]
            if isHash(character) { break }
            if character.isWhitespace { return nil }
            index -= 1
        }
        guard index >= 0 else { return nil }
        if index > 0, !characters[index - 1].isWhitespace { return nil }
        let name = String(characters[(index + 1)..<cursor])
        if name.contains(where: isHash) { return nil }
        return HashtagQuery(start: index, end: cursor, name: name)
    }

    /// 候補：まだ付いていない選択肢を、前方一致 → 部分一致の順に。大文字小文字は区別しない。
    static func candidates(_ options: [SelectOption], matching name: String, excluding attached: Set<String>) -> [SelectOption] {
        let available = options.filter { !attached.contains($0.name) }
        guard !name.isEmpty else { return available }
        let key = name.lowercased()
        let prefix = available.filter { $0.name.lowercased().hasPrefix(key) }
        let contains = available.filter { !$0.name.lowercased().hasPrefix(key) && $0.name.lowercased().contains(key) }
        return prefix + contains
    }

    /// 「＋ 新しいタグ」を出すか：同じ名前の選択肢が無いとき。
    static func newTagName(_ query: HashtagQuery, options: [SelectOption]) -> String? {
        guard query.isConvertible else { return nil }
        let key = query.name.lowercased()
        return options.contains { $0.name.lowercased() == key } ? nil : query.name
    }

    /// 同じ名前（大文字小文字は区別しない）の選択肢があればそれ、無ければ新しいタグ（送る前はグレー）。
    static func option(named name: String, in options: [SelectOption]) -> SelectOption {
        let key = name.lowercased()
        return options.first { $0.name.lowercased() == key } ?? SelectOption(id: nil, name: name, color: .default)
    }

    /// 本文から `#タグ` の文字を消す。前後に空白が2つ並ぶ・末尾に空白が残るときは1つ詰める。
    static func removing(_ query: HashtagQuery, from text: String) -> (text: String, cursor: Int) {
        var characters = Array(text)
        guard query.start >= 0, query.end <= characters.count, query.start < query.end else {
            return (text, min(query.end, characters.count))
        }
        characters.removeSubrange(query.start..<query.end)
        var cursor = query.start
        let atEnd = cursor == characters.count
        if cursor > 0, characters[cursor - 1].isWhitespace, atEnd || characters[cursor].isWhitespace {
            characters.remove(at: cursor - 1)
            cursor -= 1
        } else if cursor == 0, !characters.isEmpty, characters[0].isWhitespace {
            characters.remove(at: 0)
        }
        return (String(characters), cursor)
    }

    /// タグ画面（Keepの「ラベル」）の並び：付いているものを先に、残りはNotionの順。
    /// 検索の文字があれば、前方一致 → 部分一致で絞る。
    static func pickerRows(_ options: [SelectOption], attached: Set<String>, search: String) -> [SelectOption] {
        let key = search.trimmingCharacters(in: .whitespaces).lowercased()
        var matched = options
        if !key.isEmpty {
            let prefix = options.filter { $0.name.lowercased().hasPrefix(key) }
            let contains = options.filter { !$0.name.lowercased().hasPrefix(key) && $0.name.lowercased().contains(key) }
            matched = prefix + contains
        }
        return matched.filter { attached.contains($0.name) } + matched.filter { !attached.contains($0.name) }
    }

    /// タグ画面を開いてから、そのタグをどう変えたか。付けて外した（元に戻した）ときは nil。
    enum PickerChange: String {
        case added = "付けた"
        case removed = "外した"
    }

    static func pickerChange(_ name: String, original: Set<String>, attached: Set<String>) -> PickerChange? {
        switch (original.contains(name), attached.contains(name)) {
        case (false, true): .added
        case (true, false): .removed
        default: nil
        }
    }

    /// タグ画面の「＋「#xx」を作る」：検索の文字と同じ名前の選択肢が無いとき。先頭の # は取る。
    static func newTagName(search: String, options: [SelectOption]) -> String? {
        var name = search.trimmingCharacters(in: .whitespaces)
        while let first = name.first, isHash(first) { name.removeFirst() }
        guard !name.isEmpty, !name.contains(where: { $0.isWhitespace }) else { return nil }
        let key = name.lowercased()
        return options.contains { $0.name.lowercased() == key } ? nil : name
    }
}

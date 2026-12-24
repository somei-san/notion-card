/// チェックを変えた項目の移し先（issue #59）。
///
/// アプリの見え方（未チェック、チェック済みの順。それぞれの中は本文の順）が変わらない場所へ移す。
/// 動かすと行を作り直すことになるので、チェックを変えた項目だけを、要るときだけ動かす。
enum CheckedOrder {
    struct Item: Equatable {
        var id: String
        var checked: Bool
    }

    struct Move: Equatable {
        var id: String
        /// この項目の後ろへ。nil ならページの先頭
        var after: String?
    }

    /// - Parameter previous: 本文で、その項目のすぐ前にあるブロック（ToDo以外の空の行も含む）
    static func moves(_ items: [Item], toggled: Set<String>, previous: (String) -> String?) -> [Move] {
        var items = items
        var moves: [Move] = []
        // 外した項目：すぐ上の未チェックとの間にチェック済みがあれば、その未チェックの後ろへ
        for id in items.filter({ !$0.checked && toggled.contains($0.id) }).map(\.id) {
            guard let index = items.firstIndex(where: { $0.id == id }) else { continue }
            let above = items[..<index].lastIndex { !$0.checked }
            let start = above.map { $0 + 1 } ?? 0
            guard start < index else { continue }
            moves.append(Move(id: id, after: above.map { items[$0].id } ?? previous(items[0].id)))
            items.insert(items.remove(at: index), at: start)
        }
        // チェックした項目：下に未チェックがあれば、最後の未チェックの後ろへ（元の順番のまま並べる）
        guard var anchor = items.last(where: { !$0.checked })?.id,
              let lastOpen = items.firstIndex(where: { $0.id == anchor })
        else { return moves }
        for item in items[..<lastOpen] where item.checked && toggled.contains(item.id) {
            moves.append(Move(id: item.id, after: anchor))
            anchor = item.id
        }
        return moves
    }
}

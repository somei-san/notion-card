import NoteStore

/// 箇条書き・番号付きリスト・ToDoの字下げの上げ下げ（docs/editing.md 2.12、issue #150）。画面から切り離してテストできるようにしている。
struct LineIndent: Equatable {
    enum Direction: Equatable { case deeper, shallower }

    /// 行1つの動き。`parentID` が nil なら字下げなし、`after` が nil ならその中の先頭。
    struct Move: Equatable {
        let id: String
        let parentID: String?
        let after: String?
    }

    /// 順番に動かす行。1つ目がカーソルのある行。
    let moves: [Move]

    /// Notionでは動かした行を作り直す。1回に写せるのは、中に2段まで。
    private static let maxHeight = 2

    /// - Parameter previous: いちばん外側の行のとき、すぐ上に見えている行（隠した行や、チェック済みのまとまりをまたがないように）
    /// - Returns: 動かせないときは nil
    init?(_ direction: Direction, of id: String, in lines: [EditLine], previous: String?) {
        guard let line = lines.line(id), Self.canShift(line), let place = lines.place(of: id), Self.height(line) <= Self.maxHeight
        else { return nil }
        let parent = place.parentID.flatMap { lines.line($0) }
        switch direction {
        case .deeper:
            // 1つ上の行の中の、いちばん下へ
            let above: EditLine?
            if let parent {
                above = place.index > 0 ? parent.children[place.index - 1] : nil
            } else {
                above = previous.flatMap { lines.line($0) }
            }
            guard let above, Self.canHold(above) else { return nil }
            moves = [Move(id: id, parentID: above.id, after: above.children.last?.id)]
        case .shallower:
            // 親のすぐ下へ。下に続いていた行は、見えている順番が変わらないように、この行の中へ入れる（Notionと同じ）
            guard let parent, !parent.isColumn, let parentPlace = lines.place(of: parent.id) else { return nil }
            let following = parent.children[(place.index + 1)...]
            guard following.allSatisfy({ Self.height($0) <= Self.maxHeight }) else { return nil }
            var moves = [Move(id: id, parentID: parentPlace.parentID, after: parent.id)]
            var last = line.children.last?.id
            for next in following {
                moves.append(Move(id: next.id, parentID: id, after: last))
                last = next.id
            }
            self.moves = moves
        }
    }

    /// 字下げを変えられる行か。
    static func canShift(_ line: EditLine) -> Bool {
        guard let kind = line.draft?.kind else { return false }
        return [.bulletedListItem, .numberedListItem, .toDo].contains(kind)
    }

    /// 中に行を入れられるか。空の本文の下には入れない。
    private static func canHold(_ line: EditLine) -> Bool {
        if line.isListItem || line.isToDo { return true }
        guard let draft = line.draft, [.paragraph, .quote].contains(draft.kind) else { return false }
        return !draft.text.allSatisfy(\.isWhitespace)
    }

    private static func height(_ line: EditLine) -> Int {
        line.children.map { height($0) + 1 }.max() ?? 0
    }
}

extension Array where Element == EditLine {
    /// 行を中の行ごと、別の行の中や外へ動かす。
    mutating func apply(_ move: LineIndent.Move) {
        guard let line = line(move.id), line.children.line(move.parentID ?? "") == nil, move.after != move.id else { return }
        // 目印の行が無ければ動かさない
        let siblings = move.parentID.flatMap { self.line($0)?.children } ?? self
        if let after = move.after, !siblings.contains(where: { $0.id == after }) { return }
        removeLine(move.id)
        func inserted(into siblings: inout [EditLine]) {
            let index = move.after.flatMap { after in siblings.firstIndex { $0.id == after } }.map { $0 + 1 } ?? 0
            siblings.insert(line, at: index)
        }
        if let parentID = move.parentID {
            updateLine(parentID) { inserted(into: &$0.children) }
        } else {
            inserted(into: &self)
        }
    }
}

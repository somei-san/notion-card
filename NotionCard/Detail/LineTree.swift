import NoteStore
import NotionKit

/// 全文の行の並び（字下げした行は、親の行の `children` に入っている）。画面から切り離してテストできるようにしている。
///
/// 行を探す・書き換える・足す・消すときは、字下げの深さを気にせずIDで指す。
extension Array where Element == EditLine {
    /// 行の場所。`parentID` が nil なら、いちばん外側の行。
    struct Place: Equatable {
        var parentID: String?
        var index: Int
    }

    func line(_ id: String) -> EditLine? {
        for line in self {
            if line.id == id { return line }
            if let found = line.children.line(id) { return found }
        }
        return nil
    }

    func place(of id: String) -> Place? {
        func search(_ lines: [EditLine], parentID: String?) -> Place? {
            for (index, line) in lines.enumerated() {
                if line.id == id { return Place(parentID: parentID, index: index) }
                if let found = search(line.children, parentID: line.id) { return found }
            }
            return nil
        }
        return search(self, parentID: nil)
    }

    /// 端末に書き込むときに使う、すぐ前の行。まだ準備中の画像（`preparing`）は端末に無いので、その前の行にする。
    func savedAnchor(_ id: String?, preparing: Set<String>) -> String? {
        var id = id
        while let current = id, preparing.contains(current) { id = moveBack(current)?.after }
        return id
    }

    /// `id` がコールアウトの中の、最後の空の段落なら、そのコールアウトのID。
    func calloutToLeave(from id: String) -> String? {
        guard let line = line(id), let draft = line.draft, draft.kind == .paragraph, draft.text.isEmpty, line.children.isEmpty,
              let parentID = place(of: id)?.parentID, let parent = self.line(parentID),
              parent.draft?.kind == .callout, parent.children.last?.id == id
        else { return nil }
        return parentID
    }

    /// その行を含む、いちばん外側の行。
    func outermost(containing id: String) -> EditLine? {
        first { $0.id == id || $0.children.line(id) != nil }
    }

    mutating func updateLine(_ id: String, _ change: (inout EditLine) -> Void) {
        for index in indices {
            if self[index].id == id {
                change(&self[index])
                return
            }
            if self[index].children.line(id) != nil {
                self[index].children.updateLine(id, change)
                return
            }
        }
    }

    /// `afterID` の行と同じ字下げで、すぐ後ろに足す。nil ならいちばん上。
    mutating func insertLine(_ line: EditLine, after afterID: String?) {
        guard let afterID, let place = place(of: afterID) else {
            insert(line, at: 0)
            return
        }
        if let parentID = place.parentID {
            updateLine(parentID) { $0.children.insert(line, at: place.index + 1) }
        } else {
            insert(line, at: place.index + 1)
        }
    }

    mutating func removeLine(_ id: String) {
        guard let place = place(of: id) else { return }
        if let parentID = place.parentID {
            updateLine(parentID) { $0.children.remove(at: place.index) }
        } else {
            remove(at: place.index)
        }
    }

    /// ToDoの数（字下げした行と、トグルなどの中身も数える）。
    var toDoCount: (done: Int, total: Int) {
        reduce(into: (done: 0, total: 0)) { result, line in
            if let draft = line.draft {
                if draft.kind == .toDo {
                    result.total += 1
                    if draft.checked { result.done += 1 }
                }
            } else if let stored = line.stored {
                let own = ToDoProgress.count([line.children.isEmpty ? stored : StoredBlock(block: stored.block, children: [])])
                result.done += own.done
                result.total += own.total
            }
            let inner = line.children.toDoCount
            result.done += inner.done
            result.total += inner.total
        }
    }
}

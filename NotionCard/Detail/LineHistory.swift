import Foundation
import NoteStore
import NotionKit

/// 全文画面の「戻す」（docs/editing.md 2.13、issue #149）。このノートを開いてからの操作を、1つずつ戻す。
///
/// 戻すときにすることを、操作の前の状態から作って積む。画面から切り離してテストできるようにしている。
struct LineHistory: Equatable {
    /// 戻すときにすること。
    enum Change: Equatable {
        /// 行の中身（文字、種類、装飾）を戻す
        case draft(id: String, EditableBlock)
        case checked(id: String, Bool)
        /// 足した行を消す
        case remove(id: String)
        /// 消した行を、元の場所に戻す
        case restore(id: String, EditableBlock, parentID: String?, after: String?)
        /// 消した画像を、元の場所に戻す。戻してもIDは変わらない
        case restoreImage(StoredBlock, parentID: String?, after: String?)
        case move(LineIndent.Move)
        case title(String)
        /// 付けたタグを外す
        case detachTag(SelectOption)
        /// 外したタグを付ける
        case attachTag(SelectOption)
    }

    /// 1回で戻す分。`changes` は戻す順。
    struct Step: Equatable {
        var changes: [Change]
        /// 文字を打っただけなら、その行と、最後に打った時刻
        var typing: Typing?
    }

    struct Typing: Equatable {
        let lineID: String
        var at: Date
    }

    /// 続けて打った文字をまとめて戻す間隔。これより長く止まったら、次は別の1回にする。
    static let typingPause: TimeInterval = 1
    private static let limit = 100

    private(set) var steps: [Step] = []
    /// まとめている途中の分。改行のように、1回の操作で行を2つ変えるときに使う。
    private var group: Step?

    var isEmpty: Bool { steps.isEmpty }

    /// 操作をする前に呼ぶ。
    /// - Parameter typing: 文字を打っただけなら、その行のID
    mutating func record(_ change: Change, typing lineID: String? = nil, at now: Date = Date()) {
        if group != nil {
            group?.changes.insert(change, at: 0)
            return
        }
        if let lineID, let last = steps.last?.typing, last.lineID == lineID, now.timeIntervalSince(last.at) < Self.typingPause {
            // 戻す先は、打ち始める前のまま
            steps[steps.count - 1].typing?.at = now
            return
        }
        push(Step(changes: [change], typing: lineID.map { Typing(lineID: $0, at: now) }))
    }

    mutating func beginGroup() { group = Step(changes: []) }

    mutating func endGroup() {
        if let group, !group.changes.isEmpty { push(group) }
        group = nil
    }

    mutating func popLast() -> Step? { steps.popLast() }

    mutating func removeAll() { steps = [] }

    /// 足せなかった行（読み込めなかった画像）を、戻す分から外す。
    mutating func forgetInsertion(of id: String) {
        for index in steps.indices { steps[index].changes.removeAll { $0 == .remove(id: id) } }
        steps.removeAll { $0.changes.isEmpty }
    }

    private mutating func push(_ step: Step) {
        steps.append(step)
        if steps.count > Self.limit { steps.removeFirst() }
    }

    /// 行のIDが替わったとき（Notionに送って本当のIDになった、消した行を戻した）。
    mutating func rename(_ ids: [String: String]) {
        guard !ids.isEmpty else { return }
        for index in steps.indices {
            steps[index].changes = steps[index].changes.map { $0.renamed(ids) }
        }
    }

    /// 読み直した本文が今の画面と同じなら、替わったIDの対応。違っていれば nil
    /// （Notionで書き換えた内容を消さないように、そこで戻せなくする）。
    static func renames(from old: [EditLine], to new: [EditLine]) -> [String: String]? {
        guard old.count == new.count else { return nil }
        var ids: [String: String] = [:]
        for (a, b) in zip(old, new) {
            switch (a.draft, b.draft) {
            case let (x?, y?): guard x.isSameContent(as: y) else { return nil }
            case (nil, nil): break
            default: return nil
            }
            guard a.isCheckedToDo == b.isCheckedToDo, let inner = renames(from: a.children, to: b.children) else { return nil }
            if a.id != b.id { ids[a.id] = b.id }
            ids.merge(inner) { $1 }
        }
        return ids
    }

    /// 戻した文字のうち、変わった所の終わり。カーソルを置く場所に使う。
    static func cursor(from current: String, to restored: String) -> Int {
        let prefix = zip(current, restored).prefix { $0 == $1 }.count
        let suffix = zip(current.reversed(), restored.reversed()).prefix { $0 == $1 }.count
        return max(prefix, restored.count - suffix)
    }
}

extension LineHistory.Change {
    func renamed(_ ids: [String: String]) -> Self {
        func new(_ id: String) -> String { ids[id] ?? id }
        switch self {
        case let .draft(id, block): return .draft(id: new(id), block)
        case let .checked(id, checked): return .checked(id: new(id), checked)
        case let .remove(id): return .remove(id: new(id))
        case let .restore(id, block, parentID, after):
            return .restore(id: new(id), block, parentID: parentID.map(new), after: after.map(new))
        case let .restoreImage(image, parentID, after):
            return .restoreImage(image, parentID: parentID.map(new), after: after.map(new))
        case let .move(move): return .move(.init(id: new(move.id), parentID: move.parentID.map(new), after: move.after.map(new)))
        case .title, .detachTag, .attachTag: return self
        }
    }
}

extension Array where Element == EditLine {
    /// 行の今の場所へ戻す動き。
    func moveBack(_ id: String) -> LineIndent.Move? {
        guard let place = place(of: id) else { return nil }
        let siblings = place.parentID.flatMap { line($0)?.children } ?? self
        return .init(id: id, parentID: place.parentID, after: place.index > 0 ? siblings[place.index - 1].id : nil)
    }

    /// 消した行を戻す。
    mutating func restore(_ line: EditLine, parentID: String?, after: String?) {
        insert(line, at: 0)
        apply(.init(id: line.id, parentID: parentID, after: after))
    }
}

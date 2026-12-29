import Foundation

/// 送信待ちの編集1件（docs/editing.md 3.1）。
///
/// 端末で作ったページやブロックには、Notionから本当のIDが返るまで仮のID（`local-` で始まる）を振る。
public enum PendingEdit: Codable, Equatable, Sendable {
    case createPage(CreatePage)
    case insertBlock(InsertBlock)
    case updateBlock(UpdateBlock)
    case deleteBlock(DeleteBlock)
    case setTitle(SetTitle)
    case changeTags(ChangeTags)
    case trashPage(TrashPage)
    case moveBlock(MoveBlock)
    case removeMoved(RemoveMoved)
    case restoreImage(RestoreImage)

    public struct CreatePage: Codable, Equatable, Sendable {
        public var pageID: String
        public var dataSourceID: String
        public var title: String
        /// タグ項目（マルチセレクト）のID。タグで絞り込まないDBなら nil。
        public var tagPropertyID: String?
        public var tags: [String]
    }

    public struct InsertBlock: Codable, Equatable, Sendable {
        public var blockID: String
        public var pageID: String
        /// このブロックの後ろに足す。nil ならページの先頭。
        public var afterBlockID: String?
        public var block: EditableBlock
        /// 字下げした行なら、親のブロック。nil ならページのすぐ下。
        public var parentID: String?
        /// 画像なら、送るファイルの名前と種類（中身は `PendingImages` にある）。このとき `block` は使わない。
        public var image: SharedNote.Image?
    }

    public struct UpdateBlock: Codable, Equatable, Sendable {
        public var blockID: String
        public var pageID: String
        /// 最初に書き換える前に端末が持っていた内容（送る直前にNotionと比べる）。
        public var before: EditableBlock
        public var after: EditableBlock
    }

    public struct DeleteBlock: Codable, Equatable, Sendable {
        public var blockID: String
        public var pageID: String
        /// nil なら画像（足した画像を「戻す」とき）。
        public var before: EditableBlock?
    }

    public struct SetTitle: Codable, Equatable, Sendable {
        public var pageID: String
        public var before: String
        public var after: String
    }

    /// タグは集合として足す／外す。両方でタグを足しても両方残るので、競合にしない。
    public struct ChangeTags: Codable, Equatable, Sendable {
        public var pageID: String
        public var propertyID: String
        public var add: [String]
        public var remove: [String]
    }

    /// 一覧の＋で作ったノートを、送ったあとで全部消して閉じたとき。Notionでも空ならゴミ箱に入れる。
    public struct TrashPage: Codable, Equatable, Sendable {
        public var pageID: String
    }

    /// ブロックを、別の場所へ動かす（並び替え：issue #58、字下げの上げ下げ：issue #150）。
    public struct MoveBlock: Codable, Equatable, Sendable {
        public var blockID: String
        public var pageID: String
        /// このブロックの後ろへ動かす。nil なら先頭（ページか、`parentID` のブロックの中の）。
        public var afterBlockID: String?
        /// 動かす前に、すぐ前にあったブロック。nil なら先頭にあった。
        public var fromAfterBlockID: String?
        /// 動かした先の親。nil ならページのすぐ下。
        public var parentID: String?
        /// 動かす前の親。nil ならページのすぐ下。
        public var fromParentID: String?
    }

    /// 動かした先に同じ中身のブロックを作れたあとで、元のブロックを消す。
    public struct RemoveMoved: Codable, Equatable, Sendable {
        /// 元のブロック（端末にはもう無い）。
        public var blockID: String
        public var pageID: String
        /// 写した中身。消す前に、Notionで変わっていないかを比べる。
        public var copied: Data
    }

    /// Notionに「消す」を送ったあとの画像を、Notionのゴミ箱から戻す。
    public struct RestoreImage: Codable, Equatable, Sendable {
        public var blockID: String
        public var pageID: String
    }

    public var pageID: String {
        switch self {
        case let .createPage(edit): return edit.pageID
        case let .insertBlock(edit): return edit.pageID
        case let .updateBlock(edit): return edit.pageID
        case let .deleteBlock(edit): return edit.pageID
        case let .setTitle(edit): return edit.pageID
        case let .changeTags(edit): return edit.pageID
        case let .trashPage(edit): return edit.pageID
        case let .moveBlock(edit): return edit.pageID
        case let .removeMoved(edit): return edit.pageID
        case let .restoreImage(edit): return edit.pageID
        }
    }

    /// 操作するブロック（ブロックの操作のとき）。
    public var blockID: String? {
        switch self {
        case let .insertBlock(edit): return edit.blockID
        case let .updateBlock(edit): return edit.blockID
        case let .deleteBlock(edit): return edit.blockID
        case let .moveBlock(edit): return edit.blockID
        case let .removeMoved(edit): return edit.blockID
        case let .restoreImage(edit): return edit.blockID
        case .createPage, .setTitle, .changeTags, .trashPage: return nil
        }
    }

    /// そのブロックを目印（すぐ前の行か親）にして、置き場所を決めているか。
    func isPlaced(by id: String) -> Bool {
        switch self {
        case let .insertBlock(edit): return [edit.afterBlockID, edit.parentID].contains(id)
        case let .moveBlock(edit): return [edit.afterBlockID, edit.parentID].contains(id)
        default: return false
        }
    }

    /// 仮のIDを本当のIDに付け替える。
    func replacingID(_ old: String, with new: String) -> PendingEdit {
        func swap(_ id: String) -> String { id == old ? new : id }
        switch self {
        case var .createPage(edit):
            edit.pageID = swap(edit.pageID)
            return .createPage(edit)
        case var .insertBlock(edit):
            edit.blockID = swap(edit.blockID)
            edit.pageID = swap(edit.pageID)
            edit.afterBlockID = edit.afterBlockID.map(swap)
            edit.parentID = edit.parentID.map(swap)
            return .insertBlock(edit)
        case var .updateBlock(edit):
            edit.blockID = swap(edit.blockID)
            edit.pageID = swap(edit.pageID)
            return .updateBlock(edit)
        case var .deleteBlock(edit):
            edit.blockID = swap(edit.blockID)
            edit.pageID = swap(edit.pageID)
            return .deleteBlock(edit)
        case var .setTitle(edit):
            edit.pageID = swap(edit.pageID)
            return .setTitle(edit)
        case var .changeTags(edit):
            edit.pageID = swap(edit.pageID)
            return .changeTags(edit)
        case var .trashPage(edit):
            edit.pageID = swap(edit.pageID)
            return .trashPage(edit)
        case var .moveBlock(edit):
            edit.blockID = swap(edit.blockID)
            edit.pageID = swap(edit.pageID)
            edit.afterBlockID = edit.afterBlockID.map(swap)
            edit.fromAfterBlockID = edit.fromAfterBlockID.map(swap)
            edit.parentID = edit.parentID.map(swap)
            edit.fromParentID = edit.fromParentID.map(swap)
            return .moveBlock(edit)
        case var .removeMoved(edit):
            edit.blockID = swap(edit.blockID)
            edit.pageID = swap(edit.pageID)
            return .removeMoved(edit)
        case var .restoreImage(edit):
            edit.blockID = swap(edit.blockID)
            edit.pageID = swap(edit.pageID)
            return .restoreImage(edit)
        }
    }

    static let localIDPrefix = "local-"

    static func newLocalID() -> String {
        localIDPrefix + UUID().uuidString.lowercased()
    }

    public static func isLocalID(_ id: String) -> Bool {
        id.hasPrefix(localIDPrefix)
    }
}

/// 送信待ちの列（古い順）。新しい操作を積むときに、同じものへの操作をまとめる（docs/editing.md 3.1）。
///
/// 端末のデータベースに触らない純粋な処理にして、まとめ方をテストしやすくしている。
struct EditQueue: Equatable {
    struct Entry: Equatable {
        /// 積んだ順番。まとめても、残った操作の順番は変えない（「後ろに足す」の位置がずれないように）。
        var seq: Int
        var edit: PendingEdit
    }

    var entries: [Entry]
    /// いま送っている操作。Notionに届く中身はもう決まっているので、後の操作をまとめずに別の1件として積む
    /// （まとめると、送り終えたときに一緒に消えてしまう）。
    var sendingSeq: Int?

    private var nextSeq: Int { (entries.map(\.seq).max() ?? 0) + 1 }

    mutating func enqueue(_ edit: PendingEdit) {
        switch edit {
        case .createPage, .insertBlock, .trashPage, .removeMoved, .restoreImage:
            append(edit)

        case let .moveBlock(move):
            enqueueMove(move)

        case let .updateBlock(update):
            // 送り直しなどで「足す」と「書き換え」が両方並んでいることがあるので、いちばん後ろのものにまとめる
            let index = lastIndex {
                switch $0 {
                case let .insertBlock(e): return e.blockID == update.blockID
                case let .updateBlock(e): return e.blockID == update.blockID
                default: return false
                }
            }
            guard let index else {
                if update.after != update.before { append(.updateBlock(update)) }
                return
            }
            switch entries[index].edit {
            case var .insertBlock(insert):
                // まだ送っていない「足す」なら、足す中身を書き換えるだけ
                insert.block = update.after
                entries[index].edit = .insertBlock(insert)
            case var .updateBlock(existing):
                // 同じブロックの書き換えが続いたら1件に（変える前は最初のまま）
                existing.after = update.after
                if existing.after == existing.before {
                    entries.remove(at: index)
                } else {
                    entries[index].edit = .updateBlock(existing)
                }
            default:
                break
            }

        case var .deleteBlock(delete):
            // 書き換えてから消したら、消す前の内容は書き換える前のもの
            let isUpdate: (PendingEdit) -> Bool = {
                if case let .updateBlock(e) = $0 { return e.blockID == delete.blockID }
                return false
            }
            if let first = index(where: isUpdate), case let .updateBlock(update) = entries[first].edit {
                delete.before = update.before
                entries.removeAll { $0.seq != sendingSeq && isUpdate($0.edit) }
            }
            // 足してまだ送っていないブロックを消したら、両方捨てる。
            // そのブロックの後ろに足すはずだった操作は、消したブロックの位置（その前）に付け替える。
            // 動かしていたら位置が決まらず、中に足した行があればその親が要るので、まとめずに順番どおり送る。
            let hasMoves = entries.contains { entry in
                switch entry.edit {
                case let .moveBlock(e): return [e.blockID, e.afterBlockID, e.parentID].contains(delete.blockID)
                case let .insertBlock(e): return e.parentID == delete.blockID
                default: return false
                }
            }
            if !hasMoves, let index = index(where: { if case let .insertBlock(e) = $0 { return e.blockID == delete.blockID }; return false }),
               case let .insertBlock(insert) = entries[index].edit {
                entries.remove(at: index)
                entries = entries.map { entry in
                    guard case var .insertBlock(other) = entry.edit, other.afterBlockID == delete.blockID else { return entry }
                    other.afterBlockID = insert.afterBlockID
                    return Entry(seq: entry.seq, edit: .insertBlock(other))
                }
                return
            }
            append(.deleteBlock(delete))

        case let .setTitle(title):
            if let index = index(where: { if case let .setTitle(e) = $0 { return e.pageID == title.pageID }; return false }),
               case var .setTitle(existing) = entries[index].edit {
                existing.after = title.after
                if existing.after == existing.before {
                    entries.remove(at: index)
                } else {
                    entries[index].edit = .setTitle(existing)
                }
                return
            }
            // まだ送っていない新しいページなら、作るときのタイトルを変える
            if let index = createIndex(pageID: title.pageID), case var .createPage(create) = entries[index].edit {
                create.title = title.after
                entries[index].edit = .createPage(create)
                return
            }
            if title.after != title.before { append(.setTitle(title)) }

        case let .changeTags(change):
            if let index = index(where: {
                if case let .changeTags(e) = $0 { return e.pageID == change.pageID && e.propertyID == change.propertyID }
                return false
            }), case var .changeTags(existing) = entries[index].edit {
                for name in change.add {
                    if let i = existing.remove.firstIndex(of: name) { existing.remove.remove(at: i) }
                    else if !existing.add.contains(name) { existing.add.append(name) }
                }
                for name in change.remove {
                    if let i = existing.add.firstIndex(of: name) { existing.add.remove(at: i) }
                    else if !existing.remove.contains(name) { existing.remove.append(name) }
                }
                if existing.add.isEmpty && existing.remove.isEmpty {
                    entries.remove(at: index)
                } else {
                    entries[index].edit = .changeTags(existing)
                }
                return
            }
            if let index = createIndex(pageID: change.pageID), case var .createPage(create) = entries[index].edit,
               create.tagPropertyID == change.propertyID {
                create.tags = Self.merged(create.tags, adding: change.add, removing: change.remove)
                entries[index].edit = .createPage(create)
                return
            }
            if !change.add.isEmpty || !change.remove.isEmpty { append(.changeTags(change)) }
        }
    }

    /// 並び替え。動かすたびにNotionのブロックを作り直すので、続けて動かした分はできるだけ1回にまとめる。
    private mutating func enqueueMove(_ move: PendingEdit.MoveBlock) {
        var move = move
        let last = lastIndex { if case let .moveBlock(e) = $0 { return e.blockID == move.blockID }; return false }
        if let last, case let .moveBlock(existing) = entries[last].edit {
            let later = entries[(last + 1)...].map(\.edit)
            // 動かしたあとで、このブロックの後ろに置いたものがあれば、前の移動も要る
            let isAnchor = later.contains { $0.isPlaced(by: move.blockID) }
            if !isAnchor {
                entries.remove(at: last)
                // ほかの行の並びが変わっていないときだけ、「元の場所」を引き継げる
                let reordered = later.contains { edit in
                    guard edit.pageID == move.pageID else { return false }
                    switch edit {
                    case .insertBlock, .deleteBlock, .moveBlock: return true
                    default: return false
                    }
                }
                if !reordered {
                    move.fromAfterBlockID = existing.fromAfterBlockID
                    move.fromParentID = existing.fromParentID
                    // 元の場所に戻した：作り直さない
                    if move.afterBlockID == move.fromAfterBlockID, move.parentID == move.fromParentID { return }
                }
            }
        } else if let index = index(where: { if case let .insertBlock(e) = $0 { return e.blockID == move.blockID }; return false }),
                  case var .insertBlock(insert) = entries[index].edit,
                  !entries.contains(where: { $0.edit.isPlaced(by: move.blockID) }) {
            // まだ送っていない行なら、足す場所を変えるだけ。
            // 新しい場所の目印になる行が先に届くように、列の最後へ回す
            entries.remove(at: index)
            insert.afterBlockID = move.afterBlockID
            insert.parentID = move.parentID
            append(.insertBlock(insert))
            return
        }
        append(.moveBlock(move))
    }

    /// まだ送っていない「消す」をやめる（消した行を戻すとき）。無ければ nil。
    mutating func cancelDelete(blockID: String) -> PendingEdit.DeleteBlock? {
        guard let index = lastIndex(where: { if case let .deleteBlock(e) = $0 { return e.blockID == blockID }; return false }),
              case let .deleteBlock(delete) = entries[index].edit
        else { return nil }
        entries.remove(at: index)
        return delete
    }

    /// まだ送っていない（送っている途中でもない）「画像を足す」の、ファイルの名前と種類。
    func unsentImage(blockID: String) -> SharedNote.Image? {
        for entry in entries where entry.seq != sendingSeq {
            if case let .insertBlock(insert) = entry.edit, insert.blockID == blockID { return insert.image }
        }
        return nil
    }

    /// 1件を、同じ順番のまま別の操作に入れ替える。
    mutating func replaceEntry(seq: Int, with edit: PendingEdit) {
        guard let index = entries.firstIndex(where: { $0.seq == seq }) else { return }
        entries[index].edit = edit
    }

    /// 仮のIDを本当のIDに付け替える（Notionに作れたとき）。
    mutating func replaceID(_ old: String, with new: String) {
        entries = entries.map { Entry(seq: $0.seq, edit: $0.edit.replacingID(old, with: new)) }
    }

    /// タグの並びに足す／外す（今の並びを保ち、足したものは後ろに）。
    static func merged(_ current: [String], adding: [String], removing: [String]) -> [String] {
        var result = current.filter { !removing.contains($0) }
        for name in adding where !result.contains(name) { result.append(name) }
        return result
    }

    private mutating func append(_ edit: PendingEdit) {
        entries.append(Entry(seq: nextSeq, edit: edit))
    }

    private func index(where predicate: (PendingEdit) -> Bool) -> Int? {
        entries.firstIndex { $0.seq != sendingSeq && predicate($0.edit) }
    }

    private func lastIndex(where predicate: (PendingEdit) -> Bool) -> Int? {
        entries.lastIndex { $0.seq != sendingSeq && predicate($0.edit) }
    }

    private func createIndex(pageID: String) -> Int? {
        index { if case let .createPage(e) = $0 { return e.pageID == pageID }; return false }
    }
}

import Foundation
import NotionKit

/// Notionを優先して送らなかった、自分の文章（docs/editing.md 3.3）。
public struct KeptEdit: Equatable, Sendable, Identifiable {
    public let id: Int
    public let pageID: String
    /// どこをどうしたか（「ToDoを書き換えた」など）。
    public let label: String
    /// 自分が書いた内容。
    public let mine: String
    /// Notionに残した内容。
    public let notion: String
    public let createdAt: Date
}

/// 入力・編集（docs/editing.md）。編集はまず端末の本文を書き換え、同時に送信待ちの列に積む。
/// Notionへは `EditSender` が古い順に送る。
extension NoteStore {
    /// 端末で作るブロックの仮のID。画面で先に振っておくと、Notionに届く前の行を続けて書き換えられる。
    public static func newLocalID() -> String {
        PendingEdit.newLocalID()
    }

    // MARK: - 読む

    /// 端末のブロックを、アプリで書ける形で。書けないブロック（装飾つきなど）や無いときは nil。
    public func editableBlock(pageID rawPageID: String, blockID rawBlockID: String) throws -> EditableBlock? {
        let pageID = try resolvedID(rawPageID)
        let blockID = try resolvedID(rawBlockID)
        guard let json = try blockJSON(pageID: pageID, blockID: blockID),
              let block = try? Block.decode(json: json)
        else { return nil }
        return EditableBlock(block)
    }

    /// 送信待ちの編集（古い順）。
    public func pendingEdits() throws -> [PendingEdit] {
        try editQueue().entries.map(\.edit)
    }

    /// 送信待ちの編集があるページ（カードと全文の「送信待ち」の印に使う）。
    public func pageIDsWithPendingEdits() throws -> Set<String> {
        let statement = try db.prepare("SELECT DISTINCT page_id FROM pending_edits")
        var ids = Set<String>()
        while try statement.step() { ids.insert(statement.text(0)) }
        return ids
    }

    /// 同期で端末の内容を置き換えないページ：送れていない編集があるページと、いま書いているページ。
    func pageIDsKeepingLocalContent() throws -> Set<String> {
        var ids = try pageIDsWithPendingEdits()
        if let editingPageID { ids.insert(try resolvedID(editingPageID)) }
        return ids
    }

    /// キーボードを出して書いているノートを知らせる（閉じたら nil）。
    public func setEditingPage(_ pageID: String?) {
        editingPageID = pageID
        deferredPages = []
    }

    func hasPendingEdit(blockID: String) throws -> Bool {
        let statement = try db.prepare("SELECT 1 FROM pending_edits WHERE block_id = ? LIMIT 1")
        try statement.bind(.text(blockID))
        return try statement.step()
    }

    /// 送れずに止まっている編集の理由（権限が無いなど）。無ければ nil。
    /// 送れずに止まっている編集があるページの数（一覧の知らせ：issue #25）。
    public func failedEditPageCount() throws -> Int {
        let statement = try db.prepare("SELECT COUNT(DISTINCT page_id) FROM pending_edits WHERE last_error IS NOT NULL")
        return try statement.step() ? statement.int(0) : 0
    }

    public func editFailure() throws -> String? {
        let statement = try db.prepare("SELECT last_error FROM pending_edits WHERE last_error IS NOT NULL ORDER BY seq LIMIT 1")
        return try statement.step() ? statement.text(0) : nil
    }

    // MARK: - 編集する

    /// 新しいノートを作る（docs/editing.md 2.1）。仮のIDを返す。
    /// - Parameters:
    ///   - tagPropertyID: タグ項目（マルチセレクト）のID。タグで絞り込まないDBなら nil。
    ///   - tags: 最初から付けておくタグ（絞り込み中のタグ）。
    ///   - holdUntilFinished: 画面を閉じる（`finishNewNote`）まで、空のうちは作成を送らない。
    public func createNote(
        dataSourceID: String,
        title: String,
        tagPropertyID: String?,
        tags: [SelectOption],
        holdUntilFinished: Bool = false,
        at now: Date = Date()
    ) throws -> String {
        let pageID = PendingEdit.newLocalID()
        if holdUntilFinished { heldNewPages.insert(pageID) }
        var multiSelects: [String: [SelectOption]] = [:]
        if let tagPropertyID { multiSelects[tagPropertyID] = tags }
        try db.transaction {
            try db.prepare("""
            INSERT INTO pages (id, data_source_id, title, url, created_time, last_edited_time, multi_selects,
                               body_edited_time, preview, body_text)
            VALUES (?, ?, ?, '', ?, ?, ?, ?, ?, '')
            """).run(
                .text(pageID), .text(dataSourceID), .text(title), .date(now), .date(now),
                .blob(try encoder.encode(multiSelects)), .date(now), .blob(try encoder.encode([PreviewLine]()))
            )
            try enqueue(.createPage(.init(
                pageID: pageID,
                dataSourceID: dataSourceID,
                title: title,
                tagPropertyID: tagPropertyID,
                tags: tagPropertyID == nil ? [] : tags.map(\.name)
            )))
        }
        return pageID
    }

    /// ブロックを足す。仮のIDを返す。
    /// - Parameter afterBlockID: このブロックの後ろに、同じ字下げで足す。nil ならページの先頭。
    /// - Parameter id: 画面で先に振った仮のID（`NoteStore.newLocalID()`）。nil ならここで振る。
    @discardableResult
    public func insertBlock(
        pageID rawPageID: String,
        after rawAfterBlockID: String?,
        block: EditableBlock,
        id: String? = nil,
        at now: Date = Date()
    ) throws -> String {
        let blockID = id ?? PendingEdit.newLocalID()
        try insert(pageID: rawPageID, after: rawAfterBlockID, id: blockID, block: block, image: nil,
                   json: try block.storedJSON(id: blockID, editedAt: now), at: now)
        return blockID
    }

    /// 画像を足す（docs/editing.md 2.14）。端末に残し、Notionへは送信待ちの列から送る。
    /// - Parameters:
    ///   - data: 送る画像。送れる大きさ（`NotionClient.maxUploadBytes`）にしておく。
    ///   - id: 画面で先に振った仮のID
    public func insertImage(
        pageID: String, after afterBlockID: String?, image: SharedNote.Image, data: Data, id: String, at now: Date = Date()
    ) throws {
        // 画面が先に置いていれば、書き直さない
        if pendingImages.file(blockID: id) == nil { try pendingImages.save(data, blockID: id) }
        do {
            try insert(pageID: pageID, after: afterBlockID, id: id, block: EditableBlock(kind: .paragraph, text: ""), image: image,
                       json: try Self.imageJSON(id: id, editedAt: now), at: now)
        } catch {
            pendingImages.remove(blockID: id)
            throw error
        }
    }

    /// 足したばかりで、まだNotionに無い画像の行。
    public static func imageBlock(id: String, at now: Date = Date()) throws -> StoredBlock {
        StoredBlock(block: try Block.decode(json: imageJSON(id: id, editedAt: now)), children: [])
    }

    private static func imageJSON(id: String, editedAt: Date) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "object": "block", "id": id, "type": "image", "has_children": false, "in_trash": false,
            "created_time": EditableBlock.timestamp(editedAt), "last_edited_time": EditableBlock.timestamp(editedAt),
            "image": ["type": "file_upload", "caption": [Any]()] as [String: Any],
        ] as [String: Any], options: [.sortedKeys])
    }

    /// 送り終わった画像を片付ける（起動ごとに1回）。
    public func prunePendingImages() throws {
        pendingImages.prune(keeping: Set(try editQueue().entries.compactMap(\.edit.blockID)))
    }

    private func insert(
        pageID rawPageID: String, after rawAfterBlockID: String?, id blockID: String,
        block: EditableBlock, image: SharedNote.Image?, json: Data, at now: Date
    ) throws {
        let pageID = try resolvedID(rawPageID)
        let afterBlockID = try rawAfterBlockID.map(resolvedID)
        let parentID = try afterBlockID.flatMap { try self.parentID(pageID: pageID, of: $0) } ?? pageID
        try db.transaction {
            try insertLocalBlock(pageID: pageID, parentID: parentID, after: afterBlockID, id: blockID, json: json)
            try enqueue(.insertBlock(.init(blockID: blockID, pageID: pageID, afterBlockID: afterBlockID, block: block,
                                        parentID: parentID == pageID ? nil : parentID, image: image)))
            try touch(pageID: pageID, at: now)
        }
        try recomputeSummary(pageID: pageID)
    }

    /// ブロックの文字・種類・チェックを書き換える。書けないブロックなら何もしない。
    /// 子ブロックのあるブロックの種類は変えない（Notionでは古いブロックを消すことになり、子ごと消えるため）。
    public func updateBlock(pageID rawPageID: String, blockID rawBlockID: String, to block: EditableBlock, at now: Date = Date()) throws {
        let pageID = try resolvedID(rawPageID)
        let blockID = try resolvedID(rawBlockID)
        guard let json = try blockJSON(pageID: pageID, blockID: blockID),
              let current = (try? Block.decode(json: json)).flatMap(EditableBlock.init)
        else { return }
        guard current != block else { return }
        if current.kind != block.kind, try hasChildren(pageID: pageID, blockID: blockID) { return }
        // チェックだけが送信待ちなら、その「変える前」を引き継いで1件にまとめる
        let before = try pendingCheckBefore(blockID: blockID) ?? current
        try db.transaction {
            try db.prepare("DELETE FROM pending_checks WHERE block_id = ?").run(.text(blockID))
            try db.prepare("UPDATE blocks SET json = ? WHERE page_id = ? AND id = ?")
                .run(.blob(try block.applied(to: json, editedAt: now)), .text(pageID), .text(blockID))
            try enqueue(.updateBlock(.init(blockID: blockID, pageID: pageID, before: before, after: block)))
            try touch(pageID: pageID, at: now)
        }
        try recomputeSummary(pageID: pageID)
    }

    /// ブロックを消す。書けないブロックは、画像のほかは消さない（Notionで消す）。
    public func deleteBlock(pageID rawPageID: String, blockID rawBlockID: String, at now: Date = Date()) throws {
        let pageID = try resolvedID(rawPageID)
        let blockID = try resolvedID(rawBlockID)
        let before = try pendingCheckBefore(blockID: blockID) ?? editableBlock(pageID: pageID, blockID: blockID)
        let isImage = try before == nil && self.isImage(pageID: pageID, blockID: blockID)
        guard before != nil || isImage else { return }
        if isImage, let json = try blockJSON(pageID: pageID, blockID: blockID) {
            deletedImages[rawBlockID] = DeletedImage(json: json, unsent: try editQueue().unsentImage(blockID: blockID))
        }
        try db.transaction {
            try db.prepare("DELETE FROM pending_checks WHERE block_id = ?").run(.text(blockID))
            try deleteLocalBlock(pageID: pageID, blockID: blockID)
            try enqueue(.deleteBlock(.init(blockID: blockID, pageID: pageID, before: before)))
            try touch(pageID: pageID, at: now)
        }
        try recomputeSummary(pageID: pageID)
    }

    /// 消したブロックを元の場所に戻す（issue #149）。
    /// 「消す」をまだ送っていなければ取りやめるので、Notionのブロックはそのまま残る。送ったあとなら、同じ中身で作り直す。
    /// - Parameters:
    ///   - rawDeletedID: 消したブロック
    ///   - newID: 画面で先に振った、戻した行の仮のID
    ///   - rawParentID: 戻す先の親。nil ならページのすぐ下。
    ///   - rawAfterBlockID: 親の中で、このブロックの後ろへ。nil なら先頭。
    public func restoreBlock(
        pageID rawPageID: String, deletedID rawDeletedID: String, as newID: String, block: EditableBlock,
        under rawParentID: String?, after rawAfterBlockID: String?, at now: Date = Date()
    ) throws {
        let pageID = try resolvedID(rawPageID)
        let deletedID = try resolvedID(rawDeletedID)
        let parentID = try rawParentID.map(resolvedID) ?? pageID
        let afterBlockID = try rawAfterBlockID.map(resolvedID)
        try db.transaction {
            var queue = try editQueue()
            if try blockJSON(pageID: pageID, blockID: deletedID) == nil, let before = queue.cancelDelete(blockID: deletedID)?.before {
                try writeQueue(queue)
                try insertLocalBlock(pageID: pageID, parentID: parentID, after: afterBlockID, id: deletedID,
                                     json: try block.storedJSON(id: deletedID, editedAt: now))
                try addAlias(newID, deletedID)
                // 消す前に書き換えていた分は「消す」にまとめてあったので、積み直す
                try enqueue(.updateBlock(.init(blockID: deletedID, pageID: pageID, before: before, after: block)))
            } else {
                try insertLocalBlock(pageID: pageID, parentID: parentID, after: afterBlockID, id: newID,
                                     json: try block.storedJSON(id: newID, editedAt: now))
                try enqueue(.insertBlock(.init(blockID: newID, pageID: pageID, afterBlockID: afterBlockID, block: block,
                                               parentID: parentID == pageID ? nil : parentID)))
            }
            try touch(pageID: pageID, at: now)
        }
        try recomputeSummary(pageID: pageID)
    }

    /// 本文の画像を消す（docs/editing.md 2.14）。`sendHeldImageDeletes` を呼ぶまで、Notionへは送らない。
    public func deleteImage(pageID: String, blockID: String, at now: Date = Date()) throws {
        try deleteBlock(pageID: pageID, blockID: blockID, at: now)
        if deletedImages[blockID] != nil { heldImageDeletes.insert(blockID) }
    }

    /// 待たせていた「画像を消す」を、送れるようにする（ノートを閉じた・アプリを離れたとき）。
    public func sendHeldImageDeletes() {
        heldImageDeletes = []
    }

    /// 消した画像を元の場所に戻す。IDは変わらない。
    /// 「消す」をまだ送っていなければ取りやめ、送ったあとなら、Notionのゴミ箱から戻す。
    public func restoreImage(
        pageID rawPageID: String, blockID rawBlockID: String, under rawParentID: String?, after rawAfterBlockID: String?, at now: Date = Date()
    ) throws {
        guard let deleted = deletedImages[rawBlockID] else { return }
        let pageID = try resolvedID(rawPageID)
        let blockID = try resolvedID(rawBlockID)
        let parentID = try rawParentID.map(resolvedID) ?? pageID
        let afterBlockID = try rawAfterBlockID.map(resolvedID)
        guard try blockJSON(pageID: pageID, blockID: blockID) == nil,
              var object = try JSONSerialization.jsonObject(with: deleted.json) as? [String: Any]
        else { return }
        // 送っている間に消したときは、覚えておいた中身は仮のIDのまま
        object["id"] = blockID
        let json = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        try db.transaction {
            try insertLocalBlock(pageID: pageID, parentID: parentID, after: afterBlockID, id: blockID, json: json)
            var queue = try editQueue()
            if queue.cancelDelete(blockID: blockID) != nil {
                try writeQueue(queue)
            } else if let image = deleted.unsent {
                try enqueue(.insertBlock(.init(
                    blockID: blockID, pageID: pageID, afterBlockID: afterBlockID, block: EditableBlock(kind: .paragraph, text: ""),
                    parentID: parentID == pageID ? nil : parentID, image: image
                )))
            } else {
                try enqueue(.restoreImage(.init(blockID: blockID, pageID: pageID)))
            }
            try touch(pageID: pageID, at: now)
        }
        deletedImages[rawBlockID] = nil
        heldImageDeletes.remove(rawBlockID)
        try recomputeSummary(pageID: pageID)
    }

    /// ブロックを、中の行ごと動かす（並び替え：issue #58、字下げの上げ下げ：issue #150）。
    /// - Parameters:
    ///   - rawParentID: 動かした先の親。nil ならページのすぐ下。
    ///   - rawAfterBlockID: 親の中で、このブロックの後ろへ。nil なら先頭。
    public func moveBlock(
        pageID rawPageID: String, blockID rawBlockID: String,
        under rawParentID: String? = nil, after rawAfterBlockID: String?, at now: Date = Date()
    ) throws {
        let pageID = try resolvedID(rawPageID)
        let blockID = try resolvedID(rawBlockID)
        let afterBlockID = try rawAfterBlockID.map(resolvedID)
        let parentID = try rawParentID.map(resolvedID) ?? pageID
        guard afterBlockID != blockID, let oldParentID = try self.parentID(pageID: pageID, of: blockID) else { return }
        // 自分の中へは動かせない
        var ancestor = parentID
        while ancestor != pageID {
            guard ancestor != blockID, let next = try self.parentID(pageID: pageID, of: ancestor) else { return }
            ancestor = next
        }
        let siblings = try childIDs(pageID: pageID, of: oldParentID)
        guard let from = siblings.firstIndex(of: blockID) else { return }
        let previous = from > 0 ? siblings[from - 1] : nil
        guard oldParentID != parentID || previous != afterBlockID else { return }
        var ids = try childIDs(pageID: pageID, of: parentID).filter { $0 != blockID }
        if let afterBlockID {
            guard let index = ids.firstIndex(of: afterBlockID) else { return }
            ids.insert(blockID, at: index + 1)
        } else {
            ids.insert(blockID, at: 0)
        }
        func parent(_ id: String) -> String? { id == pageID ? nil : id }
        try db.transaction {
            let update = try db.prepare("UPDATE blocks SET parent_id = ?, position = ? WHERE page_id = ? AND id = ?")
            for (position, id) in ids.enumerated() {
                try update.run(.text(parentID), .int(position), .text(pageID), .text(id))
            }
            try enqueue(.moveBlock(.init(
                blockID: blockID, pageID: pageID, afterBlockID: afterBlockID, fromAfterBlockID: previous,
                parentID: parent(parentID), fromParentID: parent(oldParentID)
            )))
            try touch(pageID: pageID, at: now)
        }
        try recomputeSummary(pageID: pageID)
    }

    /// チェックを変えた項目を、チェック済みと未チェックのまとまりに合わせて動かす（issue #59）。
    /// - Parameter blockIDs: チェックを変えた項目。ほかの項目は動かさない。
    /// - Returns: 動かした数
    @discardableResult
    public func groupToggled(pageID rawPageID: String, blockIDs: Set<String>, at now: Date = Date()) throws -> Int {
        let pageID = try resolvedID(rawPageID)
        let moves = try groupMoves(pageID: pageID, blockIDs: blockIDs)
        for move in moves { try moveBlock(pageID: pageID, blockID: move.id, after: move.after, at: now) }
        return moves.count
    }

    /// `groupToggled` で動かす項目があるか。動かす前に、動かしてよいかを聞くのに使う。
    public func needsGrouping(pageID: String, blockIDs: Set<String>) throws -> Bool {
        try !groupMoves(pageID: resolvedID(pageID), blockIDs: blockIDs).isEmpty
    }

    private func groupMoves(pageID: String, blockIDs: Set<String>) throws -> [CheckedOrder.Move] {
        let toggled = Set(try blockIDs.map(resolvedID))
        let items = try blocks(pageID: pageID).compactMap { stored -> CheckedOrder.Item? in
            guard case let .toDo(toDo) = stored.block.content else { return nil }
            return .init(id: stored.block.id, checked: toDo.checked)
        }
        let order = try childIDs(pageID: pageID, of: pageID)
        return CheckedOrder.moves(items, toggled: toggled) { id in
            order.firstIndex(of: id).flatMap { $0 > 0 ? order[$0 - 1] : nil }
        }
    }

    /// 端末の本文での子ブロック（並び順）。
    func childIDs(pageID: String, of parentID: String) throws -> [String] {
        let statement = try db.prepare("SELECT id FROM blocks WHERE page_id = ? AND parent_id = ? ORDER BY position")
        try statement.bind(.text(pageID), .text(parentID))
        var ids: [String] = []
        while try statement.step() { ids.append(statement.text(0)) }
        return ids
    }

    public func setTitle(pageID rawPageID: String, title: String, at now: Date = Date()) throws {
        let pageID = try resolvedID(rawPageID)
        let statement = try db.prepare("SELECT title FROM pages WHERE id = ?")
        try statement.bind(.text(pageID))
        guard try statement.step() else { return }
        let before = statement.text(0)
        guard before != title else { return }
        try db.transaction {
            try db.prepare("UPDATE pages SET title = ? WHERE id = ?").run(.text(title), .text(pageID))
            try enqueue(.setTitle(.init(pageID: pageID, before: before, after: title)))
            try touch(pageID: pageID, at: now)
        }
    }

    /// 端末に保存した今のタイトル。ノートが無ければ nil。
    public func title(pageID rawPageID: String) throws -> String? {
        let statement = try db.prepare("SELECT title FROM pages WHERE id = ?")
        try statement.bind(.text(try resolvedID(rawPageID)))
        return try statement.step() ? statement.text(0) : nil
    }

    /// タグを付ける／外す。
    public func setTag(pageID rawPageID: String, propertyID: String, option: SelectOption, on: Bool, at now: Date = Date()) throws {
        let pageID = try resolvedID(rawPageID)
        let statement = try db.prepare("SELECT multi_selects FROM pages WHERE id = ?")
        try statement.bind(.text(pageID))
        guard try statement.step() else { return }
        var multiSelects = (try? decoder.decode([String: [SelectOption]].self, from: statement.blob(0))) ?? [:]
        var tags = multiSelects[propertyID] ?? []
        let has = tags.contains { $0.name == option.name }
        guard has != on else { return }
        if on { tags.append(option) } else { tags.removeAll { $0.name == option.name } }
        multiSelects[propertyID] = tags
        try db.transaction {
            try db.prepare("UPDATE pages SET multi_selects = ? WHERE id = ?")
                .run(.blob(try encoder.encode(multiSelects)), .text(pageID))
            try enqueue(.changeTags(.init(
                pageID: pageID, propertyID: propertyID,
                add: on ? [option.name] : [], remove: on ? [] : [option.name]
            )))
            try touch(pageID: pageID, at: now)
        }
    }

    // MARK: - 自分の文章を残す（docs/editing.md 3.3）

    public func keptEdits(pageID rawPageID: String) throws -> [KeptEdit] {
        let pageID = try resolvedID(rawPageID)
        let statement = try db.prepare("""
        SELECT id, page_id, label, mine, notion, created_at FROM kept_edits WHERE page_id = ? ORDER BY id
        """)
        try statement.bind(.text(pageID))
        var result: [KeptEdit] = []
        while try statement.step() {
            result.append(KeptEdit(
                id: statement.int(0), pageID: statement.text(1), label: statement.text(2),
                mine: statement.text(3), notion: statement.text(4),
                createdAt: Date(timeIntervalSince1970: statement.double(5))
            ))
        }
        return result
    }

    /// 帯を閉じたとき。
    public func dismissKeptEdits(pageID rawPageID: String) throws {
        let pageID = try resolvedID(rawPageID)
        try db.prepare("DELETE FROM kept_edits WHERE page_id = ?").run(.text(pageID))
    }

    /// 30日たったものを消す。
    public func pruneKeptEdits(olderThan date: Date) throws {
        try db.prepare("DELETE FROM kept_edits WHERE created_at < ?").run(.date(date))
    }

    // MARK: - 送る側（EditSender）から使う

    /// 次に送る操作を取り、送っている間の印をつける。送り終えたら（失敗しても）`endSending` を呼ぶ。
    /// ほかで送っている途中なら nil。
    func beginSendingNext() throws -> EditQueue.Entry? {
        guard sendingSeq == nil else { return nil }
        finishLeftNotes()
        let statement = try db.prepare("SELECT seq, page_id, payload, last_error FROM pending_edits ORDER BY seq")
        // 同じノートの中では順番を守る。止まっているノートがあっても、ほかのノートの分は送る
        var waiting = deferredPages
        let heldDeletes = Set(try heldImageDeletes.map(resolvedID))
        while try statement.step() {
            let pageID = statement.text(1)
            if waiting.contains(pageID) { continue }
            // 権限が無いなどで止まっているノートと、まだ何も書いていない新しいノートは送らない
            if try !statement.isNull(3) || (heldNewPages.contains(pageID) && isBlank(pageID: pageID)) {
                waiting.insert(pageID)
                continue
            }
            let entry = EditQueue.Entry(seq: statement.int(0), edit: try decoder.decode(PendingEdit.self, from: statement.blob(2)))
            // 消した画像を目印にする操作は無いので、後の操作は先に送ってよい
            if case let .deleteBlock(delete) = entry.edit, heldDeletes.contains(delete.blockID) { continue }
            sendingSeq = entry.seq
            return entry
        }
        return nil
    }

    func endSending() {
        sendingSeq = nil
    }

    /// 競合したノートをいま書いているなら、キーボードを閉じるまで待つことにして true（画面の文字と端末の内容がずれないように）。
    func deferConflict(pageID: String) throws -> Bool {
        guard let editingPageID, try resolvedID(editingPageID) == pageID else { return false }
        deferredPages.insert(pageID)
        return true
    }

    /// タイトルも本文も空か（空白だけも空とみなす）。
    private func isBlank(pageID: String) throws -> Bool {
        let statement = try db.prepare("SELECT title FROM pages WHERE id = ?")
        try statement.bind(.text(pageID))
        guard try statement.step() else { return true }
        guard Self.isBlank(statement.text(0)) else { return false }
        return try blocks(pageID: pageID).allSatisfy { Self.isBlank($0.block.plainText) && $0.block.type != "image" }
    }

    private func isImage(pageID: String, blockID: String) throws -> Bool {
        guard let json = try blockJSON(pageID: pageID, blockID: blockID) else { return false }
        return (try? Block.decode(json: json))?.type == "image"
    }

    static func isBlank(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func removePendingEdit(seq: Int) throws {
        try db.prepare("DELETE FROM pending_edits WHERE seq = ?").run(.int(seq))
    }

    func removePendingEdits(pageID: String) throws {
        try db.prepare("DELETE FROM pending_edits WHERE page_id = ?").run(.text(pageID))
    }

    func failPendingEdit(seq: Int, message: String) throws {
        try db.prepare("UPDATE pending_edits SET last_error = ? WHERE seq = ?").run(.text(message), .int(seq))
    }

    /// 失敗した編集をもう一度送れるようにする（権限を直したあとなど）。
    public func retryFailedEdits() throws {
        try db.execute("UPDATE pending_edits SET last_error = NULL")
    }

    func keep(pageID: String, label: String, mine: String, notion: String, at now: Date = Date()) throws {
        try db.prepare("INSERT INTO kept_edits (page_id, label, mine, notion, created_at) VALUES (?, ?, ?, ?, ?)")
            .run(.text(pageID), .text(label), .text(mine), .text(notion), .date(now))
    }

    /// 端末のブロックをNotionの内容に入れ替える。
    /// 送っている間に書き足していたら（続きが送信待ちにある）、端末の内容を残す。
    func replaceLocalBlock(pageID: String, blockID: String, json: Data) throws {
        guard try !hasPendingEdit(blockID: blockID) else { return }
        try db.prepare("UPDATE blocks SET json = ? WHERE page_id = ? AND id = ?")
            .run(.blob(json), .text(pageID), .text(blockID))
        try recomputeSummary(pageID: pageID)
    }

    /// 端末のブロックのIDを付け替え、中身をNotionが返したものにする。
    /// 送っている間に書き足していたら（続きが送信待ちにある）、文字は端末の方を残す。
    func adoptBlock(pageID: String, localID: String, json: Data, newID: String) throws {
        var json = json
        if try hasPendingEdit(blockID: localID), let newer = try editableBlock(pageID: pageID, blockID: localID) {
            json = try newer.applied(to: json, editedAt: Date())
        }
        try db.transaction {
            try db.prepare("UPDATE blocks SET id = ?, json = ? WHERE page_id = ? AND id = ?")
                .run(.text(newID), .blob(json), .text(pageID), .text(localID))
            try db.prepare("UPDATE blocks SET parent_id = ? WHERE page_id = ? AND parent_id = ?")
                .run(.text(newID), .text(pageID), .text(localID))
            try db.prepare("UPDATE pending_checks SET block_id = ? WHERE block_id = ?").run(.text(newID), .text(localID))
            try replaceQueuedID(localID, with: newID)
            try addAlias(localID, newID)
        }
        try recomputeSummary(pageID: pageID)
    }

    /// 種類を変えたとき：新しい種類のブロックを足せたら、IDを付け替え、古い方を消す操作を積む。
    /// 消すのに失敗しても、足すところからやり直して同じ行が2つできないように分けておく。
    func finishKindChange(_ update: PendingEdit.UpdateBlock, seq: Int, json: Data, newID: String) throws {
        try removePendingEdit(seq: seq)
        try adoptBlock(pageID: update.pageID, localID: update.blockID, json: json, newID: newID)
        try enqueue(.deleteBlock(.init(blockID: update.blockID, pageID: update.pageID, before: update.before)))
    }

    /// 動かした先に同じ中身のブロックを作れたとき：IDを子ブロックごと付け替え、元を消す操作を積む。
    /// 端末の中身はそのまま残す（まだ送っていない書き換えやチェックが消えないように）。
    /// 消すのに失敗しても、足すところからやり直して同じ行が2つできないように分けておく。
    func finishMove(_ move: PendingEdit.MoveBlock, seq: Int, ids: [(old: String, new: String)], copied: Data) throws {
        try db.transaction {
            try renameBlocks(pageID: move.pageID, ids: ids)
            // すぐ次に消す。後回しにすると、元の親がまだ中に行を持っているように見えて、その親を消したり動かしたりできない
            var queue = try editQueue()
            queue.replaceEntry(seq: seq, with: .removeMoved(.init(blockID: move.blockID, pageID: move.pageID, copied: copied)))
            try writeQueue(queue)
        }
        try recomputeSummary(pageID: move.pageID)
    }

    /// 動かしたブロックの子ブロックのIDを付け替える。
    func adoptMovedChildren(pageID: String, ids: [(old: String, new: String)]) throws {
        try db.transaction { try renameBlocks(pageID: pageID, ids: ids) }
    }

    /// 端末のブロックのIDだけを付け替える（中身と並びはそのまま）。
    private func renameBlocks(pageID: String, ids: [(old: String, new: String)]) throws {
        for (old, new) in ids {
            if let json = try blockJSON(pageID: pageID, blockID: old),
               var object = try JSONSerialization.jsonObject(with: json) as? [String: Any] {
                object["id"] = new
                try db.prepare("UPDATE blocks SET id = ?, json = ? WHERE page_id = ? AND id = ?").run(
                    .text(new), .blob(try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])),
                    .text(pageID), .text(old)
                )
            }
            try db.prepare("UPDATE blocks SET parent_id = ? WHERE page_id = ? AND parent_id = ?")
                .run(.text(new), .text(pageID), .text(old))
            try db.prepare("UPDATE pending_checks SET block_id = ? WHERE block_id = ?").run(.text(new), .text(old))
            try replaceQueuedID(old, with: new)
            try addAlias(old, new)
        }
    }

    /// 端末で作ったページをNotionで作れたとき。IDとURLを付け替える。
    func adoptPage(localID: String, page: NotionPage) throws {
        try db.transaction {
            try db.prepare("UPDATE pages SET id = ?, url = ?, created_time = ? WHERE id = ?")
                .run(.text(page.id), .text(page.url), .date(page.createdTime), .text(localID))
            try db.prepare("UPDATE blocks SET page_id = ? WHERE page_id = ?").run(.text(page.id), .text(localID))
            try db.prepare("UPDATE blocks SET parent_id = ? WHERE page_id = ? AND parent_id = ?")
                .run(.text(page.id), .text(page.id), .text(localID))
            for table in ["pending_checks", "notices", "kept_edits"] {
                try db.prepare("UPDATE \(table) SET page_id = ? WHERE page_id = ?").run(.text(page.id), .text(localID))
            }
            try replaceQueuedID(localID, with: page.id)
            try addAlias(localID, page.id)
        }
    }

    /// 端末の本文での親（ページのすぐ下ならページのID）。ブロックが無ければ nil。
    func parentID(pageID: String, of blockID: String) throws -> String? {
        let statement = try db.prepare("SELECT parent_id FROM blocks WHERE page_id = ? AND id = ?")
        try statement.bind(.text(pageID), .text(blockID))
        return try statement.step() ? statement.text(0) : nil
    }

    private func hasChildren(pageID: String, blockID: String) throws -> Bool {
        let statement = try db.prepare("SELECT 1 FROM blocks WHERE page_id = ? AND parent_id = ? LIMIT 1")
        try statement.bind(.text(pageID), .text(blockID))
        return try statement.step()
    }

    /// 端末の本文で、あるブロックより前にある兄弟ブロック（近い順）。足す位置の代わりを探すのに使う。
    func previousSiblings(pageID: String, of blockID: String) throws -> [String] {
        let statement = try db.prepare("SELECT parent_id, position FROM blocks WHERE page_id = ? AND id = ?")
        try statement.bind(.text(pageID), .text(blockID))
        guard try statement.step() else { return [] }
        let parentID = statement.text(0)
        let position = statement.int(1)
        let siblings = try db.prepare("""
        SELECT id FROM blocks WHERE page_id = ? AND parent_id = ? AND position < ? ORDER BY position DESC
        """)
        try siblings.bind(.text(pageID), .text(parentID), .int(position))
        var ids: [String] = []
        while try siblings.step() { ids.append(siblings.text(0)) }
        return ids
    }

    /// 本文を次の同期で取り直す。
    func markNeedsRefetch(pageID: String) throws {
        try db.prepare("UPDATE pages SET body_edited_time = NULL WHERE id = ?").run(.text(pageID))
    }

    func setLocalTitle(pageID: String, title: String) throws {
        try db.prepare("UPDATE pages SET title = ? WHERE id = ?").run(.text(title), .text(pageID))
    }

    /// 送っている間にタグを変えていたら（続きが送信待ちにある）、端末のタグを残す。
    func setLocalMultiSelects(pageID: String, page: NotionPage) throws {
        let hasNewer = try pendingEdits().contains {
            if case let .changeTags(change) = $0 { return change.pageID == pageID }
            return false
        }
        guard !hasNewer else { return }
        try db.prepare("UPDATE pages SET multi_selects = ? WHERE id = ?")
            .run(.blob(try encoder.encode(page.multiSelectsByPropertyID)), .text(pageID))
    }

    func setNotice(pageID: String, message: String) throws {
        try db.prepare("""
        INSERT INTO notices (page_id, message) VALUES (?, ?)
        ON CONFLICT (page_id) DO UPDATE SET message = excluded.message
        """).run(.text(pageID), .text(message))
    }

    // MARK: - 仮のIDの付け替え

    /// 仮のIDが付け替わっていれば、今のID。付け替わっていなければそのまま。
    public func resolvedID(_ id: String) throws -> String {
        let statement = try db.prepare("SELECT new_id FROM id_aliases WHERE old_id = ?")
        var current = id
        // 種類を変えると、付け替えたIDがさらに付け替わることがある
        for _ in 0..<8 {
            try statement.bind(.text(current))
            guard try statement.step() else { break }
            let next = statement.text(0)
            // 種類を変えて付け替えた元のブロックが、Notionで戻されて端末にもあるなら、そのブロックのこと
            if !PendingEdit.isLocalID(current) {
                let existing = try db.prepare("SELECT 1 FROM blocks WHERE id = ? LIMIT 1")
                try existing.bind(.text(current))
                if try existing.step() { break }
            }
            current = next
        }
        return current
    }

    private func addAlias(_ old: String, _ new: String) throws {
        try db.prepare("INSERT OR REPLACE INTO id_aliases (old_id, new_id) VALUES (?, ?)").run(.text(old), .text(new))
    }

    // MARK: - 新しいノートを閉じたとき（docs/editing.md 2.1）

    /// 一覧の＋から作ったノートを閉じたとき。
    /// - 何も書いていなければ、ノートを作らない（端末から消し、Notionにも送らない）
    /// - 書いた分を送ったあとで全部消していたら、端末から消し、Notionでも空ならゴミ箱に入れる
    /// - タイトルが空なら、本文の1行目（最大40文字）をタイトルにする
    /// - Returns: ノートを作らなかったら true
    @discardableResult
    public func finishNewNote(pageID rawPageID: String, at now: Date = Date()) throws -> Bool {
        let pageID = try resolvedID(rawPageID)
        let isNew = heldNewPages.remove(rawPageID) != nil
        let titleStatement = try db.prepare("SELECT title FROM pages WHERE id = ?")
        try titleStatement.bind(.text(pageID))
        guard try titleStatement.step() else { return false }
        let title = titleStatement.text(0)

        if try isBlank(pageID: pageID) {
            // いま送っている途中のページは、もうNotionにできているかもしれない
            let isSending = try editQueue().entries.contains { entry in
                guard entry.seq == sendingSeq, case let .createPage(create) = entry.edit else { return false }
                return create.pageID == pageID
            }
            let isUnsent = PendingEdit.isLocalID(pageID) && !isSending
            // 前からあるページは空でも残す
            guard isUnsent || isNew else { return false }
            try db.transaction {
                for table in ["blocks", "pending_checks", "notices", "kept_edits"] {
                    try db.prepare("DELETE FROM \(table) WHERE page_id = ?").run(.text(pageID))
                }
                try db.prepare("DELETE FROM pages WHERE id = ?").run(.text(pageID))
                if isUnsent {
                    try removePendingEdits(pageID: pageID)
                } else {
                    // 書いた分を送ったあとで全部消した：残りの操作を送ってから、Notionでも空ならゴミ箱に入れる
                    try enqueue(.trashPage(.init(pageID: pageID)))
                }
            }
            return true
        }
        if Self.isBlank(title) {
            var fallback = Self.fallbackTitle(from: try blocks(pageID: pageID).map { $0.block.plainText })
            // 画像だけのノートは、共有ボタンから入れたときと同じ付け方にする
            if fallback.isEmpty { fallback = SharedNote.photoTitle(now) }
            try setTitle(pageID: pageID, title: fallback, at: now)
        }
        return false
    }

    static func unsentNewPages(_ db: SQLiteConnection) throws -> Set<String> {
        let statement = try db.prepare("SELECT id FROM pages WHERE id LIKE '\(PendingEdit.localIDPrefix)%'")
        var ids = Set<String>()
        while try statement.step() { ids.insert(statement.text(0)) }
        return ids
    }

    /// 新しいノートを開いたままアプリが終了していたら、画面を閉じたときと同じ片付けをする。
    /// しないと、何も書いていないノートが「無題」で残り、Notionにも作られる。
    func finishLeftNotes() {
        let pageIDs = leftNewPages
        leftNewPages = []
        for pageID in pageIDs { _ = try? finishNewNote(pageID: pageID) }
    }

    /// タイトルが無いときのタイトル：本文の最初の、空でない行（最大40文字）。
    static func fallbackTitle(from texts: [String]) -> String {
        for text in texts {
            for line in text.split(whereSeparator: \.isNewline) {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty { return String(trimmed.prefix(40)) }
            }
        }
        return ""
    }

    // MARK: - 内部

    func editQueue() throws -> EditQueue {
        let statement = try db.prepare("SELECT seq, payload FROM pending_edits ORDER BY seq")
        var entries: [EditQueue.Entry] = []
        while try statement.step() {
            entries.append(.init(seq: statement.int(0), edit: try decoder.decode(PendingEdit.self, from: statement.blob(1))))
        }
        return EditQueue(entries: entries, sendingSeq: sendingSeq)
    }

    private func writeQueue(_ queue: EditQueue) throws {
        try db.execute("DELETE FROM pending_edits")
        let insert = try db.prepare("INSERT INTO pending_edits (seq, page_id, block_id, payload) VALUES (?, ?, ?, ?)")
        for entry in queue.entries {
            try insert.run(
                .int(entry.seq), .text(entry.edit.pageID),
                entry.edit.blockID.map(SQLValue.text) ?? .null,
                .blob(try encoder.encode(entry.edit))
            )
        }
    }

    private func enqueue(_ edit: PendingEdit) throws {
        var queue = try editQueue()
        queue.enqueue(edit)
        try writeQueue(queue)
    }

    private func replaceQueuedID(_ old: String, with new: String) throws {
        var queue = try editQueue()
        queue.replaceID(old, with: new)
        try writeQueue(queue)
    }

    /// チェックだけが送信待ちのとき、その「変える前」の内容。
    private func pendingCheckBefore(blockID: String) throws -> EditableBlock? {
        let statement = try db.prepare("SELECT before_json FROM pending_checks WHERE block_id = ?")
        try statement.bind(.text(blockID))
        guard try statement.step() else { return nil }
        return (try? Block.decode(json: statement.blob(0))).flatMap(EditableBlock.init)
    }

    /// 編集したページを一覧のいちばん上に。本文はもう端末にあるので、取り直しの対象にはしない。
    private func touch(pageID: String, at now: Date) throws {
        try db.prepare("UPDATE pages SET last_edited_time = ?, body_edited_time = ? WHERE id = ?")
            .run(.date(now), .date(now), .text(pageID))
    }

    private func insertLocalBlock(pageID: String, parentID: String, after afterBlockID: String?, id: String, json: Data) throws {
        var position = 0
        if let afterBlockID {
            let statement = try db.prepare("SELECT position FROM blocks WHERE page_id = ? AND id = ?")
            try statement.bind(.text(pageID), .text(afterBlockID))
            if try statement.step() { position = statement.int(0) + 1 }
        }
        try db.prepare("UPDATE blocks SET position = position + 1 WHERE page_id = ? AND parent_id = ? AND position >= ?")
            .run(.text(pageID), .text(parentID), .int(position))
        try db.prepare("INSERT INTO blocks (page_id, id, parent_id, position, json) VALUES (?, ?, ?, ?, ?)")
            .run(.text(pageID), .text(id), .text(parentID), .int(position), .blob(json))
    }

    /// ブロックを子ブロックごと消す（Notionでも子ごと消える）。
    private func deleteLocalBlock(pageID: String, blockID: String) throws {
        let children = try db.prepare("SELECT id FROM blocks WHERE page_id = ? AND parent_id = ?")
        try children.bind(.text(pageID), .text(blockID))
        var childIDs: [String] = []
        while try children.step() { childIDs.append(children.text(0)) }
        for child in childIDs { try deleteLocalBlock(pageID: pageID, blockID: child) }
        try db.prepare("DELETE FROM blocks WHERE page_id = ? AND id = ?").run(.text(pageID), .text(blockID))
    }

    /// カードの冒頭と検索用の文字列を作り直す（本文を編集したとき）。
    func recomputeSummary(pageID: String) throws {
        let statement = try db.prepare("SELECT parent_id, json FROM blocks WHERE page_id = ? ORDER BY position")
        try statement.bind(.text(pageID))
        var rows: [(parentID: String, block: Block)] = []
        while try statement.step() {
            guard let block = try? Block.decode(json: statement.blob(1)) else { continue }
            rows.append((statement.text(0), block))
        }
        let topLevel = BodySummary.topLevel(pageID: pageID, rows: rows)
        try db.prepare("UPDATE pages SET preview = ?, body_text = ? WHERE id = ?")
            .run(.blob(try encoder.encode(BodySummary.preview(of: topLevel))),
                 .text(BodySummary.searchText(of: rows.map(\.block))), .text(pageID))
    }
}

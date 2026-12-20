import Foundation
import NotionKit

/// 送信待ちの編集をNotionへ送る（docs/editing.md 3.2）。
///
/// 古い順に1件ずつ、送る直前にNotionの今の内容を取り直して比べる。
/// 競合はブロック単位で判断し、Notion側が変わっていたらNotionを優先して送らない。
/// そのとき自分の文章は捨てずに `kept_edits` に残す（3.3）。
///
/// `last_edited_time` は分単位でしか変わらないので、日時ではなく内容（種類・文字・チェック）で比べる。
public struct EditSender: Sendable {
    public static let notionWinsNotice = PendingSender.notionWinsNotice
    public static let missingInsertPermission = "Notionのインテグレーションで「コンテンツを挿入」をオンにしてください"

    private let client: NotionClient
    private let store: NoteStore
    private let now: @Sendable () -> Date

    public init(client: NotionClient, store: NoteStore, now: @escaping @Sendable () -> Date = { Date() }) {
        self.client = client
        self.store = store
        self.now = now
    }

    /// 古い順に送る。通信できなければそこで止め（エラーを投げる）、残りは次に回す。
    /// 権限が無いなど、送り直しても通らないものは、理由を残してそこで止める。
    /// - Returns: 片付けた件数
    @discardableResult
    public func flush() async throws -> Int {
        var resolved = 0
        var alivePages: [String: NotionPage?] = [:]
        while let entry = try await store.firstPendingEdit() {
            try Task.checkCancellation()
            do {
                try await send(entry, alivePages: &alivePages)
                resolved += 1
            } catch let NotionError.api(status, code, message) where status == 400 || status == 403 {
                let reason = status == 403 ? Self.missingInsertPermission : "\(code): \(message)"
                try await store.failPendingEdit(seq: entry.seq, message: reason)
                return resolved
            }
        }
        return resolved
    }

    // MARK: - 1件ずつ

    private func send(_ entry: EditQueue.Entry, alivePages: inout [String: NotionPage?]) async throws {
        let edit = entry.edit
        if case let .createPage(create) = edit {
            try await createPage(create, seq: entry.seq)
            return
        }

        // ページがゴミ箱に入っている・消えているなら、そのページへの操作は全部送らない
        let pageID = edit.pageID
        if alivePages[pageID] == nil {
            alivePages[pageID] = try await fetchPage(pageID)
        }
        guard let remotePage = alivePages[pageID] ?? nil else {
            try await dropAll(pageID: pageID)
            return
        }

        switch edit {
        case .createPage:
            break
        case let .insertBlock(insert):
            try await insertBlock(insert, seq: entry.seq)
        case let .updateBlock(update):
            try await updateBlock(update, seq: entry.seq)
        case let .deleteBlock(delete):
            try await deleteBlock(delete, seq: entry.seq)
        case let .setTitle(title):
            let updated = try await setTitle(title, remote: remotePage, seq: entry.seq)
            if let updated { alivePages[pageID] = updated }
        case let .changeTags(change):
            let updated = try await changeTags(change, remote: remotePage, seq: entry.seq)
            if let updated { alivePages[pageID] = updated }
        }
    }

    private func createPage(_ create: PendingEdit.CreatePage, seq: Int) async throws {
        var properties: [String: Any] = [
            "title": ["title": create.title.isEmpty ? [] : [["type": "text", "text": ["content": create.title]]]],
        ]
        if let tagPropertyID = create.tagPropertyID {
            properties[tagPropertyID] = ["multi_select": create.tags.map { ["name": $0] }]
        }
        let page = try await client.createPage(dataSourceID: create.dataSourceID, properties: properties)
        try await store.removePendingEdit(seq: seq)
        try await store.adoptPage(localID: create.pageID, page: page)
        // タグの色はNotionが決めるので、返ってきたものにそろえる
        try await store.setLocalMultiSelects(pageID: page.id, page: page)
    }

    private func insertBlock(_ insert: PendingEdit.InsertBlock, seq: Int) async throws {
        let anchor = try await anchorForInsert(insert)
        let added = try await client.appendBlocksRaw(
            parentID: insert.pageID, children: [insert.block.newBlockBody], after: anchor
        )
        guard let block = added.first else { throw NotionError.decoding("足したブロックが返りません") }
        try await store.removePendingEdit(seq: seq)
        try await store.adoptBlock(pageID: insert.pageID, localID: insert.blockID, json: block.json, newID: block.block.id)
    }

    /// 足す位置。「この後ろ」のブロックがNotionで消えていたら、端末で1つ前にあり、Notionにも残っているブロックの後ろ。
    /// 無ければページの先頭（nil）。
    private func anchorForInsert(_ insert: PendingEdit.InsertBlock) async throws -> String? {
        guard let after = insert.afterBlockID else { return nil }
        if try await isAlive(blockID: after) { return after }
        for candidate in try await store.previousSiblings(pageID: insert.pageID, of: insert.blockID)
        where candidate != after && !PendingEdit.isLocalID(candidate) {
            if try await isAlive(blockID: candidate) { return candidate }
        }
        return nil
    }

    private func updateBlock(_ update: PendingEdit.UpdateBlock, seq: Int) async throws {
        guard let remote = try await fetchBlock(update.blockID) else {
            // ブロックが消えている：送らず、自分の文章を残して全文を取り直す
            try await store.removePendingEdit(seq: seq)
            try await store.keep(pageID: update.pageID, label: Self.label(update.after.kind, "書き換えた"),
                                 mine: update.after.text, notion: "（Notionで消されていました）", at: now())
            try await store.markNeedsRefetch(pageID: update.pageID)
            try await store.setNotice(pageID: update.pageID, message: Self.notionWinsNotice)
            return
        }
        let remoteState = EditableBlock(remote.block)

        if remoteState == update.after {
            // Notionでも同じ内容にしていた
            try await store.removePendingEdit(seq: seq)
            try await store.replaceLocalBlock(pageID: update.pageID, blockID: update.blockID, json: remote.json)
        } else if remoteState == update.before {
            try await store.removePendingEdit(seq: seq)
            if remote.block.type == update.after.kind.rawValue {
                let updated = try await client.updateBlockRaw(id: update.blockID, body: update.after.updateBody)
                try await store.replaceLocalBlock(pageID: update.pageID, blockID: update.blockID, json: updated.json)
            } else {
                // Notion APIはブロックの種類を変えられないので、新しい種類のブロックを後ろに足して古い方を消す
                let added = try await client.appendBlocksRaw(
                    parentID: update.pageID, children: [update.after.newBlockBody], after: update.blockID
                )
                guard let block = added.first else { throw NotionError.decoding("足したブロックが返りません") }
                try await client.deleteBlock(id: update.blockID)
                try await store.adoptBlock(pageID: update.pageID, localID: update.blockID, json: block.json, newID: block.block.id)
            }
        } else {
            // Notion側で変わっていた：Notionを優先し、自分の文章は残す
            try await store.removePendingEdit(seq: seq)
            try await store.replaceLocalBlock(pageID: update.pageID, blockID: update.blockID, json: remote.json)
            try await store.keep(pageID: update.pageID, label: Self.label(update.after.kind, "書き換えた"),
                                 mine: update.after.text, notion: remote.block.plainText, at: now())
            try await store.setNotice(pageID: update.pageID, message: Self.notionWinsNotice)
        }
    }

    private func deleteBlock(_ delete: PendingEdit.DeleteBlock, seq: Int) async throws {
        guard let remote = try await fetchBlock(delete.blockID) else {
            // もう消えている
            try await store.removePendingEdit(seq: seq)
            return
        }
        if EditableBlock(remote.block) == delete.before {
            try await client.deleteBlock(id: delete.blockID)
            try await store.removePendingEdit(seq: seq)
        } else {
            // Notionで書き足したものを消さないため、消さない。端末には全文を取り直して戻す
            try await store.removePendingEdit(seq: seq)
            try await store.keep(pageID: delete.pageID, label: Self.label(delete.before.kind, "消した"),
                                 mine: "（この行を消す）", notion: remote.block.plainText, at: now())
            try await store.markNeedsRefetch(pageID: delete.pageID)
            try await store.setNotice(pageID: delete.pageID, message: Self.notionWinsNotice)
        }
    }

    private func setTitle(_ title: PendingEdit.SetTitle, remote: NotionPage, seq: Int) async throws -> NotionPage? {
        if remote.title == title.after {
            try await store.removePendingEdit(seq: seq)
            return nil
        }
        if remote.title == title.before {
            let content: [[String: Any]] = title.after.isEmpty ? [] : [["type": "text", "text": ["content": title.after]]]
            let updated = try await client.updatePage(id: title.pageID, properties: ["title": ["title": content]])
            try await store.removePendingEdit(seq: seq)
            return updated
        }
        try await store.removePendingEdit(seq: seq)
        try await store.setLocalTitle(pageID: title.pageID, title: remote.title)
        try await store.keep(pageID: title.pageID, label: "タイトルを書き換えた", mine: title.after, notion: remote.title, at: now())
        try await store.setNotice(pageID: title.pageID, message: Self.notionWinsNotice)
        return nil
    }

    private func changeTags(_ change: PendingEdit.ChangeTags, remote: NotionPage, seq: Int) async throws -> NotionPage? {
        let current = (remote.multiSelectsByPropertyID[change.propertyID] ?? []).map(\.name)
        let merged = EditQueue.merged(current, adding: change.add, removing: change.remove)
        guard merged != current else {
            try await store.removePendingEdit(seq: seq)
            try await store.setLocalMultiSelects(pageID: change.pageID, page: remote)
            return nil
        }
        let updated = try await client.updatePage(
            id: change.pageID,
            properties: [change.propertyID: ["multi_select": merged.map { ["name": $0] }]]
        )
        try await store.removePendingEdit(seq: seq)
        try await store.setLocalMultiSelects(pageID: change.pageID, page: updated)
        return updated
    }

    // MARK: - 取り直し

    /// ページを取る。消えている・ゴミ箱なら nil。
    private func fetchPage(_ id: String) async throws -> NotionPage? {
        do {
            let page = try await client.page(id: id)
            return page.inTrash ? nil : page
        } catch NotionError.api(let status, _, _) where status == 404 {
            return nil
        }
    }

    /// ブロックを取る。消えている・ゴミ箱なら nil。
    private func fetchBlock(_ id: String) async throws -> RawBlock? {
        do {
            let block = try await client.blockRaw(id: id)
            return block.block.inTrash ? nil : block
        } catch NotionError.api(let status, _, _) where status == 404 {
            return nil
        }
    }

    private func isAlive(blockID: String) async throws -> Bool {
        try await fetchBlock(blockID) != nil
    }

    /// ページが消えていたとき：そのページへの操作を全部捨てる。書いた文章は残す。
    private func dropAll(pageID: String) async throws {
        for edit in try await store.pendingEdits() where edit.pageID == pageID {
            switch edit {
            case let .insertBlock(insert) where !insert.block.text.isEmpty:
                try await store.keep(pageID: pageID, label: Self.label(insert.block.kind, "足した"),
                                     mine: insert.block.text, notion: "（ページが消されていました）", at: now())
            case let .updateBlock(update):
                try await store.keep(pageID: pageID, label: Self.label(update.after.kind, "書き換えた"),
                                     mine: update.after.text, notion: "（ページが消されていました）", at: now())
            default:
                break
            }
        }
        try await store.removePendingEdits(pageID: pageID)
        try await store.setNotice(pageID: pageID, message: "Notionでこのノートが消されていたので、書いた内容は送りませんでした")
    }

    static func label(_ kind: EditableBlock.Kind, _ action: String) -> String {
        let name: String
        switch kind {
        case .paragraph: name = "本文"
        case .heading1, .heading2, .heading3: name = "見出し"
        case .bulletedListItem: name = "箇条書き"
        case .numberedListItem: name = "番号付きリスト"
        case .toDo: name = "ToDo"
        case .quote: name = "引用"
        }
        return "\(name)を\(action)"
    }
}

import Foundation
import NotionKit

/// Notionから端末へ同期する（仕様4.8）。
///
/// 0. 送信待ちのチェックと編集を送る
/// 1. データソースのスキーマを保存（タグの選択肢と色）
/// 2. ページの一覧を全部取り、`last_edited_time` を保存
/// 3. 一覧に無いページを端末から消す
/// 4. `last_edited_time` が変わったページだけ、新しい順に本文を取り直す
///
/// 本文は1ページずつ保存するので、途中で止まっても（アプリが閉じられても）次の同期で続きから進む。
/// リクエストの間隔は `NotionClient` が空ける。
public struct SyncEngine: Sendable {
    private let client: NotionClient
    private let store: NoteStore
    private let now: @Sendable () -> Date

    public init(client: NotionClient, store: NoteStore, now: @escaping @Sendable () -> Date = { Date() }) {
        self.client = client
        self.store = store
        self.now = now
    }

    /// 1つのDBを同期する。キャンセルされたら、保存し終えたところまでで止まる。
    /// - Parameters:
    ///   - sendEdits: 送信待ちの編集も送るか。書いている途中は送らない（IDが付け替わるため）。
    ///   - progress: ページの一覧を取り終えたときと、本文を1ページ保存するたびに呼ぶ。
    public func sync(
        dataSourceID: String,
        sendEdits: Bool = true,
        progress: @escaping @Sendable (SyncStatus) async -> Void = { _ in }
    ) async throws {
        // 送信待ちのチェックを先に送る（仕様の「同期とオフラインの流れ」）
        try await PendingSender(client: client, store: store).flush()
        // 送信待ちの編集も送る（docs/editing.md 3.2）。送れなかったページは本文を取り直さない
        if sendEdits {
            try await EditSender(client: client, store: store, now: now).flush()
        }

        let dataSource = try await client.dataSource(id: dataSourceID)
        try await store.saveSnapshot(DataSourceSnapshot(dataSource))

        var ids = Set<String>()
        var cursor: String?
        repeat {
            try Task.checkCancellation()
            let page = try await client.queryDataSource(id: dataSourceID, startCursor: cursor)
            let alive = page.results.filter { !$0.inTrash }
            try await store.upsertPages(alive, dataSourceID: dataSourceID)
            ids.formUnion(alive.map(\.id))
            cursor = page.hasMore ? page.nextCursor : nil
        } while cursor != nil

        try await store.deletePages(dataSourceID: dataSourceID, keeping: ids)
        try await store.markListed(dataSourceID: dataSourceID, totalCount: ids.count, at: now())
        await progress(try await store.status(dataSourceID: dataSourceID))

        for page in try await store.pagesNeedingBody(dataSourceID: dataSourceID) {
            try Task.checkCancellation()
            let rows = try await fetchBlocks(under: page.id, pageID: page.id)
            try await store.saveBody(pageID: page.id, editedTime: page.lastEditedTime, blocks: rows)
            await progress(try await store.status(dataSourceID: dataSourceID))
        }
    }

    /// ブロックの子を、子の子まで順に取る。
    func fetchBlocks(under parentID: String, pageID: String, depth: Int = 0) async throws -> [BlockRow] {
        var rows: [BlockRow] = []
        var cursor: String?
        var position = 0
        repeat {
            try Task.checkCancellation()
            let list = try await client.blockChildrenRaw(blockID: parentID, startCursor: cursor)
            for raw in list.results {
                rows.append(BlockRow(id: raw.block.id, parentID: parentID, position: position, json: raw.json))
                position += 1
                // Notionの入れ子は深くても数段。念のため上限をつける。
                if raw.block.shouldFetchChildren && depth < 16 {
                    rows += try await fetchBlocks(under: raw.block.id, pageID: pageID, depth: depth + 1)
                }
            }
            cursor = list.hasMore ? list.nextCursor : nil
        } while cursor != nil
        return rows
    }
}

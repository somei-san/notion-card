import Foundation
import NotionKit

/// 送信待ちのチェックをNotionへ送る（仕様4.8.1）。
///
/// 送る直前にブロックを取り直して、端末が変える前に持っていた内容と比べる。
/// - 変わっていない → 送る
/// - すでに変えたい値になっている → 送らずに完了
/// - 内容が変わっている（Notionの方が新しい）→ Notionを優先して送らず、端末をNotionに合わせて知らせる
/// - ブロックが消えている → 捨てて、本文を取り直す。同じように知らせる
///
/// `last_edited_time` は分単位でしか変わらないので、日時ではなく内容（チェックの状態と文字）で比べる。
public struct PendingSender: Sendable {
    public static let notionWinsNotice = "Notion側で変更されていたので、Notionの内容に合わせました"

    private let client: NotionClient
    private let store: NoteStore

    public init(client: NotionClient, store: NoteStore) {
        self.client = client
        self.store = store
    }

    /// 古い順に送る。通信できなければそこで止め、残りは次に回す。
    /// - Returns: 片付けた件数
    @discardableResult
    public func flush() async throws -> Int {
        var resolved = 0
        for check in try await store.pendingChecks() {
            try Task.checkCancellation()
            try await send(check)
            resolved += 1
        }
        return resolved
    }

    private func send(_ check: PendingCheck) async throws {
        let remote: RawBlock
        do {
            remote = try await client.blockRaw(id: check.blockID)
        } catch NotionError.api(let status, _, _) where status == 404 {
            try await store.resolvePending(check, remoteJSON: nil, notice: Self.notionWinsNotice, refetchPage: true)
            return
        }
        if remote.block.inTrash {
            try await store.resolvePending(check, remoteJSON: nil, notice: Self.notionWinsNotice, refetchPage: true)
            return
        }

        let remoteState = Self.state(of: remote.block)
        let before = (try? Block.decode(json: check.before)).flatMap(Self.state)

        if remoteState?.checked == check.checked {
            // Notionでも同じ操作をしていた
            try await store.resolvePending(check, remoteJSON: remote.json, notice: nil, refetchPage: false)
        } else if let before, remoteState == before {
            let updated = try await client.setToDoCheckedRaw(blockID: check.blockID, checked: check.checked)
            try await store.resolvePending(check, remoteJSON: updated.json, notice: nil, refetchPage: false)
        } else {
            try await store.resolvePending(check, remoteJSON: remote.json, notice: Self.notionWinsNotice, refetchPage: false)
        }
    }

    struct ToDoState: Equatable {
        let checked: Bool
        let text: String
    }

    static func state(of block: Block) -> ToDoState? {
        guard case let .toDo(toDo) = block.content else { return nil }
        return ToDoState(checked: toDo.checked, text: toDo.richText.plainText)
    }
}

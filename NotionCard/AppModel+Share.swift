import Foundation
import NoteStore
import NotionKit
import OSLog

/// ほかのアプリの共有ボタンから入れる（docs/editing.md 2.11）。画面は共有の拡張（ShareExtension）が出す。
extension AppModel {
    /// Notionに断られて止まっているものの理由。
    var shareFailure: String? { pendingShares.lazy.compactMap(\.failure).first }
    var failedShareCount: Int { pendingShares.filter { $0.failure != nil }.count }

    /// 拡張が送り切れなかったものを送る。通信できなければ投げる（残ったものは次の同期で送る）。
    func sendShares(retriesFailures: Bool = false) async throws {
        guard let shareContainer else { return }
        pendingShares = shareContainer.pending()
        defer { pendingShares = shareContainer.pending() }
        guard !pendingShares.isEmpty else { return }
        try await ShareSender(client: client, container: shareContainer).flush(retriesFailures: retriesFailures)
    }

    /// 共有の画面に出すもの（タグと、入れる先に選べるノート）を、拡張から見える場所に書く。
    /// 開いたとき、同期のあと、アプリを離れたときに書く。
    func saveShareContext() async {
        guard let shareContainer else { return }
        guard phase == .ready, let database = currentDatabase else {
            writeShareContext(nil, to: shareContainer)
            return
        }
        let stored = (try? await noteStore.notes(dataSourceID: database.dataSourceID)) ?? []
        let snapshot = try? await noteStore.snapshot(dataSourceID: database.dataSourceID)
        // 読んでいる間に、接続の解除や切り替えがあったら捨てる
        guard phase == .ready, database.dataSourceID == currentDatabase?.dataSourceID else { return }
        writeShareContext(Self.shareContext(
            database: database, notes: stored, snapshot: snapshot, lockEnabled: settings.lockEnabled
        ), to: shareContainer)
    }

    private func writeShareContext(_ context: ShareContext?, to container: ShareContainer) {
        do {
            try container.saveContext(context)
        } catch {
            Logger(subsystem: "io.github.somei-san.NotionCard", category: "share")
                .error("共有の画面に渡すものを書けない：\(error.localizedDescription, privacy: .public)")
        }
    }

    nonisolated static func shareContext(
        database: RegisteredDatabase, notes: [NoteSummary], snapshot: DataSourceSnapshot?, lockEnabled: Bool
    ) -> ShareContext {
        var tagPropertyID: String?
        if case let .property(id, _) = database.tagProperty { tagPropertyID = id }
        return ShareContext(
            dataSourceID: database.dataSourceID,
            tagPropertyID: tagPropertyID,
            tags: NoteListLogic.sortedTags(
                NoteListLogic.tagOptions(snapshot: snapshot, propertyID: tagPropertyID, notes: notes),
                by: database.tagSort, recent: database.recentTags
            ),
            // まだNotionに無いノートには足せない
            notes: NoteListLogic.sorted(notes, by: .lastEdited).filter { !PendingEdit.isLocalID($0.id) }.map { note in
                let title = NoteListLogic.headline(note)
                let lines = note.preview.map { line in
                    switch line {
                    case let .text(text), let .toDo(text, _): DateLabel.display(text)
                    }
                }
                return .init(id: note.id, title: title, preview: lines.first { !$0.isEmpty && $0 != title } ?? "")
            },
            lockEnabled: lockEnabled
        )
    }
}

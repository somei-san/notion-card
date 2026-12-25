import Foundation
import NoteStore
import NotionKit

/// Notionへ送っている途中のタグの並び（issue #64）。
struct TagOrder: Equatable {
    let dataSourceID: String
    let propertyID: String
    let names: [String]
}

extension AppModel {
    /// タグの並びをNotionでも変える。画面はすぐ新しい順にし、送れなければ元の順に戻して知らせる。
    func setTagOrder(_ names: [String], propertyID: String, for dataSourceID: String) async {
        let order = TagOrder(dataSourceID: dataSourceID, propertyID: propertyID, names: names)
        tagCleanup.order = order
        // 「最近選んだ順」のままだと、並べ替えた結果が見えない
        try? setTagSort(.notion, for: dataSourceID)
        await loadNotes()
        // 選択肢は全部まとめて送り直すので、タグを消す処理と同時には送らない
        let previous = tagTasks.removal
        tagTasks.removal = Task { [weak self] in
            await previous?.value
            guard !Task.isCancelled else { return }
            await self?.sendTagOrder(order)
        }
    }

    private func sendTagOrder(_ order: TagOrder) async {
        // 新しいタグの付いたノートが送信待ちなら、先に送る（途中で増えたタグを消さないため）
        await sendPendingEditsNow()
        guard !Task.isCancelled else { return }
        do {
            let updated = try await TagReorderer(client: client).reorder(
                order.names, propertyID: order.propertyID, dataSourceID: order.dataSourceID
            )
            guard !Task.isCancelled else { return }
            try await noteStore.saveSnapshot(DataSourceSnapshot(updated))
        } catch {
            guard !Task.isCancelled else { return }
            showTagMessage(
                error as? TagReorderer.Failure == .tooManyOptions
                    ? "タグが100個を超えているので、Notionの並びは変えられませんでした"
                    : "タグの並びをNotionに送れませんでした。元の順に戻しました"
            )
        }
        // 送っている間にもう一度並べ替えていたら、そちらを見せたままにする
        if tagCleanup.order == order { tagCleanup.order = nil }
        await loadNotes()
    }
}

import Foundation
import NoteStore
import NotionKit

/// Notionへ送っている途中のタグの並びと色（issue #64）。
struct TagOrder: Equatable {
    let dataSourceID: String
    let propertyID: String
    /// 新しい並び。空なら並びは変えない
    var names: [String]
    /// 色を変えるタグの名前と、新しい色
    var colors: [String: NotionColor] = [:]
}

extension AppModel {
    /// タグの並びと色をNotionでも変える。画面はすぐ新しくし、送れなければ元に戻して知らせる。
    /// - Parameter names: 新しい並び。空なら並びは変えない
    func setTagOrder(
        _ names: [String], colors: [String: NotionColor] = [:], propertyID: String, for dataSourceID: String
    ) async {
        var order = TagOrder(dataSourceID: dataSourceID, propertyID: propertyID, names: names, colors: colors)
        // 前の変更をまだ送っている途中なら、それも入れておく（画面で一度元に戻って見えないように）
        if let sending = tagCleanup.order, sending.dataSourceID == dataSourceID, sending.propertyID == propertyID {
            if names.isEmpty { order.names = sending.names }
            order.colors = sending.colors.merging(colors) { $1 }
        }
        tagCleanup.order = order
        // 「最近選んだ順」のままだと、並べ替えた結果が見えない
        if !names.isEmpty { try? setTagSort(.notion, for: dataSourceID) }
        await loadNotes()
        // 選択肢は全部まとめて送り直すので、タグを消す処理と同時には送らない
        let previous = tagTasks.removal
        tagTasks.removal = Task { [weak self, order] in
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
                order.names, colors: order.colors, propertyID: order.propertyID, dataSourceID: order.dataSourceID
            )
            guard !Task.isCancelled else { return }
            try await noteStore.saveSnapshot(DataSourceSnapshot(updated))
        } catch {
            guard !Task.isCancelled else { return }
            let isOrderOnly = order.colors.isEmpty
            showTagMessage(
                error as? TagReorderer.Failure == .tooManyOptions
                    ? "タグが100個を超えているので、Notionの\(isOrderOnly ? "並び" : "タグ")は変えられませんでした"
                    : isOrderOnly
                        ? "タグの並びをNotionに送れませんでした。元の順に戻しました"
                        : "タグの変更をNotionに送れませんでした。元に戻しました"
            )
        }
        // 送っている間にもう一度変えていたら、そちらを見せたままにする
        if tagCleanup.order == order { tagCleanup.order = nil }
        await loadNotes()
    }
}

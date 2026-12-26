import Foundation
import NotionKit

/// 共有ボタンから受け取ったものをNotionへ送る。共有の拡張と、アプリの同期の両方から使う。
public struct ShareSender: Sendable {
    private let client: NotionClient
    private let container: ShareContainer

    public init(client: NotionClient, container: ShareContainer) {
        self.client = client
        self.container = container
    }

    /// 残っているものを古い順に送る。
    /// 通信できない・接続が切れているときは、そこで止めて投げる。Notionに断られたものは、理由を残して次へ進む。
    /// - Parameter retriesFailures: 前に断られたものも送り直す（写真を毎回送り直さないよう、ふだんは飛ばす）。
    /// - Returns: 送った件数。
    @discardableResult
    public func flush(retriesFailures: Bool = false) async throws -> Int {
        var sent = 0
        for note in container.pending() where retriesFailures || note.failure == nil {
            try Task.checkCancellation()
            guard container.claim(note.id) else { continue }
            defer { container.releaseClaim(note.id) }
            // 番を取る前に、もう一方が送り終えていることがある
            guard let current = container.note(id: note.id) else { continue }
            do {
                try await send(current)
                try container.remove(current.id)
                sent += 1
            } catch let NotionError.api(status, code, message) where (400..<500).contains(status) {
                var failed = container.note(id: current.id) ?? current
                failed.attemptedAt = nil
                failed.failure = NotionError.api(status: status, code: code, message: message).localizedDescription
                try container.update(failed)
            }
        }
        return sent
    }

    private func send(_ note: SharedNote) async throws {
        if let attemptedAt = note.attemptedAt, try await wasDelivered(note, since: attemptedAt) { return }

        var uploadIDs: [String] = []
        for image in note.images {
            uploadIDs.append(try await client.uploadFile(
                container.imageData(image, of: note), filename: image.filename, contentType: image.contentType
            ))
            container.renewClaim(note.id)
        }

        var attempt = note
        attempt.attemptedAt = Date()
        attempt.failure = nil
        try container.update(attempt)

        if case let .existing(pageID, _) = note.destination, try await isAlive(pageID) {
            try await client.appendBlocksAtEnd(parentID: pageID, children: note.blocks(uploadIDs: uploadIDs, isNewNote: false))
        } else {
            // 入れる先のノートが消えていたら、失くさないよう新しいノートにする
            _ = try await client.createPage(
                dataSourceID: note.dataSourceID,
                properties: properties(of: note),
                children: note.blocks(uploadIDs: uploadIDs, isNewNote: true)
            )
        }
    }

    private func properties(of note: SharedNote) -> [String: Any] {
        var properties: [String: Any] = ["title": ["title": SharedNote.richText(note.noteTitle)]]
        if let id = note.tagPropertyID, !note.tags.isEmpty {
            properties[id] = ["multi_select": note.tags.map { ["name": $0] }]
        }
        return properties
    }

    private func isAlive(_ pageID: String) async throws -> Bool {
        do {
            return try await !client.page(id: pageID).inTrash
        } catch let NotionError.api(status, _, _) where status == 404 {
            return false
        }
    }

    /// 前に送りかけた分が、返事を受け取れなかっただけでNotionに届いていたか。二重に入れないために見る。
    private func wasDelivered(_ note: SharedNote, since attemptedAt: Date) async throws -> Bool {
        // Notionの作成日時は分までしか無い
        let since = attemptedAt.addingTimeInterval(-60)
        let pages = try await client.queryDataSource(id: note.dataSourceID, pageSize: 50)
        if pages.results.contains(where: { $0.createdTime >= since && $0.title == note.noteTitle }) { return true }

        guard case let .existing(pageID, _) = note.destination, try await isAlive(pageID) else { return false }
        let expected = note.blocks(uploadIDs: note.images.map(\.filename), isNewNote: false).map(Self.signature)
        var recent: [String] = []
        var cursor: String?
        repeat {
            let list = try await client.blockChildrenRaw(blockID: pageID, startCursor: cursor)
            for raw in list.results {
                guard let json = try? JSONSerialization.jsonObject(with: raw.json) as? [String: Any],
                      let created = (json["created_time"] as? String).flatMap(Self.date), created >= since
                else { continue }
                recent.append(Self.signature(json))
            }
            cursor = list.hasMore ? list.nextCursor : nil
        } while cursor != nil
        guard !expected.isEmpty, recent.count >= expected.count else { return false }
        return (0...(recent.count - expected.count)).contains { Array(recent[$0..<($0 + expected.count)]) == expected }
    }

    /// 同じ行かを見るための、種類と文字。送る形とNotionが返す形のどちらからも作れる。
    private static func signature(_ block: [String: Any]) -> String {
        let type = block["type"] as? String ?? ""
        let items = (block[type] as? [String: Any])?["rich_text"] as? [[String: Any]] ?? []
        return type + ":" + items.compactMap { ($0["text"] as? [String: Any])?["content"] as? String }.joined()
    }

    private static func date(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text)
    }
}

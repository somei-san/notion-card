import Foundation
import NoteStore
import NotionKit
import Observation

/// 共有の画面の状態。共有の拡張で動く（docs/editing.md 2.11）。
@MainActor
@Observable
final class ShareModel {
    /// 受け取ったもの。
    struct Received {
        var content = SharedContent()
        var images: [ShareImage] = []
        /// 読めなかった写真の数
        var unreadableImages = 0

        var isEmpty: Bool { content.isEmpty && images.isEmpty }
    }

    /// nil なら、まだアプリをNotionとつないでいないか、入れてから一度も開いていない。
    let context: ShareContext?
    private(set) var received = Received()
    private(set) var isLoading = true
    private(set) var isUnlocked: Bool
    var destination: SharedNote.Destination = .newNote
    var memo = ""
    var tags: Set<String> = []
    var errorMessage: String?

    private let container: ShareContainer?
    private let authenticate: @MainActor (String) async -> Result<Void, Error>
    private var isSaved = false

    init(
        container: ShareContainer?,
        isConnected: Bool,
        authenticate: @escaping @MainActor (String) async -> Result<Void, Error>
    ) {
        self.container = container
        self.authenticate = authenticate
        context = isConnected ? container?.context() : nil
        isUnlocked = !(context?.lockEnabled ?? false)
    }

    func finishLoading(_ received: Received) {
        self.received = received
        isLoading = false
    }

    /// 今あるノートの一覧を出してよいか。Face IDロックがオンなら、初めて出すときに確かめる。
    func unlock() async -> Bool {
        if isUnlocked { return true }
        if case .success = await authenticate("入れる先のノートを選ぶためにロックを解除します") { isUnlocked = true }
        return isUnlocked
    }

    /// 端末に残す。送るのはこのあと。
    /// - Returns: 残したか。中身が何も無ければ残さない。
    func save() throws -> Bool {
        guard !isSaved, let context, let container else { return false }
        let hasMemo = !memo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard !received.isEmpty || hasMemo else { return false }
        let isNew = destination == .newNote
        let note = SharedNote(
            dataSourceID: context.dataSourceID,
            destination: destination,
            tagPropertyID: isNew ? context.tagPropertyID : nil,
            tags: isNew ? context.tags.map(\.name).filter(tags.contains) : [],
            content: received.content,
            memo: memo,
            images: received.images.map(\.image)
        )
        try container.add(note, files: received.images.map(\.file))
        isSaved = true
        return true
    }
}

import Foundation
import NoteStore
import NotionKit

/// 付いているノートが0件になったタグ（docs/editing.md 2.3.1）。
struct EmptiedTags: Equatable {
    let dataSourceID: String
    let propertyID: String
    var names: [String]

    /// 「#料理」「#買い物」
    var label: String { names.map { "「#\($0)」" }.joined() }
}

struct TagCleanupState: Equatable {
    /// アプリで外して0件になり、まだ消すか聞いていないタグ。
    var candidates: [EmptiedTags] = []
    /// 「タグを残す／タグを削除」を聞いているタグ。
    var question: EmptiedTags?
    /// 「タグを削除」を選び、まだ元に戻せるタグ。
    var undoable: EmptiedTags?
    /// Notionから消している途中のタグ。
    var removing: [EmptiedTags] = []
    /// Notionへ送っている途中の、タグの新しい並びと色（issue #64）。
    var order: TagOrder?
    /// 消せずに残したとき、並びを送れなかったときの知らせ。数秒で消える。
    var message: String?

    /// 端末に保存した選択肢に、まだNotionへ送り終えていない変更を重ねる。
    func applyingChanges(to snapshot: DataSourceSnapshot) -> DataSourceSnapshot {
        hidingRemovedTags(reordering(snapshot))
    }

    private func reordering(_ snapshot: DataSourceSnapshot) -> DataSourceSnapshot {
        guard let order, order.dataSourceID == snapshot.id else { return snapshot }
        return DataSourceSnapshot(
            id: snapshot.id,
            title: snapshot.title,
            multiSelectProperties: snapshot.multiSelectProperties.map { property in
                guard property.id == order.propertyID, let options = property.multiSelect?.options else { return property }
                return PropertySchema(
                    id: property.id, name: property.name, type: property.type,
                    multiSelect: .init(options: TagReorderer.recolored(
                        TagReorderer.reordered(options, by: order.names), order.colors
                    ))
                )
            }
        )
    }

    /// 「タグを削除」を選んだタグを、Notionから消える前でも選択肢に出さない。
    private func hidingRemovedTags(_ snapshot: DataSourceSnapshot) -> DataSourceSnapshot {
        let hidden = (removing + [undoable].compactMap { $0 }).filter { $0.dataSourceID == snapshot.id }
        guard !hidden.isEmpty else { return snapshot }
        return DataSourceSnapshot(
            id: snapshot.id,
            title: snapshot.title,
            multiSelectProperties: snapshot.multiSelectProperties.map { property in
                let names = Set(hidden.filter { $0.propertyID == property.id }.flatMap(\.names))
                guard !names.isEmpty, let options = property.multiSelect?.options else { return property }
                return PropertySchema(
                    id: property.id, name: property.name, type: property.type,
                    multiSelect: .init(options: options.filter { !names.contains($0.name) })
                )
            }
        )
    }
}

struct TagCleanupTasks {
    var countdown: Task<Void, Never>?
    var removal: Task<Void, Never>?
    var message: Task<Void, Never>?
    /// 「元に戻す」を選べる時間。
    var undoTime: Duration = .seconds(10)
    /// 外した直後、Notionの検索結果に反映されるのを待って数え直す間隔。
    var recheckDelays: [Duration] = [.milliseconds(1500), .seconds(3)]
}

extension AppModel {
    /// タグを付け外ししたとき。0件になったら、あとで聞くために覚えておく。
    func tagChanged(_ name: String, propertyID: String, on: Bool) async {
        guard let dataSourceID = currentDatabase?.dataSourceID else { return }
        let tag = EmptiedTags(dataSourceID: dataSourceID, propertyID: propertyID, names: [name])
        if on {
            tagCleanup.candidates.removeAll { $0 == tag }
            // 消すのを待っている間にまた付けたら、消さない
            if var undoable = tagCleanup.undoable, undoable.dataSourceID == dataSourceID,
               undoable.propertyID == propertyID, undoable.names.contains(name) {
                undoable.names.removeAll { $0 == name }
                if undoable.names.isEmpty {
                    await undoTagRemoval()
                } else {
                    tagCleanup.undoable = undoable
                    await loadNotes()
                }
            }
        } else if currentDatabase?.firstTag?.name == name {
            // 先頭に置いたタグは、0件になっても使い続けるので聞かない
        } else if await isUnused(name, in: tag), !tagCleanup.candidates.contains(tag) {
            tagCleanup.candidates.append(tag)
        }
    }

    /// 0件になったタグがあれば「タグを残す／タグを削除」を聞く。タグ画面を閉じたときに呼ぶ。
    ///
    /// 閉じた瞬間に出せるよう、端末のノートだけで決める。Notionで使われていないかは、消す直前に確かめる
    /// （先に確かめると数秒遅れて、次の操作に重なる）。
    func askAboutEmptiedTags(isOnline: Bool) async {
        guard tagCleanup.question == nil, let first = tagCleanup.candidates.first else { return }
        // オフラインでは消せないので、聞かずに残す
        guard !cannotSync(isOnline: isOnline) else {
            tagCleanup.candidates = []
            return
        }
        // 同じ項目のタグはまとめて聞く
        let group = tagCleanup.candidates.filter {
            $0.dataSourceID == first.dataSourceID && $0.propertyID == first.propertyID
        }
        tagCleanup.candidates.removeAll(where: group.contains)
        var asked = EmptiedTags(dataSourceID: first.dataSourceID, propertyID: first.propertyID, names: [])
        for name in group.flatMap(\.names) {
            // 外したあとの同期で、付いたノートが増えているかもしれない
            if await isUnused(name, in: asked) { asked.names.append(name) }
        }
        if !asked.names.isEmpty { tagCleanup.question = asked }
    }

    /// 「タグを残す」
    func keepEmptiedTags() {
        tagCleanup.question = nil
    }

    /// 「タグを削除」。すぐ選択肢から隠し、元に戻せる時間が過ぎてからNotionで消す。
    func removeEmptiedTags() async {
        guard let tags = tagCleanup.question else { return }
        tagCleanup.question = nil
        // 前に消したタグがまだ待っていれば、先に消す
        tagTasks.countdown?.cancel()
        commitTagRemoval()

        tagCleanup.undoable = tags
        tagCleanup.message = nil
        if let selected = database(id: tags.dataSourceID)?.selectedTag, tags.names.contains(selected) {
            try? setSelectedTag(nil, for: tags.dataSourceID)
        }
        let undoTime = tagTasks.undoTime
        tagTasks.countdown = Task { [weak self] in
            try? await Task.sleep(for: undoTime)
            guard !Task.isCancelled else { return }
            self?.commitTagRemoval()
        }
        await loadNotes()
    }

    /// 「元に戻す」。Notionからはまだ消していないので、隠すのをやめるだけ。
    func undoTagRemoval() async {
        tagTasks.countdown?.cancel()
        tagCleanup.undoable = nil
        await loadNotes()
    }

    private func commitTagRemoval() {
        guard let tags = tagCleanup.undoable else { return }
        tagCleanup.undoable = nil
        tagCleanup.removing.append(tags)
        // 選択肢は全部まとめて送り直すので、2つ同時には消さない
        let previous = tagTasks.removal
        tagTasks.removal = Task { [weak self] in
            await previous?.value
            guard !Task.isCancelled else { return }
            await self?.removeFromNotion(tags)
        }
    }

    private func removeFromNotion(_ tags: EmptiedTags) async {
        var kept = tags
        do {
            // 外したことを先に送る（送る前に数えると、まだ付いていることになる）
            await sendPendingEditsNow()
            var names: [String] = []
            for name in tags.names {
                if await isUnused(name, in: tags) { names.append(name) }
            }
            let result = try await TagCleaner(client: client).remove(
                names, propertyID: tags.propertyID, dataSourceID: tags.dataSourceID,
                retryDelays: tagTasks.recheckDelays
            )
            guard !Task.isCancelled else { return }
            let snapshot = DataSourceSnapshot(result.dataSource)
            try await noteStore.saveSnapshot(snapshot)
            // まだNotionに送っていなかったタグは、もともと選択肢に無い
            let remaining = snapshot.multiSelectProperties.first { $0.id == tags.propertyID }?.multiSelect?.options ?? []
            kept.names.removeAll { name in !remaining.contains { $0.name == name } }
            if !kept.names.isEmpty { showTagMessage("\(kept.label)はNotionで使われているので、残しました") }
        } catch {
            guard !Task.isCancelled else { return }
            showTagMessage("\(kept.label)を削除できませんでした。タグは残っています")
        }
        tagCleanup.removing.removeAll { $0 == tags }
        await loadNotes()
    }

    private func isUnused(_ name: String, in tags: EmptiedTags) async -> Bool {
        guard let notes = try? await noteStore.notes(dataSourceID: tags.dataSourceID) else { return false }
        return !notes.contains { $0.tags(propertyID: tags.propertyID).contains { $0.name == name } }
    }

    func showTagMessage(_ text: String) {
        tagCleanup.message = text
        tagTasks.message?.cancel()
        tagTasks.message = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            self?.tagCleanup.message = nil
        }
    }

    /// 接続の解除やDBを外したとき。消すのも並べ替えるのもやめる。
    func resetTagCleanup() {
        tagTasks.countdown?.cancel()
        tagTasks.removal?.cancel()
        tagTasks.message?.cancel()
        tagTasks.removal = nil
        tagCleanup = TagCleanupState()
    }
}

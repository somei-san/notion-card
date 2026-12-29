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
    /// 「消す／残す」を聞いているタグ。
    var question: EmptiedTags?
    /// 「消す」を選び、まだ元に戻せるタグ。
    var undoable: EmptiedTags?
    /// Notionから消している途中のタグ。
    var removing: [EmptiedTags] = []
    /// Notionへ送っている途中の、タグの新しい並び（issue #64）。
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
                    multiSelect: .init(options: TagReorderer.reordered(options, by: order.names))
                )
            },
            emoji: snapshot.emoji
        )
    }

    /// 「消す」を選んだタグを、Notionから消える前でも選択肢に出さない。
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
            },
            emoji: snapshot.emoji
        )
    }
}

struct TagCleanupTasks {
    var check: Task<Void, Never>?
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

    /// 0件になったタグがあれば、Notionでも0件か確かめて「消す／残す」を聞く。タグ画面を閉じたときに呼ぶ。
    func askAboutEmptiedTags() {
        guard tagTasks.check == nil, tagCleanup.question == nil, !tagCleanup.candidates.isEmpty else { return }
        tagTasks.check = Task { [weak self] in
            await self?.checkEmptiedTags()
            self?.tagTasks.check = nil
        }
    }

    private func checkEmptiedTags() async {
        // 外したことを先に送る（送る前に数えると、まだ付いていることになる）
        await sendPendingEditsNow()
        while !Task.isCancelled, let first = tagCleanup.candidates.first {
            // 同じ項目のタグはまとめて聞く
            let group = tagCleanup.candidates.filter {
                $0.dataSourceID == first.dataSourceID && $0.propertyID == first.propertyID
            }
            var names: [String] = []
            do {
                names = try await TagCleaner(client: client).removable(
                    group.flatMap(\.names), propertyID: first.propertyID, dataSourceID: first.dataSourceID,
                    retryDelays: tagTasks.recheckDelays
                )
            } catch is NotionError {
                showTagMessage("\(EmptiedTags(dataSourceID: "", propertyID: "", names: group.flatMap(\.names)).label)を消してよいか確かめられなかったので、残しました")
            } catch {
                // オフラインなど。聞かずに残す
            }
            guard !Task.isCancelled else { return }
            // 確かめている間にまた付けたタグは、候補から外れている
            let asked = EmptiedTags(
                dataSourceID: first.dataSourceID, propertyID: first.propertyID,
                names: names.filter { name in
                    tagCleanup.candidates.contains {
                        $0.dataSourceID == first.dataSourceID && $0.propertyID == first.propertyID && $0.names == [name]
                    }
                }
            )
            tagCleanup.candidates.removeAll(where: group.contains)
            if !asked.names.isEmpty {
                tagCleanup.question = asked
                return
            }
        }
    }

    /// 「残す」
    func keepEmptiedTags() {
        tagCleanup.question = nil
        askAboutEmptiedTags()
    }

    /// 「消す」。すぐ選択肢から隠し、元に戻せる時間が過ぎてからNotionで消す。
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
        askAboutEmptiedTags()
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
            var names: [String] = []
            for name in tags.names {
                if await isUnused(name, in: tags) { names.append(name) }
            }
            let result = try await TagCleaner(client: client).remove(
                names, propertyID: tags.propertyID, dataSourceID: tags.dataSourceID
            )
            guard !Task.isCancelled else { return }
            try await noteStore.saveSnapshot(DataSourceSnapshot(result.dataSource))
            kept.names.removeAll(where: result.removed.contains)
            if !kept.names.isEmpty { showTagMessage("\(kept.label)はNotionで使われているので、残しました") }
        } catch {
            guard !Task.isCancelled else { return }
            showTagMessage("\(kept.label)を消せませんでした。タグは残っています")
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
        tagTasks.check?.cancel()
        tagTasks.countdown?.cancel()
        tagTasks.removal?.cancel()
        tagTasks.message?.cancel()
        tagTasks.check = nil
        tagTasks.removal = nil
        tagCleanup = TagCleanupState()
    }
}

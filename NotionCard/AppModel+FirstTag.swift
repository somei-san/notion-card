import NoteStore
import NotionKit

extension AppModel {
    /// 「すべて」より前に置くタグ（仕様4.2）。DBごとに1つ、この端末だけに覚える。
    func setFirstTag(_ option: SelectOption?, for dataSourceID: String) throws {
        try updateDatabase(dataSourceID) { $0.firstTag = option.map(FirstTag.init) }
    }

    /// 見ているタグの名前がNotionで変わったら、新しい名前の一覧にする（前の名前のままだと0件になる）。
    func followRenamedTag(from old: DataSourceSnapshot, to new: DataSourceSnapshot) {
        guard let database = currentDatabase, let selected = database.selectedTag, old.id == new.id,
              case let .property(propertyID, _) = database.tagProperty else { return }
        func options(_ snapshot: DataSourceSnapshot) -> [SelectOption] {
            snapshot.multiSelectProperties.first { $0.id == propertyID }?.multiSelect?.options ?? []
        }
        guard !options(new).contains(where: { $0.name == selected }),
              let id = options(old).first(where: { $0.name == selected })?.id,
              let renamed = options(new).first(where: { $0.id == id }) else { return }
        try? updateDatabase(database.dataSourceID) { $0.showTag(renamed.name) }
    }

    /// Notionで名前が変わったら追いかけ、消えたら忘れて「すべて」に戻す。一覧を読み直したあとに呼ぶ。
    func refreshFirstTag() {
        guard let database = currentDatabase, let firstTag = database.firstTag,
              case let .property(propertyID, _) = database.tagProperty,
              snapshot?.multiSelectProperties.contains(where: { $0.id == propertyID }) == true else { return }
        let options = NoteListLogic.tagOptions(snapshot: snapshot, propertyID: propertyID, notes: notes)
        let found = firstTag.find(in: options).map(FirstTag.init)
        guard found != firstTag else { return }
        try? updateDatabase(database.dataSourceID) {
            $0.firstTag = found
            if $0.selectedTag == firstTag.name { $0.showTag(found?.name) }
        }
    }
}

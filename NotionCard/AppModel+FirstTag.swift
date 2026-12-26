import NotionKit

extension AppModel {
    /// 「すべて」より前に置くタグ（仕様4.2）。DBごとに1つ、この端末だけに覚える。
    func setFirstTag(_ option: SelectOption?, for dataSourceID: String) throws {
        try updateDatabase(dataSourceID) { $0.firstTag = option.map(FirstTag.init) }
    }

    /// アプリを起動し直したとき（裏から戻ったときは呼ばない）：先頭のタグを決めてあるDBは、そのタグの一覧から始める。
    func showFirstTags() {
        for index in settings.databases.indices {
            if let firstTag = settings.databases[index].firstTag {
                settings.databases[index].showTag(firstTag.name)
            }
        }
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

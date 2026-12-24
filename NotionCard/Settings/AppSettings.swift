import Foundation
import NotionKit

/// 絞り込みに使う項目（仕様4.5）。
enum TagProperty: Codable, Equatable, Hashable {
    /// まだ選んでいない（マルチセレクト項目が2つ以上あるDBを追加した直後）。
    case notChosen
    /// 使わない（タグで絞り込まない）。
    case unused
    /// この項目を使う。名前はNotion側で変わりうるので、IDで覚えて名前は表示用に持つ。
    case property(id: String, name: String)

    /// DBを追加したときの最初の値。1つだけなら自動で選び、0個なら「使わない」。
    static func initial(for dataSource: DataSource) -> TagProperty {
        let candidates = dataSource.multiSelectProperties
        switch candidates.count {
        case 0: return .unused
        case 1: return .property(id: candidates[0].id, name: candidates[0].name)
        default: return .notChosen
        }
    }
}

/// アプリに登録したDB（正確にはNotionのデータソース）。
struct RegisteredDatabase: Codable, Equatable, Identifiable {
    var id: String { dataSourceID }

    let dataSourceID: String
    var databaseID: String?
    var title: String
    var notionURL: URL?
    private(set) var tagProperty: TagProperty
    /// 一覧で選んでいるタグ。nil は「すべて」。
    var selectedTag: String?
    /// タグの並び順（issue #61）。
    var tagOrder: TagOrder = .property
    /// 選んだタグの名前。新しい順。
    private(set) var recentTags: [String] = []
    /// カードの並び順（issue #39）。
    var noteOrder: NoteOrder = .edited
    /// 自分で並べたノートのID。並べたことが無ければ空。
    var manualOrder: [String] = []
    /// カードの見せ方（issue #43）。
    var cardLayout: CardLayout = .grid
    /// 最近の検索（issue #42）。新しい順。
    var recentSearches: [String] = []

    init(dataSource: DataSource) {
        dataSourceID = dataSource.id
        databaseID = dataSource.parent?.databaseId
        title = dataSource.title.plainText.isEmpty ? "無題のデータベース" : dataSource.title.plainText
        notionURL = dataSource.notionURL
        tagProperty = .initial(for: dataSource)
        selectedTag = nil
    }

    // 古い設定ファイル（項目が足りない）も、知らない値が入っていても読めるようにする
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        dataSourceID = try container.decode(String.self, forKey: .dataSourceID)
        databaseID = try container.decodeIfPresent(String.self, forKey: .databaseID)
        title = try container.decode(String.self, forKey: .title)
        notionURL = try container.decodeIfPresent(URL.self, forKey: .notionURL)
        tagProperty = try container.decode(TagProperty.self, forKey: .tagProperty)
        selectedTag = try container.decodeIfPresent(String.self, forKey: .selectedTag)
        tagOrder = (try? container.decodeIfPresent(TagOrder.self, forKey: .tagOrder)) ?? .property
        recentTags = try container.decodeIfPresent([String].self, forKey: .recentTags) ?? []
        noteOrder = (try? container.decodeIfPresent(NoteOrder.self, forKey: .noteOrder)) ?? .edited
        manualOrder = try container.decodeIfPresent([String].self, forKey: .manualOrder) ?? []
        cardLayout = (try? container.decodeIfPresent(CardLayout.self, forKey: .cardLayout)) ?? .grid
        recentSearches = try container.decodeIfPresent([String].self, forKey: .recentSearches) ?? []
    }

    /// タグを選んだことを覚える（「最近選んだ順」に使う）。
    mutating func rememberTag(_ name: String) {
        recentTags.removeAll { $0 == name }
        recentTags.insert(name, at: 0)
        recentTags = Array(recentTags.prefix(100))
    }

    /// 項目を変えたら、選んでいたタグは「すべて」に戻す（仕様4.5）。
    /// 同じ項目（IDが同じ）で名前だけ変わったときは、選んでいたタグを残す。
    mutating func setTagProperty(_ newValue: TagProperty) {
        if case let .property(oldID, _) = tagProperty, case let .property(newID, _) = newValue, oldID == newID {
            tagProperty = newValue
            return
        }
        guard newValue != tagProperty else { return }
        tagProperty = newValue
        selectedTag = nil
        recentTags = []
    }
}

/// 外観（仕様4.4 アプリの設定）。
enum Appearance: String, Codable, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "端末に合わせる"
        case .light: return "ライト"
        case .dark: return "ダーク"
        }
    }
}

struct AppSettings: Codable, Equatable {
    var databases: [RegisteredDatabase] = []
    /// 最後に開いたDB。
    var currentDataSourceID: String?
    var appearance: Appearance = .system
    /// Face IDロック（仕様5.2）。
    var lockEnabled = false
    /// ToDoだけのページで、チェック済みを下にまとめる（issue #32）。
    var groupCheckedToDos = true
    /// 並び替えるときの確認を出さない（「動かして、今後は表示しない」を選んだ。issue #58）。
    var skipsMoveWarning = false

    init() {}

    // 古い設定ファイル（項目が足りない）も読めるようにする
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        databases = try container.decodeIfPresent([RegisteredDatabase].self, forKey: .databases) ?? []
        currentDataSourceID = try container.decodeIfPresent(String.self, forKey: .currentDataSourceID)
        appearance = try container.decodeIfPresent(Appearance.self, forKey: .appearance) ?? .system
        lockEnabled = try container.decodeIfPresent(Bool.self, forKey: .lockEnabled) ?? false
        groupCheckedToDos = try container.decodeIfPresent(Bool.self, forKey: .groupCheckedToDos) ?? true
        skipsMoveWarning = try container.decodeIfPresent(Bool.self, forKey: .skipsMoveWarning) ?? false
    }
}

/// 設定の保存先。秘密情報（トークン）はここに入れない。
protocol SettingsStore {
    func load() -> AppSettings
    func save(_ settings: AppSettings) throws
}

/// Application Support の JSON に保存する。データ保護をかける（仕様5.2）。
struct FileSettingsStore: SettingsStore {
    let url: URL

    static func `default`() -> FileSettingsStore {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return FileSettingsStore(url: directory.appendingPathComponent("settings.json"))
    }

    func load() -> AppSettings {
        guard let data = try? Data(contentsOf: url),
              let settings = try? JSONDecoder().decode(AppSettings.self, from: data)
        else { return AppSettings() }
        return settings
    }

    func save(_ settings: AppSettings) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let data = try JSONEncoder().encode(settings)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

final class InMemorySettingsStore: SettingsStore {
    var settings: AppSettings

    init(_ settings: AppSettings = AppSettings()) {
        self.settings = settings
    }

    func load() -> AppSettings { settings }
    func save(_ settings: AppSettings) throws { self.settings = settings }
}

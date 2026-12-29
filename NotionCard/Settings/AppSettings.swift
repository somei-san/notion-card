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

/// 一覧のカードの並べ方（issue #43）。
enum CardLayout: String, Codable, CaseIterable, Identifiable {
    case grid, stack

    var id: String { rawValue }

    var label: String {
        switch self {
        case .grid: return "タイル"
        case .stack: return "縦1列"
        }
    }
}

/// 一覧のカードに出す本文の長さ。
enum CardLength: String, Codable, CaseIterable, Identifiable {
    case short, standard, long

    var id: String { rawValue }

    var label: String {
        switch self {
        case .short: return "短め"
        case .standard: return "標準"
        case .long: return "長め"
        }
    }

    /// 本文の合計の行数。`BodySummary.maxPreviewLines` より少なくする
    var lineCount: Int {
        switch self {
        case .short: return 4
        case .standard: return 6
        case .long: return 12
        }
    }
}

/// 一覧のノートの並び順（issue #39）。
enum NoteSort: String, Codable, CaseIterable, Identifiable {
    case lastEdited, created, title
    /// 自分で並べた順。Notionには並びを書く場所が無いので、端末にだけ持つ
    case manual

    var id: String { rawValue }

    var label: String {
        switch self {
        case .lastEdited: return "更新が新しい順"
        case .created: return "作成が新しい順"
        case .title: return "タイトル順"
        case .manual: return "自分で並べた順"
        }
    }
}

/// 一覧の上のタグの並び順（issue #61）。
enum TagSort: String, Codable, CaseIterable, Identifiable {
    case notion, recent

    var id: String { rawValue }

    var label: String {
        switch self {
        case .notion: return "Notionの並び"
        case .recent: return "最近選んだ順"
        }
    }
}

/// 「すべて」より前に置いたタグ。名前が変わっても追えるように、IDも覚える。
struct FirstTag: Codable, Equatable {
    let id: String?
    let name: String

    init(_ option: SelectOption) {
        id = option.id
        name = option.name
    }

    func find(in options: [SelectOption]) -> SelectOption? {
        options.first { id != nil && $0.id == id } ?? options.first { $0.name == name }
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
    private(set) var selectedTag: String?
    var cardLayout: CardLayout = .grid
    var cardLength: CardLength = .standard
    var noteSort: NoteSort = .lastEdited
    var tagSort: TagSort = .notion
    /// 「すべて」より前に置くタグ。アプリを開いたときに、その一覧から始める
    var firstTag: FirstTag?
    /// 自分で並べたノートのID。並べたことが無ければ空
    var manualOrder: [String] = []
    /// 一覧で選んだタグの名前。新しい順。
    private(set) var recentTags: [String] = []

    static let recentTagsLimit = 50

    init(dataSource: DataSource) {
        dataSourceID = dataSource.id
        databaseID = dataSource.parent?.databaseId
        title = dataSource.title.plainText.isEmpty ? "無題のデータベース" : dataSource.title.plainText
        notionURL = dataSource.notionURL
        tagProperty = .initial(for: dataSource)
        selectedTag = nil
    }

    // 古い設定ファイル（項目が足りない）も読めるようにする
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        dataSourceID = try container.decode(String.self, forKey: .dataSourceID)
        databaseID = try container.decodeIfPresent(String.self, forKey: .databaseID)
        title = try container.decode(String.self, forKey: .title)
        notionURL = try container.decodeIfPresent(URL.self, forKey: .notionURL)
        tagProperty = try container.decode(TagProperty.self, forKey: .tagProperty)
        selectedTag = try container.decodeIfPresent(String.self, forKey: .selectedTag)
        cardLayout = try container.decodeIfPresent(CardLayout.self, forKey: .cardLayout) ?? .grid
        cardLength = try container.decodeIfPresent(CardLength.self, forKey: .cardLength) ?? .standard
        noteSort = try container.decodeIfPresent(NoteSort.self, forKey: .noteSort) ?? .lastEdited
        tagSort = try container.decodeIfPresent(TagSort.self, forKey: .tagSort) ?? .notion
        firstTag = try container.decodeIfPresent(FirstTag.self, forKey: .firstTag)
        manualOrder = try container.decodeIfPresent([String].self, forKey: .manualOrder) ?? []
        recentTags = try container.decodeIfPresent([String].self, forKey: .recentTags) ?? []
    }

    /// タグの一覧に切り替える（nil は「すべて」）。本人が選んだのではないので、選んだ順には入れない。
    mutating func showTag(_ tag: String?) {
        selectedTag = tag
    }

    /// 一覧でタグを選ぶ（nil は「すべて」）。並び順の設定によらず、選んだ順は覚えておく。
    mutating func selectTag(_ tag: String?) {
        selectedTag = tag
        guard let tag else { return }
        recentTags.removeAll { $0 == tag }
        recentTags.insert(tag, at: 0)
        recentTags = Array(recentTags.prefix(Self.recentTagsLimit))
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
        firstTag = nil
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
    /// 文字の大きさの段階（`TextScale.steps` の番号。issue #142）。
    var textSizeStep = TextScale.standard
    /// Face IDロック（仕様5.2）。
    var lockEnabled = false
    /// ToDoだけのページで、チェック済みを下にまとめる（issue #32）。
    var groupCheckedToDos = true
    /// チェックした項目を、Notionの本文でも下へ移す（issue #59）。行を作り直すので、はじめはオフ。
    var sinksCheckedInNotion = false
    /// 上の設定にするかを、もう聞いた（初めて移すときに1回だけ聞く）。設定画面で切り替えたときも聞いたことにする。
    var askedSinkChecked = false
    /// 並び替えるときの確認を出さない（「動かして、今後は表示しない」を選んだ。issue #58）。
    var skipsMoveWarning = false
    /// 日付のリマインドが解除されることを、もう知らせた（アプリ全体で1回だけ知らせる。issue #51）。
    var toldAboutReminder = false
    /// 検索した言葉。新しい順（issue #42）。
    private(set) var recentSearches: [String] = []

    static let recentSearchesLimit = 10

    init() {}

    // 古い設定ファイル（項目が足りない）も読めるようにする
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        databases = try container.decodeIfPresent([RegisteredDatabase].self, forKey: .databases) ?? []
        currentDataSourceID = try container.decodeIfPresent(String.self, forKey: .currentDataSourceID)
        appearance = try container.decodeIfPresent(Appearance.self, forKey: .appearance) ?? .system
        textSizeStep = try container.decodeIfPresent(Int.self, forKey: .textSizeStep) ?? TextScale.standard
        if !TextScale.steps.indices.contains(textSizeStep) { textSizeStep = TextScale.standard }
        lockEnabled = try container.decodeIfPresent(Bool.self, forKey: .lockEnabled) ?? false
        groupCheckedToDos = try container.decodeIfPresent(Bool.self, forKey: .groupCheckedToDos) ?? true
        sinksCheckedInNotion = try container.decodeIfPresent(Bool.self, forKey: .sinksCheckedInNotion) ?? false
        askedSinkChecked = try container.decodeIfPresent(Bool.self, forKey: .askedSinkChecked) ?? false
        skipsMoveWarning = try container.decodeIfPresent(Bool.self, forKey: .skipsMoveWarning) ?? false
        toldAboutReminder = try container.decodeIfPresent(Bool.self, forKey: .toldAboutReminder) ?? false
        recentSearches = try container.decodeIfPresent([String].self, forKey: .recentSearches) ?? []
    }

    mutating func rememberSearch(_ query: String) {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        recentSearches.removeAll { $0 == query }
        recentSearches.insert(query, at: 0)
        recentSearches = Array(recentSearches.prefix(Self.recentSearchesLimit))
    }

    mutating func clearRecentSearches() {
        recentSearches = []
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

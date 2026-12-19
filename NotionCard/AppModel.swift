import Foundation
import NotionKit
import Observation

/// アプリ全体の状態。画面はここを見て切り替わる（screens.md の遷移図）。
@MainActor
@Observable
final class AppModel {
    enum Phase: Equatable {
        /// S8 初回の接続
        case needsToken
        /// S7 DBの追加（最初の1つ）
        case needsDatabase
        /// S1 カード一覧
        case ready
    }

    private(set) var phase: Phase = .needsToken
    private(set) var settings: AppSettings

    private let tokenStore: TokenStore
    private let settingsStore: SettingsStore
    private let makeClient: (NotionTokenProvider) -> NotionClient

    init(
        tokenStore: TokenStore = KeychainTokenStore(),
        settingsStore: SettingsStore = FileSettingsStore.default(),
        makeClient: @escaping (NotionTokenProvider) -> NotionClient = { NotionClient(tokenProvider: $0) }
    ) {
        self.tokenStore = tokenStore
        self.settingsStore = settingsStore
        self.makeClient = makeClient
        settings = settingsStore.load()
        updatePhase()
    }

    private var client: NotionClient { makeClient(tokenStore) }

    var currentDatabase: RegisteredDatabase? {
        settings.databases.first { $0.dataSourceID == settings.currentDataSourceID }
            ?? settings.databases.first
    }

    func database(id: String) -> RegisteredDatabase? {
        settings.databases.first { $0.dataSourceID == id }
    }

    // MARK: - 接続（S8）

    enum ConnectError: LocalizedError {
        case empty

        var errorDescription: String? {
            "トークンを貼り付けてください。"
        }
    }

    /// トークンを確かめてからKeychainに保存する。確かめられなければ保存しない。
    func connect(token rawToken: String) async throws {
        let token = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { throw ConnectError.empty }
        _ = try await makeClient(StaticTokenProvider(token)).me()
        try tokenStore.save(token)
        updatePhase()
    }

    /// 接続を解除：トークンと端末の保存データをすべて消す（仕様5.2）。
    func disconnect() throws {
        try tokenStore.delete()
        settings = AppSettings()
        try settingsStore.save(settings)
        updatePhase()
    }

    // MARK: - DB（S7・S9）

    /// インテグレーションに共有されているデータソース。
    func searchDataSources(query: String?) async throws -> [DataSource] {
        var results: [DataSource] = []
        var cursor: String?
        repeat {
            let page = try await client.searchDataSources(query: query, startCursor: cursor)
            results += page.results
            cursor = page.hasMore ? page.nextCursor : nil
        } while cursor != nil
        return results
    }

    /// スキーマ（マルチセレクト項目と選択肢）を取り直す。
    func fetchDataSource(id: String) async throws -> DataSource {
        try await client.dataSource(id: id)
    }

    /// DBを登録して、いま見ているDBにする。登録済みなら名前などを更新する。
    @discardableResult
    func addDatabase(dataSourceID: String) async throws -> RegisteredDatabase {
        let dataSource = try await client.dataSource(id: dataSourceID)
        let database: RegisteredDatabase
        if let index = settings.databases.firstIndex(where: { $0.dataSourceID == dataSourceID }) {
            settings.databases[index].title = RegisteredDatabase(dataSource: dataSource).title
            settings.databases[index].notionURL = dataSource.notionURL
            database = settings.databases[index]
        } else {
            database = RegisteredDatabase(dataSource: dataSource)
            settings.databases.append(database)
        }
        settings.currentDataSourceID = database.dataSourceID
        try settingsStore.save(settings)
        return database
    }

    /// 追加の流れを終えて一覧へ（S9の「完了」）。
    func finishSetup() {
        updatePhase()
    }

    func setTagProperty(_ tagProperty: TagProperty, for dataSourceID: String) throws {
        guard let index = settings.databases.firstIndex(where: { $0.dataSourceID == dataSourceID }) else { return }
        settings.databases[index].setTagProperty(tagProperty)
        try settingsStore.save(settings)
    }

    func selectDatabase(_ dataSourceID: String) throws {
        settings.currentDataSourceID = dataSourceID
        try settingsStore.save(settings)
    }

    func removeDatabase(_ dataSourceID: String) throws {
        settings.databases.removeAll { $0.dataSourceID == dataSourceID }
        if settings.currentDataSourceID == dataSourceID {
            settings.currentDataSourceID = settings.databases.first?.dataSourceID
        }
        try settingsStore.save(settings)
        updatePhase()
    }

    // MARK: -

    private func updatePhase() {
        if !tokenStore.hasToken {
            phase = .needsToken
        } else if settings.databases.isEmpty {
            phase = .needsDatabase
        } else {
            phase = .ready
        }
    }
}

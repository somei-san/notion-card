import Foundation
import NoteStore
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
    private(set) var settings: AppSettings {
        didSet { TextScale.current = TextScale.scale(step: settings.textSizeStep) }
    }

    /// DBごとの同期の進み具合。
    private(set) var syncStatuses: [String: SyncStatus] = [:]
    /// 同期中のDB。
    private(set) var syncingDataSourceID: String?
    /// 最後の同期の失敗（成功したら消す）。
    private(set) var syncErrorMessage: String?
    /// 最後の同期が401で止まった（接続し直すまで）。
    private(set) var isDisconnected = false

    /// いま見ているDBのノート（端末に保存した分）。
    private(set) var notes: [NoteSummary] = []
    /// いま見ているDBのスキーマ（タグの選択肢と色）。
    private(set) var snapshot: DataSourceSnapshot?
    private var notesLoadedFor: String?
    private var lastNotesReload = Date.distantPast

    let noteStore: NoteStore
    /// 全文で開いた画像（M8）。
    let imageCache: ImageCache
    private let imageLoader: ImageLoader
    private let tokenStore: TokenStore
    private let settingsStore: SettingsStore
    private let makeClient: (NotionTokenProvider) -> NotionClient
    /// 同期で使うクライアント。リクエストの間隔を守るため1つを使い回す。
    let client: NotionClient
    private var syncTask: Task<Void, Never>?
    private var sendTask: Task<Void, Never>?
    private var editSendTask: Task<Void, Never>?
    /// 最後に書いてから、送るまで待っている間のタスク。
    private var editTimer: Task<Void, Never>?
    /// 送っている間に、また送るように頼まれた。
    @ObservationIgnored private var sendsAgain = false
    /// 送信待ちの編集があるページ。
    private(set) var pendingEditPageIDs: Set<String> = []
    /// まだNotionへ送っていない変更（編集とToDoのチェック）があるページ。
    private(set) var unsentPageIDs: Set<String> = []
    /// Notionの内容に合わせたページ（カードの「Notionに合わせました」の印、issue #25）。
    private(set) var mergedPageIDs: Set<String> = []
    /// 送れずに止まっている編集の理由（権限が無いなど）。
    private(set) var editFailure: String?
    /// 送れずに止まっている編集があるページの数。
    private(set) var failedEditPageCount = 0
    /// 最後の送信が通信などで失敗して、次の同期を待っている（送り直せば通るもの。`editFailure` とは別）。
    var isSendFailing: Bool { editSendFailed || checkSendFailed }
    private var editSendFailed = false
    private var checkSendFailed = false
    /// 送信待ちの件数（全文の「送信待ち」の印を読み直すきっかけに使う）。
    private(set) var pendingRevision = 0
    /// 付いているノートが0件になったタグを消す途中の状態（AppModel+TagCleanup.swift、issue #19）。
    var tagCleanup = TagCleanupState()
    /// チェックした項目をNotionの本文でも移してよいか、聞いているところ（docs/editing.md 2.8）。
    var sinkQuestion: SinkQuestion?
    @ObservationIgnored var tagTasks = TagCleanupTasks()
    /// 共有の拡張とやり取りするフォルダー（AppModel+Share.swift）。
    @ObservationIgnored let shareContainer: ShareContainer?
    /// 共有ボタンから受け取って、まだNotionへ送っていないもの。
    var pendingShares: [SharedNote] = []

    init(
        tokenStore: TokenStore = KeychainTokenStore(),
        settingsStore: SettingsStore = FileSettingsStore.default(),
        noteStore: NoteStore = AppModel.openDefaultNoteStore(),
        imageCache: ImageCache = ImageCache(directory: AppModel.notesDirectory.appendingPathComponent("Images", isDirectory: true)),
        imageTransport: HTTPTransport = URLSessionTransport(),
        shareContainer: ShareContainer? = nil,
        makeClient: @escaping (NotionTokenProvider) -> NotionClient = { NotionClient(tokenProvider: $0) }
    ) {
        self.tokenStore = tokenStore
        self.settingsStore = settingsStore
        self.noteStore = noteStore
        self.imageCache = imageCache
        self.shareContainer = shareContainer
        self.makeClient = makeClient
        client = makeClient(tokenStore)
        imageLoader = ImageLoader(cache: imageCache, client: client, transport: imageTransport)
        settings = settingsStore.load()
        // init の中では didSet が動かない
        TextScale.current = TextScale.scale(step: settings.textSizeStep)
        showFirstTags()
        updatePhase()
    }

    /// Application Support/Notes/notes.sqlite。フォルダーにデータ保護をかける（仕様5.2）。
    nonisolated static var notesDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Notes", isDirectory: true)
    }

    nonisolated static func openDefaultNoteStore() -> NoteStore {
        let directory = notesDirectory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        #if os(iOS)
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: directory.path
        )
        #endif
        if let store = try? NoteStore(url: directory.appendingPathComponent("notes.sqlite")) {
            return store
        }
        // 開けなかったときは一時フォルダーで動かす（次の起動でまた試す）
        let fallback = FileManager.default.temporaryDirectory.appendingPathComponent("notes-\(UUID().uuidString).sqlite")
        return try! NoteStore(url: fallback)
    }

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
        isDisconnected = false
        updatePhase()
    }

    /// 接続を解除：トークンと端末の保存データをすべて消す（仕様5.2）。
    func disconnect() async throws {
        cancelSync()
        sendTask?.cancel()
        sendTask = nil
        editTimer?.cancel()
        editTimer = nil
        editSendTask?.cancel()
        resetTagCleanup()
        try tokenStore.delete()
        settings = AppSettings()
        try settingsStore.save(settings)
        try await noteStore.deleteAll()
        await imageCache.removeAll()
        shareContainer?.removeAll()
        pendingShares = []
        syncStatuses = [:]
        syncErrorMessage = nil
        editSendFailed = false
        checkSendFailed = false
        notes = []
        snapshot = nil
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
        // 追加したらすぐ取り込みを始める（新しい順に、裏で進む）
        startSync(dataSourceID: database.dataSourceID)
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

    func setAppearance(_ appearance: Appearance) throws {
        settings.appearance = appearance
        try settingsStore.save(settings)
    }

    func setTextSizeStep(_ step: Int) throws {
        guard step != settings.textSizeStep, TextScale.steps.indices.contains(step) else { return }
        settings.textSizeStep = step
        try settingsStore.save(settings)
    }

    func setLockEnabled(_ enabled: Bool) throws {
        settings.lockEnabled = enabled
        try settingsStore.save(settings)
    }

    func setGroupCheckedToDos(_ enabled: Bool) throws {
        settings.groupCheckedToDos = enabled
        try settingsStore.save(settings)
    }

    func setSinksCheckedInNotion(_ enabled: Bool) throws {
        settings.sinksCheckedInNotion = enabled
        settings.askedSinkChecked = true
        try settingsStore.save(settings)
    }

    func setSkipsMoveWarning(_ skips: Bool) throws {
        settings.skipsMoveWarning = skips
        try settingsStore.save(settings)
    }

    func setToldAboutReminder() throws {
        settings.toldAboutReminder = true
        try settingsStore.save(settings)
    }

    /// 一覧で選んでいるタグ（nil は「すべて」）。DBごとに覚える（仕様4.2）。
    func setSelectedTag(_ tag: String?, for dataSourceID: String) throws {
        guard let index = settings.databases.firstIndex(where: { $0.dataSourceID == dataSourceID }) else { return }
        settings.databases[index].selectTag(tag)
        try settingsStore.save(settings)
    }

    /// アプリを起動し直したとき（裏から戻ったときは呼ばない）：先頭のタグを決めてあるDBは、そのタグの一覧から始める。
    private func showFirstTags() {
        for index in settings.databases.indices {
            if let firstTag = settings.databases[index].firstTag {
                settings.databases[index].showTag(firstTag.name)
            }
        }
    }

    func updateDatabase(_ dataSourceID: String, _ change: (inout RegisteredDatabase) -> Void) throws {
        guard let index = settings.databases.firstIndex(where: { $0.dataSourceID == dataSourceID }) else { return }
        change(&settings.databases[index])
        try settingsStore.save(settings)
    }

    /// カードの並べ方（issue #43）。DBごとに覚える。
    func setCardLayout(_ layout: CardLayout, for dataSourceID: String) throws {
        guard let index = settings.databases.firstIndex(where: { $0.dataSourceID == dataSourceID }) else { return }
        settings.databases[index].cardLayout = layout
        try settingsStore.save(settings)
    }

    /// カードに出す本文の長さ。DBごとに覚える。
    func setCardLength(_ length: CardLength, for dataSourceID: String) throws {
        guard let index = settings.databases.firstIndex(where: { $0.dataSourceID == dataSourceID }) else { return }
        settings.databases[index].cardLength = length
        try settingsStore.save(settings)
    }

    /// ノートの並び順（issue #39）。DBごとに覚える。
    func setNoteSort(_ sort: NoteSort, for dataSourceID: String) throws {
        guard let index = settings.databases.firstIndex(where: { $0.dataSourceID == dataSourceID }) else { return }
        settings.databases[index].noteSort = sort
        if dataSourceID == currentDatabase?.dataSourceID {
            seedManualOrderIfNeeded(for: dataSourceID, notes: notes)
            notes = NoteListLogic.sorted(notes, by: sort, manualOrder: settings.databases[index].manualOrder)
        }
        try settingsStore.save(settings)
    }

    /// 初めて「自分で並べた順」にしたときは、そのときの並びから始める。
    private func seedManualOrderIfNeeded(for dataSourceID: String, notes: [NoteSummary]) {
        guard let index = settings.databases.firstIndex(where: { $0.dataSourceID == dataSourceID }),
              settings.databases[index].noteSort == .manual, settings.databases[index].manualOrder.isEmpty else { return }
        settings.databases[index].manualOrder = notes.map(\.id)
        try? settingsStore.save(settings)
    }

    /// 自分で並べた結果を覚える（issue #39）。今見ているDBだけ。
    /// - Parameter ids: 並べ替えたノートのID。タグで絞り込んだ分だけでよく、ほかのノートは動かさない。
    func setManualOrder(_ ids: [String], for dataSourceID: String) throws {
        guard dataSourceID == notesLoadedFor, dataSourceID == currentDatabase?.dataSourceID,
              let index = settings.databases.firstIndex(where: { $0.dataSourceID == dataSourceID }) else { return }
        let stored = settings.databases[index].manualOrder
        let placed = Set(stored)
        // まだ並べていないノートも、見えている場所（先頭）で全体の順に入れてから直す
        let unplaced = NoteListLogic.sorted(notes, by: .manual, manualOrder: stored).map(\.id).filter { !placed.contains($0) }
        let order = NoteListLogic.merging(ids, into: unplaced + stored)
        settings.databases[index].manualOrder = order
        if settings.databases[index].noteSort == .manual {
            notes = NoteListLogic.sorted(notes, by: .manual, manualOrder: order)
        }
        try settingsStore.save(settings)
    }

    /// 新しいノートは、Notionへ送るとIDが付け替わる。並べた場所を失わないように直す。
    private func resolveManualOrder(for dataSourceID: String) async {
        var resolved: [String: String] = [:]
        for id in database(id: dataSourceID)?.manualOrder ?? [] where PendingEdit.isLocalID(id) {
            let current = await resolvedID(id)
            if current != id { resolved[id] = current }
        }
        guard !resolved.isEmpty,
              let index = settings.databases.firstIndex(where: { $0.dataSourceID == dataSourceID }) else { return }
        settings.databases[index].manualOrder = settings.databases[index].manualOrder.map { resolved[$0] ?? $0 }
        try? settingsStore.save(settings)
    }

    /// タグの並び順（issue #61）。DBごとに覚える。
    func setTagSort(_ sort: TagSort, for dataSourceID: String) throws {
        guard let index = settings.databases.firstIndex(where: { $0.dataSourceID == dataSourceID }) else { return }
        settings.databases[index].tagSort = sort
        try settingsStore.save(settings)
    }

    /// 表示するDBを切り替える（仕様4.3）。最後に開いたDBとして覚える。
    func selectDatabase(_ dataSourceID: String) throws {
        guard settings.currentDataSourceID != dataSourceID else { return }
        settings.currentDataSourceID = dataSourceID
        try settingsStore.save(settings)
        // 前のDBのカードが一瞬見えないよう、すぐ空にする（保存済みの内容はすぐ読み直す）
        notes = []
        snapshot = nil
        notesLoadedFor = nil
    }

    func removeDatabase(_ dataSourceID: String) async throws {
        if syncingDataSourceID == dataSourceID { cancelSync() }
        resetTagCleanup()
        settings.databases.removeAll { $0.dataSourceID == dataSourceID }
        if settings.currentDataSourceID == dataSourceID {
            settings.currentDataSourceID = settings.databases.first?.dataSourceID
        }
        try settingsStore.save(settings)
        try await noteStore.deleteDataSource(dataSourceID)
        await pruneImages()
        syncStatuses[dataSourceID] = nil
        updatePhase()
    }

    // MARK: - 同期（仕様4.8）

    /// 裏で同期を始める。同じDBを同期中なら何もしない。別のDBを同期中なら止めて切り替える。
    func startSync(dataSourceID: String? = nil) {
        guard let id = dataSourceID ?? currentDatabase?.dataSourceID else { return }
        if syncingDataSourceID == id, syncTask != nil { return }
        cancelSync()
        syncingDataSourceID = id
        syncTask = Task { [weak self] in
            await self?.performSync(dataSourceID: id)
        }
    }

    /// 同期が終わるまで待つ（下に引いて同期するとき、テスト）。
    func syncNow(dataSourceID: String? = nil) async {
        startSync(dataSourceID: dataSourceID)
        await syncTask?.value
    }

    func cancelSync() {
        syncTask?.cancel()
        syncTask = nil
        syncingDataSourceID = nil
    }

    /// 保存済みの件数などを読み直す。
    func refreshSyncStatus(dataSourceID: String) async {
        syncStatuses[dataSourceID] = (try? await noteStore.status(dataSourceID: dataSourceID)) ?? .empty
    }

    private func performSync(dataSourceID: String) async {
        let engine = SyncEngine(client: client, store: noteStore)
        do {
            // 先に送ると、このあとの同期で一覧にも出る
            try await sendShares()
            try await engine.sync(dataSourceID: dataSourceID) { [weak self] status in
                await self?.setSyncStatus(status, for: dataSourceID)
            }
            syncErrorMessage = nil
            isDisconnected = false
            // 同期の中で送信待ちも送り終えている
            editSendFailed = false
            checkSendFailed = false
            pendingRevision += 1
            if dataSourceID == currentDatabase?.dataSourceID { await loadNotes() }
            await saveShareContext()
            await pruneImages()
        } catch {
            if !Task.isCancelled && !(error is CancellationError) {
                // 401は同期を止めて再接続を促す。保存済みの内容は読めるまま（仕様5.2）
                isDisconnected = (error as? NotionError) == .unauthorized
                syncErrorMessage = isDisconnected
                    ? "Notionとの接続が切れました。一覧の上の「接続し直す」から、トークンを貼り付け直してください。"
                    : error.localizedDescription
            }
        }
        if !Task.isCancelled {
            syncTask = nil
            syncingDataSourceID = nil
        }
    }

    private func setSyncStatus(_ status: SyncStatus, for dataSourceID: String) {
        syncStatuses[dataSourceID] = status
        // 取り込み中は一覧を2秒に1回だけ読み直す（1ページごとだと重い）
        if dataSourceID == currentDatabase?.dataSourceID, Date().timeIntervalSince(lastNotesReload) > 2 {
            Task { await loadNotes() }
        }
    }

    // MARK: - 検索（仕様4.10）

    func search(_ query: String, in dataSourceID: String) async -> [SearchResult] {
        (try? await noteStore.search(dataSourceID: dataSourceID, query: query)) ?? []
    }

    /// 検索の画面を開いたとき。最初の検索を待たせないよう、漢字の読みを先に付けておく。
    func prepareSearch(in dataSourceID: String) async {
        try? await noteStore.prepareSearch(dataSourceID: dataSourceID)
    }

    /// 結果を開いた言葉を覚える（issue #42）。打っている途中の言葉は残さない。
    func rememberSearch(_ query: String) {
        settings.rememberSearch(query)
        try? settingsStore.save(settings)
    }

    func clearRecentSearches() {
        settings.clearRecentSearches()
        try? settingsStore.save(settings)
    }

    // MARK: - バックグラウンド更新（仕様4.8）

    /// iOSに次のバックグラウンド更新を頼む（実行時刻は保証されない）。
    nonisolated static let backgroundRefreshID = "io.github.somei-san.NotionCard.refresh"

    /// バックグラウンド更新で呼ばれる。送信待ちを送り、登録したDBを順に同期する。
    /// 時間切れでキャンセルされたら、保存し終えたところまでで止まる（次の同期で続きから）。
    func backgroundRefresh() async {
        guard tokenStore.hasToken else { return }
        let engine = SyncEngine(client: client, store: noteStore)
        try? await sendShares()
        for database in settings.databases {
            if Task.isCancelled { break }
            do {
                try await engine.sync(dataSourceID: database.dataSourceID)
            } catch {
                break
            }
        }
        await loadNotes()
        await saveShareContext()
    }

    // MARK: - 全文（仕様4.6）

    /// 1ページの本文（端末に保存した分）。オフラインでも読める。
    func blocks(pageID: String) async -> [StoredBlock] {
        (try? await noteStore.blocks(pageID: pageID)) ?? []
    }

    /// 端末に保存した今のタイトル。書いた直後でも新しい（`notes` は送信のあとなどに読み直す）。
    func title(pageID: String) async -> String? {
        try? await noteStore.title(pageID: pageID)
    }

    // MARK: - 画像（M8）

    /// 画像のファイル。保存済みなら通信しない。無ければ取ってきて保存する。
    func imageFile(pageID: String, block: Block) async throws -> URL {
        let pending = noteStore.pendingImages
        guard let file = pending.file(blockID: block.id) else { return try await imageLoader.load(pageID: pageID, block: block) }
        // 送り終わるまでは、足したときのファイルを出す。送ったあとは、ほかの画像と同じ場所へ移す
        guard !PendingEdit.isLocalID(block.id) else { return file }
        let cached = try await imageCache.save(Data(contentsOf: file), pageID: pageID, blockID: block.id, version: block.lastEditedTime)
        pending.remove(blockID: block.id)
        return cached
    }

    /// 足す画像を、行を画面に出す前に置く。`id` は行に振る仮のID。
    func keepImage(_ data: Data, id: String) throws {
        try noteStore.pendingImages.save(data, blockID: id)
    }

    /// 画像を足す（docs/editing.md 2.14）。`id` は画面で先に振った仮のID。
    func insertImage(pageID: String, after afterBlockID: String?, image: SharedNote.Image, data: Data, id: String) async {
        try? await noteStore.insertImage(pageID: pageID, after: afterBlockID, image: image, data: data, id: id)
        await editsChanged()
        sendPendingEdits()
    }

    /// Notionで消されたページの画像を消す。
    private func pruneImages() async {
        guard let ids = try? await noteStore.allPageIDs() else { return }
        await imageCache.prune(keepingPages: ids)
    }

    // MARK: - チェックリスト（仕様4.7）

    /// 全文でToDoをタップしたとき。端末をすぐ変え、裏でNotionへ送る（オフラインなら送信待ちに残る）。
    func toggleToDo(pageID: String, blockID: String, checked: Bool) async {
        do {
            try await noteStore.toggleCheck(pageID: pageID, blockID: blockID, checked: checked)
        } catch {
            // 書き込めなければ、画面を端末の内容に戻す
            pendingRevision += 1
            return
        }
        await editsChanged()
        pendingRevision += 1
        reloadNotesSoon()
        sendPendingChecks()
        // 書き換えが送信待ちの行のチェックは、編集の方にまとまっている
        if pendingEditPageIDs.contains(await resolvedID(pageID)) { sendPendingEdits() }
    }

    @ObservationIgnored private var notesReloadTask: Task<Void, Never>?

    /// 一覧を少し後に読み直す。全件を読むので、チェックのたびに待つと続けて押したときに引っかかる。
    private func reloadNotesSoon() {
        notesReloadTask?.cancel()
        notesReloadTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await self?.loadNotes()
        }
    }

    /// 一覧の読み直しを待つ（テスト用）。
    func waitForNotesReload() async {
        await notesReloadTask?.value
    }

    /// 送信待ちのチェックを裏で送る。送り終えたら一覧と全文を読み直す。
    func sendPendingChecks() {
        guard sendTask == nil else { return }
        let sender = PendingSender(client: client, store: noteStore)
        sendTask = Task { [weak self] in
            // 続けてタップしたときにまとめて送れるよう、少しだけ待つ
            try? await Task.sleep(for: .milliseconds(800))
            guard let store = self?.noteStore else { return }
            var failed = false
            while !Task.isCancelled {
                let sent = (try? await sender.flush()) != nil
                failed = !sent
                let remaining = (try? await store.pendingChecks().count) ?? 0
                // 送れなければ（オフラインなど）止める。送っている間にタップされた分があれば続けて送る
                if !sent || remaining == 0 { break }
            }
            guard let self else { return }
            self.sendTask = nil
            self.checkSendFailed = failed
            self.pendingRevision += 1
            await self.loadNotes()
            // 送れずに残ったものは、次の同期（開いたとき・つながったとき）で送る
        }
    }

    func pendingBlockIDs(pageID: String) async -> Set<String> {
        (try? await noteStore.pendingBlockIDs(pageID: pageID)) ?? []
    }

    func notice(pageID: String) async -> String? {
        try? await noteStore.notice(pageID: pageID)
    }

    func clearNotice(pageID: String) async {
        try? await noteStore.clearNotice(pageID: pageID)
        await editsChanged()
    }

    // MARK: - 入力・編集（docs/editing.md）

    /// 全文画面で書いたとき。端末の本文をすぐ書き換えて送信待ちに積み、書くのが止まったら送る。
    func editBlock(pageID: String, blockID: String, to block: EditableBlock) async {
        try? await noteStore.updateBlock(pageID: pageID, blockID: blockID, to: block)
        await editsChanged()
        sendPendingEdits()
    }

    /// 行を足す。`id` は画面で先に振った仮のID（`NoteStore.newLocalID()`）。
    func insertBlock(pageID: String, after afterBlockID: String?, block: EditableBlock, id: String) async {
        _ = try? await noteStore.insertBlock(pageID: pageID, after: afterBlockID, block: block, id: id)
        await editsChanged()
        sendPendingEdits()
    }

    func deleteBlock(pageID: String, blockID: String) async {
        try? await noteStore.deleteBlock(pageID: pageID, blockID: blockID)
        await editsChanged()
        sendPendingEdits()
    }

    /// 消した行を戻す（issue #149）。`newID` は画面で先に振った仮のID。
    func restoreBlock(
        pageID: String, deletedID: String, as newID: String, block: EditableBlock, under parentID: String?, after afterBlockID: String?
    ) async {
        try? await noteStore.restoreBlock(
            pageID: pageID, deletedID: deletedID, as: newID, block: block, under: parentID, after: afterBlockID
        )
        await editsChanged()
        sendPendingEdits()
    }

    /// 本文の画像を消す（docs/editing.md 2.14）。ノートを閉じるまで、Notionには送らない。
    func deleteImage(pageID: String, blockID: String) async {
        try? await noteStore.deleteImage(pageID: pageID, blockID: blockID)
        await editsChanged()
        sendPendingEdits()
    }

    func restoreImage(pageID: String, blockID: String, under parentID: String?, after afterBlockID: String?) async {
        try? await noteStore.restoreImage(pageID: pageID, blockID: blockID, under: parentID, after: afterBlockID)
        await editsChanged()
        sendPendingEdits()
    }

    /// ノートを閉じた・アプリを離れたとき。待たせていた画像の削除を送れるようにする。
    func sendHeldImageDeletes() async {
        await noteStore.sendHeldImageDeletes()
    }

    /// 行を並び替える（issue #58）・別の行の中や外へ動かす（issue #150）。
    func moveBlock(pageID: String, blockID: String, under parentID: String? = nil, after afterBlockID: String?) async {
        try? await noteStore.moveBlock(pageID: pageID, blockID: blockID, under: parentID, after: afterBlockID)
        await editsChanged()
        sendPendingEdits()
    }

    /// ノートでチェックを変えた項目を、チェック済みのまとまり（外したなら未チェックのまとまり）へ移す（issue #59）。
    /// 端末で動かして送信待ちに積むだけ。送るのは呼ぶ側か、次の同期。
    /// 移してよいかをまだ聞いていなければ動かさない（聞くのはチェックしたとき。`askToSink`）。
    func groupToggled(pageID: String, blockIDs: Set<String>) async {
        guard settings.groupCheckedToDos, !blockIDs.isEmpty else { return }
        guard settings.sinksCheckedInNotion else {
            // 答える前にノートを閉じた：「移す」と答えたら、そのときに移す
            if sinkQuestion != nil { sinkQuestion = SinkQuestion(pageID: pageID, blockIDs: blockIDs, closed: true) }
            return
        }
        let moved = (try? await noteStore.groupToggled(pageID: pageID, blockIDs: blockIDs)) ?? 0
        guard moved > 0 else { return }
        await editsChanged()
        pendingRevision += 1
    }

    /// 項目をチェックしたとき。Notionの本文でも移すことになる項目なら、移してよいかを1回だけ聞く。
    func askToSink(pageID: String, blockID: String) async {
        guard settings.groupCheckedToDos, !settings.sinksCheckedInNotion, !settings.askedSinkChecked, sinkQuestion == nil,
              (try? await noteStore.needsGrouping(pageID: pageID, blockIDs: [blockID])) == true
        else { return }
        sinkQuestion = SinkQuestion(pageID: pageID, blockIDs: [blockID], closed: false)
    }

    /// 移してよいかに答えたとき。「移す」なら、開いているノートの分は、閉じたときに移す（`groupToggled`）。
    func answerSinkQuestion(moves: Bool) async {
        guard let question = sinkQuestion else { return }
        sinkQuestion = nil
        try? setSinksCheckedInNotion(moves)
        guard moves, question.closed else { return }
        await groupToggled(pageID: question.pageID, blockIDs: question.blockIDs)
        sendPendingEdits(after: .zero)
    }

    func setTitle(pageID: String, title: String) async {
        try? await noteStore.setTitle(pageID: pageID, title: title)
        await editsChanged()
        sendPendingEdits()
    }

    // MARK: - Notionを優先したときに残した自分の文章（docs/editing.md 3.3）

    func keptEdits(pageID: String) async -> [KeptEdit] {
        (try? await noteStore.keptEdits(pageID: pageID)) ?? []
    }

    /// 帯を閉じたとき。残した文章も消す。
    func dismissKeptEdits(pageID: String) async {
        try? await noteStore.dismissKeptEdits(pageID: pageID)
        try? await noteStore.clearNotice(pageID: pageID)
    }

    /// 残した文章を本文の末尾に足す。Notion側の内容は書き換えず、新しい段落として足すだけ。
    func appendToBody(pageID: String, text: String) async {
        var after = (try? await noteStore.blocks(pageID: pageID))?.last?.block.id
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            after = try? await noteStore.insertBlock(
                pageID: pageID, after: after, block: EditableBlock(kind: .paragraph, text: trimmed)
            )
        }
        await editsChanged()
        pendingRevision += 1
        await loadNotes()
        sendPendingEdits(after: .seconds(1))
    }

    /// 30日たった残した文章を消す（起動ごとに1回）。
    @ObservationIgnored private var didPruneKeptEdits = false

    private func pruneKeptEditsOnce() async {
        guard !didPruneKeptEdits else { return }
        didPruneKeptEdits = true
        try? await noteStore.pruneKeptEdits(olderThan: Date().addingTimeInterval(-30 * 24 * 60 * 60))
        try? await noteStore.prunePendingImages()
    }

    /// タグを付ける・外す（docs/editing.md 2.3）。無い名前は送ったときにNotionで選択肢が増える。
    func setTag(pageID: String, propertyID: String, option: SelectOption, on: Bool) async {
        try? await noteStore.setTag(pageID: pageID, propertyID: propertyID, option: option, on: on)
        await editsChanged()
        sendPendingEdits()
        await loadNotes()
        await tagChanged(option.name, propertyID: propertyID, on: on)
    }

    /// 一覧の＋（docs/editing.md 2.1）。端末にだけ作って一覧のいちばん上に出す。
    /// 絞り込み中のタグは最初から付ける。何も書かずに閉じたら `finishNewNote` で消える。
    func createNote(tag: SelectOption?) async -> NoteSummary? {
        guard let database = currentDatabase else { return nil }
        var tagPropertyID: String?
        if case let .property(id, _) = database.tagProperty { tagPropertyID = id }
        guard let pageID = try? await noteStore.createNote(
            dataSourceID: database.dataSourceID,
            title: "",
            tagPropertyID: tagPropertyID,
            tags: tag.map { [$0] } ?? [],
            holdUntilFinished: true
        ) else { return nil }
        await loadNotes()
        return note(id: pageID)
    }

    /// 新しいノートの画面を閉じたとき。何も書いていなければ作らない。タイトルが空なら本文の1行目にする。
    func finishNewNote(pageID: String) async {
        _ = try? await noteStore.finishNewNote(pageID: pageID)
        await editsChanged()
        await loadNotes()
    }

    /// 仮のID（local-…）が送ったあと付け替わっていれば、本当のID。
    func resolvedID(_ id: String) async -> String {
        (try? await noteStore.resolvedID(id)) ?? id
    }

    /// 同期できていない（オフライン・最後の同期の失敗・接続切れ）。
    func cannotSync(isOnline: Bool) -> Bool {
        !isOnline || syncErrorMessage != nil || isDisconnected
    }

    /// 「未送信」の印を出すか。送っている途中の数秒は出さず、送れていないときだけ出す（issue #30）。
    /// 一覧のカードと全文のToDoの行で同じ条件を使う。
    func showsUnsent(isOnline: Bool) -> Bool {
        cannotSync(isOnline: isOnline) || isSendFailing || editFailure != nil
    }

    private func editsChanged() async {
        pendingEditPageIDs = (try? await noteStore.pageIDsWithPendingEdits()) ?? []
        let checks = (try? await noteStore.pendingChecks()) ?? []
        unsentPageIDs = pendingEditPageIDs.union(checks.map(\.pageID))
        mergedPageIDs = (try? await noteStore.pageIDsWithNotices()) ?? []
        editFailure = try? await noteStore.editFailure()
        failedEditPageCount = (try? await noteStore.failedEditPageCount()) ?? 0
    }

    /// 送れずに止まった編集を、もう一度送る（権限を直したあとなど）。
    func retryFailedEdits() async {
        try? await noteStore.retryFailedEdits()
        editFailure = nil
        failedEditPageCount = 0
        sendPendingEdits(after: .zero)
        if shareFailure != nil {
            try? await sendShares(retriesFailures: true)
            startSync()
        }
    }

    /// 送信待ちの編集を裏で送る。書いている途中（キーボードが出ている間）でも送る。
    /// 1文字ごとには送らず、最後に書いてから `delay` だけ止まったらまとめて送る。
    /// - Parameter delay: 送る前に待つ時間。
    func sendPendingEdits(after delay: Duration = .seconds(3)) {
        editTimer?.cancel()
        editTimer = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.flushPendingEdits()
        }
    }

    /// 送信待ちの編集をすぐ送り、終わるまで待つ。
    func sendPendingEditsNow() async {
        editTimer?.cancel()
        flushPendingEdits()
        while let task = editSendTask { await task.value }
    }

    /// 送信待ちのチェックと編集をすべて送り、終わるまで待つ。
    func sendAllNow() async {
        sendPendingChecks()
        await sendTask?.value
        await sendPendingEditsNow()
    }

    /// すぐ送る。送っている途中なら、終わったあとでもう一度送る（通信の途中では止めない）。
    private func flushPendingEdits() {
        guard editSendTask == nil else {
            sendsAgain = true
            return
        }
        let sender = EditSender(client: client, store: noteStore)
        editSendTask = Task { [weak self] in
            let sent = (try? await sender.flush()) != nil
            guard let self else { return }
            self.editSendFailed = !sent
            self.editSendTask = nil
            await self.editsChanged()
            self.pendingRevision += 1
            await self.loadNotes()
            if self.sendsAgain {
                self.sendsAgain = false
                self.flushPendingEdits()
            }
        }
    }

    /// 全文画面で書き始めたとき（キーボードが出た）。書いているノートは同期で置き換えない（docs/editing.md 3.4）。
    func beginEditing(pageID: String) async {
        await noteStore.setEditingPage(pageID)
    }

    /// 書き終えたとき（キーボードを閉じた・画面を離れた）。
    func endEditing() async {
        await noteStore.setEditingPage(nil)
    }

    /// 送信を待つ（テスト用）。
    func waitForPendingSend() async {
        await sendTask?.value
        await editTimer?.value
        await editSendTask?.value
    }

    /// 一覧にある最新のノート（同期で更新されたら差し替わる）。
    func note(id: String) -> NoteSummary? {
        notes.first { $0.id == id }
    }

    // MARK: - 一覧（仕様4.1）

    /// 端末のノートと同期の状態を読み終えたか。読む前は `notes` が空でも、ノートが無いとは限らない。
    func hasLoadedNotes(dataSourceID: String) -> Bool {
        notesLoadedFor == dataSourceID && syncStatuses[dataSourceID] != nil
    }

    /// いま見ているDBのノートを端末から読む。
    func loadNotes() async {
        guard let id = currentDatabase?.dataSourceID else {
            notes = []
            snapshot = nil
            notesLoadedFor = nil
            return
        }
        lastNotesReload = Date()
        await pruneKeptEditsOnce()
        let stored = (try? await noteStore.notes(dataSourceID: id)) ?? []
        let loadedSnapshot = (try? await noteStore.snapshot(dataSourceID: id)).map(tagCleanup.applyingChanges(to:))
        await resolveManualOrder(for: id)
        // 読んでいる間にDBが切り替わっていたら捨てる
        guard id == currentDatabase?.dataSourceID else { return }
        // 並べ替えは画面を描くたびではなく、読んだときに1回だけする
        seedManualOrderIfNeeded(for: id, notes: stored)
        let loaded = NoteListLogic.sorted(
            stored.map { $0.matchingTagColors(of: loadedSnapshot) }, by: currentDatabase?.noteSort ?? .lastEdited, manualOrder: currentDatabase?.manualOrder ?? []
        )
        if notesLoadedFor != id || notes != loaded { notes = loaded }
        if snapshot != loadedSnapshot {
            if let old = snapshot, let new = loadedSnapshot { followRenamedTag(from: old, to: new) }
            snapshot = loadedSnapshot
        }
        notesLoadedFor = id
        refreshFirstTag()
        await editsChanged()
    }

    /// 開いたとき・DBを切り替えたとき。共有の画面に出すものは、時間のかかる同期を待たずに渡す。
    func openCurrentDatabase() async {
        await loadNotes()
        if let id = currentDatabase?.dataSourceID {
            await refreshSyncStatus(dataSourceID: id)
        }
        await saveShareContext()
        startSync()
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

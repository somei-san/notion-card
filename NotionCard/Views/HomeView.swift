import NoteStore
import NotionKit
import SwiftUI

/// S1 カード一覧（仕様4.1・4.2）。端末に保存した内容を表示し、同期は裏で行う。
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var network = NetworkMonitor()
    @State private var isShowingSwitcher = false
    @State private var isShowingDatabaseSettings = false
    @State private var isShowingAppSettings = false
    @State private var isShowingTagBoard = false
    /// 「最近選んだ順」の並びに使う。押したチップがその場で動かないよう、開いたときなどにだけ読み直す。
    @State private var recentTags: [String] = []
    @State private var isShowingReorder = false
    @State private var openedNote: NoteSummary?
    @State private var isShowingSearch = false
    /// 一覧の＋で作ったノート（docs/editing.md 2.1）
    @State private var newNote: NoteSummary?
    /// 閉じた同期の知らせ（issue #25）。中身が変わったらまた出す。
    @State private var dismissedNotices: Set<String> = []
    @State private var isShowingReconnect = false

    var body: some View {
        NavigationStack {
            Group {
                if let database = model.currentDatabase {
                    content(database)
                }
            }
            .background(Palette.ground)
            .toolbar { toolbar }
            .toolbarBackground(Palette.ground, for: .navigationBar)
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(isPresented: $isShowingDatabaseSettings) {
                if let database = model.currentDatabase {
                    DatabaseSettingsView(dataSourceID: database.dataSourceID)
                }
            }
            .navigationDestination(isPresented: $isShowingAppSettings) {
                AppSettingsView()
            }
            .navigationDestination(isPresented: $isShowingSearch) {
                if let database = model.currentDatabase {
                    SearchView(dataSourceID: database.dataSourceID, tagPropertyID: tagPropertyID)
                }
            }
            .navigationDestination(item: $openedNote) { note in
                NoteDetailView(note: note, tagPropertyID: tagPropertyID)
            }
            .navigationDestination(item: $newNote) { note in
                NoteDetailView(note: note, tagPropertyID: tagPropertyID, startsWriting: true)
            }
            .sheet(isPresented: $isShowingSwitcher) {
                DatabaseSwitcherSheet()
            }
            .sheet(isPresented: $isShowingTagBoard, onDismiss: refreshRecentTags) {
                if let database = model.currentDatabase { tagBoard(database) }
            }
            .sheet(isPresented: $isShowingReorder) {
                if let database = model.currentDatabase {
                    NoteReorderView(initial: shownNotes(database)) { ids in
                        try? model.setManualOrder(ids, for: database.dataSourceID)
                    }
                }
            }
            .sheet(isPresented: $isShowingReconnect) {
                // トークンを貼り直すだけ。保存済みのノートは消さない
                ConnectView {
                    isShowingReconnect = false
                    model.startSync()
                }
            }
            // 開いたとき・DBを切り替えたとき：保存済みの内容をすぐ出し、裏で同期
            .task(id: model.currentDatabase?.dataSourceID) {
                refreshRecentTags()
                await model.loadNotes()
                if let id = model.currentDatabase?.dataSourceID {
                    await model.refreshSyncStatus(dataSourceID: id)
                }
                model.startSync()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    refreshRecentTags()
                    model.startSync()
                }
            }
            .onChange(of: network.isOnline) { _, online in
                if online { model.startSync() }
            }
        }
        .modifier(TagCleanupPrompt())
        .environment(network)
    }

    private var tagPropertyID: String? {
        if case let .property(id, _) = model.currentDatabase?.tagProperty { return id }
        return nil
    }

    /// 一覧に出すノート：タグで絞り込んで、選んだ順に並べる。
    private func shownNotes(_ database: RegisteredDatabase) -> [NoteSummary] {
        let tag = tagPropertyID == nil ? nil : database.selectedTag
        let filtered = NoteListLogic.filter(model.notes, propertyID: tagPropertyID, tag: tag)
        return database.noteOrder.sorted(filtered, manualOrder: database.manualOrder)
    }

    private func refreshRecentTags() {
        recentTags = model.currentDatabase?.recentTags ?? []
    }

    /// 選んだ順に並べたタグ（issue #61）。
    private func sortedTags(_ database: RegisteredDatabase, counts: [String: Int]) -> [SelectOption] {
        let options = NoteListLogic.tagOptions(snapshot: model.snapshot, propertyID: tagPropertyID, notes: model.notes)
        return database.tagOrder.sorted(options, recent: recentTags, counts: counts)
    }

    private func tagBoard(_ database: RegisteredDatabase) -> some View {
        let counts = NoteListLogic.tagCounts(model.notes, propertyID: tagPropertyID)
        return TagBoardView(
            options: sortedTags(database, counts: counts),
            counts: counts,
            totalCount: model.notes.count,
            selected: database.selectedTag,
            order: database.tagOrder
        ) { order in
            refreshRecentTags()
            try? model.setTagOrder(order, for: database.dataSourceID)
        } onSelect: { tag in
            try? model.setSelectedTag(tag, for: database.dataSourceID)
        }
    }

    @ViewBuilder
    private func content(_ database: RegisteredDatabase) -> some View {
        let selectedTag = tagPropertyID == nil ? nil : database.selectedTag
        let shown = shownNotes(database)
        let columns = NoteListLogic.columns(shown, count: database.cardLayout.columnCount, tagPropertyID: tagPropertyID)

        ScrollView {
            VStack(spacing: 0) {
                let notice = syncNotice(database)
                if let lastSynced = notice.quietLastSynced {
                    QuietSyncLine(lastSyncedAt: lastSynced)
                }
                if let issue = notice.issue {
                    SyncIssueCard(issue: issue) {
                        perform(issue)
                    } onDismiss: {
                        dismissedNotices.insert(issue.key)
                    }
                }
                if tagPropertyID != nil {
                    TagChipsBar(
                        options: sortedTags(database, counts: NoteListLogic.tagCounts(model.notes, propertyID: tagPropertyID)),
                        selected: selectedTag
                    ) { tag in
                        try? model.setSelectedTag(tag, for: database.dataSourceID)
                    } onShowAll: {
                        isShowingTagBoard = true
                    }
                    .padding(.bottom, 6)
                }

                if shown.isEmpty {
                    emptyState(database, filtered: selectedTag != nil)
                        .padding(.top, 80)
                } else {
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(columns.indices, id: \.self) { index in
                            column(columns[index], order: database.noteOrder)
                        }
                    }
                    .padding(.horizontal, 14)

                    Text("\(shown.count.formatted())件のノート")
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.sub)
                        .padding(.vertical, 12)
                }
            }
            .padding(.bottom, 88)
        }
        .refreshable {
            await model.syncNow()
        }
        .overlay(alignment: .bottomTrailing) {
            newNoteButton(database, selectedTag: selectedTag)
        }
    }

    /// 同期の知らせ（issue #25）：できているときは何も出さず、できないときは最終同期を薄く、対応が要るときだけ説明する。
    private func syncNotice(_ database: RegisteredDatabase) -> SyncNotice {
        let mergedPages = model.notes.filter { model.mergedPageIDs.contains($0.id) }.count
        return SyncNotice.make(
            isOnline: network.isOnline,
            syncFailed: model.syncErrorMessage != nil && !model.isDisconnected,
            isDisconnected: model.isDisconnected,
            lastSyncedAt: model.syncStatuses[database.dataSourceID]?.lastSyncedAt,
            sendFailureReason: model.editFailure,
            failedSendPages: model.failedEditPageCount,
            mergedPages: mergedPages,
            dismissed: dismissedNotices
        )
    }

    private func perform(_ issue: SyncNotice.Issue) {
        switch issue {
        case .disconnected:
            isShowingReconnect = true
        case .sendFailed:
            Task { await model.retryFailedEdits() }
        case .mergedFromNotion:
            openedNote = model.notes.first { model.mergedPageIDs.contains($0.id) }
        case .stale:
            Task { await model.syncNow() }
        }
    }

    /// 右下の＋。絞り込み中のタグを付けた新しいノートを作り、本文から書き始める。
    private func newNoteButton(_ database: RegisteredDatabase, selectedTag: String?) -> some View {
        Button {
            Task {
                let tag = selectedTag.flatMap { name in
                    NoteListLogic.tagOptions(snapshot: model.snapshot, propertyID: tagPropertyID, notes: model.notes)
                        .first { $0.name == name }
                }
                if let note = await model.createNote(tag: tag) { newNote = note }
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(Palette.ground)
                .frame(width: 56, height: 56)
                .background(Palette.text, in: Circle())
                .shadow(color: .black.opacity(0.22), radius: 7, y: 4)
        }
        .padding(.trailing, 20)
        .padding(.bottom, 20)
        .accessibilityLabel("新しいノート")
    }

    private func column(_ notes: [NoteSummary], order: NoteOrder) -> some View {
        let showsUnsent = model.showsUnsent(isOnline: network.isOnline)
        return LazyVStack(spacing: 10) {
            ForEach(notes) { note in
                Button {
                    openedNote = note
                } label: {
                    NoteCardView(note: note, tagPropertyID: tagPropertyID, date: order.date(of: note),
                        isUnsent: showsUnsent && model.unsentPageIDs.contains(note.id),
                        isMerged: model.mergedPageIDs.contains(note.id))
                }
                .buttonStyle(.plain)
                .contextMenu {
                    if let url = note.url {
                        Link(destination: url) {
                            Label("Notionで開く", systemImage: "arrow.up.right.square")
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
    }

    @ViewBuilder
    private func emptyState(_ database: RegisteredDatabase, filtered: Bool) -> some View {
        let isSyncing = model.syncingDataSourceID == database.dataSourceID
        if filtered {
            ContentUnavailableView("このタグのノートはありません", systemImage: "number")
        } else if isSyncing {
            ContentUnavailableView {
                Label("取り込み中…", systemImage: "arrow.down.circle")
            } description: {
                Text("新しいノートから順に表示されます。")
            }
        } else if let message = model.syncErrorMessage {
            ContentUnavailableView("同期できませんでした", systemImage: "exclamationmark.triangle", description: Text(message))
        } else {
            ContentUnavailableView("ノートがありません", systemImage: "square.grid.2x2")
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button {
                isShowingSwitcher = true
            } label: {
                HStack(spacing: 4) {
                    Text(model.currentDatabase?.title ?? "")
                        .font(.system(size: 22, weight: .bold))
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 14, weight: .bold))
                }
                .foregroundStyle(Palette.text)
            }
            .accessibilityLabel("データベースを切り替え：\(model.currentDatabase?.title ?? "")")
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                isShowingSearch = true
            } label: {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Palette.text)
            }
            .accessibilityLabel("検索")
        }
        ToolbarItem(placement: .topBarTrailing) {
            // 設定の入口はここ1か所（issue #63）
            Menu {
                if let database = model.currentDatabase { listMenu(database) }
                Button {
                    isShowingDatabaseSettings = true
                } label: {
                    Label("このデータベースの設定", systemImage: "square.stack")
                }
                Button {
                    isShowingAppSettings = true
                } label: {
                    Label("アプリの設定", systemImage: "gearshape")
                }
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .foregroundStyle(Palette.text)
            }
            .accessibilityLabel("並び順・表示・設定")
        }
    }

    /// いま見ているDBの一覧の見せ方（issue #39・#43）。
    @ViewBuilder
    private func listMenu(_ database: RegisteredDatabase) -> some View {
        Section {
            Picker(selection: Binding(
                get: { database.noteOrder },
                set: { order in
                    try? model.setNoteOrder(order, for: database.dataSourceID)
                    // 選んだだけでは並びが変わらないので、そのまま並べる画面を開く
                    if order == .manual { isShowingReorder = true }
                }
            )) {
                ForEach(NoteOrder.allCases) { Text($0.label).tag($0) }
            } label: {
                Label("並び順", systemImage: "arrow.up.arrow.down")
            }
            .pickerStyle(.menu)

            if database.noteOrder == .manual {
                Button {
                    isShowingReorder = true
                } label: {
                    Label("カードを並べる", systemImage: "line.3.horizontal")
                }
            }

            Picker(selection: Binding(
                get: { database.cardLayout },
                set: { try? model.setCardLayout($0, for: database.dataSourceID) }
            )) {
                ForEach(CardLayout.allCases) { Label($0.label, systemImage: $0.systemImage).tag($0) }
            } label: {
                Label("カードの表示", systemImage: database.cardLayout.systemImage)
            }
            .pickerStyle(.menu)
        }
    }
}

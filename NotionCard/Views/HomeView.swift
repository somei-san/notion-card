import NoteStore
import NotionKit
import SwiftUI

/// 一覧の上に重ねる画面
enum HomeScreen: Hashable {
    case search
    case note(NoteSummary)
    /// 一覧の＋で作ったノート（docs/editing.md 2.1）
    case newNote(NoteSummary)
}

/// S1 カード一覧（仕様4.1・4.2）。端末に保存した内容を表示し、同期は裏で行う。
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var network = NetworkMonitor()
    @State private var isShowingSwitcher = false
    @State private var isShowingSettings = false
    /// 画面の幅。DB名をどこまで伸ばせるかを決めるのに使う
    @State private var screenWidth: CGFloat = 0
    /// 重ねている画面（下から順）
    @State private var path: [HomeScreen] = []
    /// 閉じた同期の知らせ（issue #25）。中身が変わったらまた出す。
    @State private var dismissedNotices: Set<String> = []
    @State private var isShowingReconnect = false
    @State private var isShowingTagList = false
    @State private var isShowingReorder = false
    /// 開いたノートのタグから戻ってきた回数。変わるたびに、一覧を先頭に戻す
    @State private var tagOpenings = 0
    /// 一覧の幅。列の数を決めるのに使う
    @State private var listWidth: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 絞り込みで残ったカードを、別の列へ移るときもすべらせる
    @Namespace private var cards

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if let database = model.currentDatabase {
                    content(database)
                }
            }
            .background(Palette.ground)
            .toolbar { toolbar }
            .toolbarBackground(Palette.ground, for: .navigationBar)
            .navigationBarTitleDisplayMode(.inline)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { screenWidth = $0 }
            .sheet(isPresented: $isShowingSettings) {
                if let database = model.currentDatabase {
                    SettingsSheet(dataSourceID: database.dataSourceID)
                }
            }
            .navigationDestination(for: HomeScreen.self) { screen in
                switch screen {
                case .search:
                    if let database = model.currentDatabase {
                        SearchView(dataSourceID: database.dataSourceID, tagPropertyID: tagPropertyID, path: $path)
                    }
                case let .note(note):
                    NoteDetailView(note: note, tagPropertyID: tagPropertyID, onOpenTag: showTag)
                case let .newNote(note):
                    NoteDetailView(note: note, tagPropertyID: tagPropertyID, onOpenTag: showTag, startsWriting: true)
                }
            }
            .sheet(isPresented: $isShowingSwitcher) {
                DatabaseSwitcherSheet()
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
                await model.openCurrentDatabase()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { model.startSync() }
            }
            .onChange(of: network.isOnline) { _, online in
                if online { model.startSync() }
            }
        }
        .modifier(TagCleanupPrompt())
        .modifier(SinkQuestionPrompt())
        .environment(network)
    }

    private var tagPropertyID: String? {
        if case let .property(id, _) = model.currentDatabase?.tagProperty { return id }
        return nil
    }

    /// 開いたノートのタグを押したとき：ノート（と検索）を閉じて、そのタグの一覧を先頭から出す（spec.md 4.2）。
    private func showTag(_ name: String) {
        if let database = model.currentDatabase, database.selectedTag != name {
            try? model.setSelectedTag(name, for: database.dataSourceID)
        }
        tagOpenings += 1
        // 検索の上のノートからは、path を空にしても画面が閉じない（iOS 26.2）。
        // UIKitで一覧まで戻すと、path も合わせて空になる
        if path.count > 1, let stack = UINavigationController.shownStack {
            stack.popToRootViewController(animated: true)
        } else {
            path = []
        }
    }

    @ViewBuilder
    private func content(_ database: RegisteredDatabase) -> some View {
        let selectedTag = tagPropertyID == nil ? nil : database.selectedTag
        let shown = NoteListLogic.filter(model.notes, propertyID: tagPropertyID, tag: selectedTag)
        let tags = TagLineup(
            NoteListLogic.sortedTags(
                NoteListLogic.tagOptions(snapshot: model.snapshot, propertyID: tagPropertyID, notes: model.notes),
                by: database.tagSort, recent: database.recentTags
            ),
            first: database.firstTag
        )
        let columns = NoteListLogic.columns(
            shown,
            count: NoteListLogic.columnCount(width: listWidth, layout: database.cardLayout),
            tagPropertyID: tagPropertyID,
            maxLines: database.cardLength.lineCount
        )

        ScrollViewReader { scroll in
            ScrollView {
                VStack(spacing: 0) {
                    let notice = syncNotice(database)
                    if let lastSynced = notice.quietLastSynced {
                        QuietSyncLine(lastSyncedAt: lastSynced, waitingShares: model.pendingShares.count)
                    }
                    if let issue = notice.issue {
                        SyncIssueCard(issue: issue) {
                            perform(issue)
                        } onDismiss: {
                            dismissedNotices.insert(issue.key)
                        }
                    }
                    if tagPropertyID != nil {
                        TagChipsBar(tags: tags, selected: selectedTag) { tag in
                            withAnimation(SwitchMotion.animation(reduceMotion: reduceMotion)) {
                                try? model.setSelectedTag(tag, for: database.dataSourceID)
                            }
                        } onShowAll: {
                            isShowingTagList = true
                        }
                        .padding(.bottom, 6)
                    }

                    if shown.isEmpty {
                        emptyState(database, filtered: selectedTag != nil)
                            .padding(.top, 80)
                    } else {
                        HStack(alignment: .top, spacing: 10) {
                            ForEach(columns.indices, id: \.self) { index in
                                column(columns[index], maxLines: database.cardLength.lineCount) { tag in
                                    guard tag != selectedTag else { return }
                                    withAnimation(SwitchMotion.animation(reduceMotion: reduceMotion)) {
                                        try? model.setSelectedTag(tag, for: database.dataSourceID)
                                        // 下の方のカードから来ても、選んだタグと先頭のカードが見えるようにする
                                        scroll.scrollTo(Self.topID, anchor: .top)
                                    }
                                }
                            }
                        }
                        // iPadの縦1列で、行が長くなりすぎないようにする
                        .frame(maxWidth: database.cardLayout == .stack ? 640 : .infinity)
                        .padding(.horizontal, 14)

                        Text("\(shown.count.formatted())件のノート")
                            .listFont(12)
                            .foregroundStyle(Palette.sub)
                            .padding(.vertical, 12)
                            // 無いと、件数が変わった文字だけが先に移り先へ出て、前の件数と離れて二重に見える
                            .geometryGroup()
                    }
                }
                .padding(.bottom, 88)
                .id(Self.topID)
            }
            .onChange(of: tagOpenings) { scroll.scrollTo(Self.topID, anchor: .top) }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { listWidth = $0 }
        .refreshable {
            await model.syncNow()
        }
        .sheet(isPresented: $isShowingTagList) {
            TagListSheet(
                tags: tags,
                counts: NoteListLogic.tagCounts(model.notes, propertyID: tagPropertyID),
                totalCount: model.notes.count,
                selected: selectedTag,
                notionOrder: NoteListLogic.tagOptions(
                    snapshot: model.snapshot, propertyID: tagPropertyID, notes: model.notes
                ),
                notionURL: database.notionURL
            ) { tag in
                try? model.setSelectedTag(tag, for: database.dataSourceID)
            } onChangeFirst: { option in
                try? model.setFirstTag(option, for: database.dataSourceID)
            } onEdit: { names, colors in
                guard let tagPropertyID else { return }
                Task { await model.setTagOrder(names, colors: colors, propertyID: tagPropertyID, for: database.dataSourceID) }
            }
        }
        .sheet(isPresented: $isShowingReorder) {
            NoteReorderView(initial: shown) { ids in
                try? model.setManualOrder(ids, for: database.dataSourceID)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            newNoteButton(database, selectedTag: selectedTag)
        }
    }

    /// 一覧の中身のいちばん上へ送るための印
    private static let topID = "top"

    /// 同期の知らせ（issue #25）：できているときは何も出さず、できないときは最終同期を薄く、対応が要るときだけ説明する。
    private func syncNotice(_ database: RegisteredDatabase) -> SyncNotice {
        let mergedPages = model.notes.filter { model.mergedPageIDs.contains($0.id) }.count
        return SyncNotice.make(
            hasLoaded: model.hasLoadedNotes(dataSourceID: database.dataSourceID),
            isOnline: network.isOnline,
            syncFailed: model.syncErrorMessage != nil && !model.isDisconnected,
            isDisconnected: model.isDisconnected,
            lastSyncedAt: model.syncStatuses[database.dataSourceID]?.lastSyncedAt,
            sendFailureReason: model.editFailure ?? model.shareFailure,
            failedSendPages: model.failedEditPageCount + model.failedShareCount,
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
            if let note = model.notes.first(where: { model.mergedPageIDs.contains($0.id) }) { path = [.note(note)] }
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
                if let note = await model.createNote(tag: tag) { path.append(.newNote(note)) }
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

    private func column(_ notes: [NoteSummary], maxLines: Int, onSelectTag: @escaping (String) -> Void) -> some View {
        let showsUnsent = model.showsUnsent(isOnline: network.isOnline)
        return LazyVStack(spacing: 10) {
            ForEach(notes) { note in
                Button {
                    path = [.note(note)]
                } label: {
                    NoteCardView(note: note, tagPropertyID: tagPropertyID,
                        maxLines: maxLines, openToDosFirst: model.settings.groupCheckedToDos,
                        isUnsent: showsUnsent && model.unsentPageIDs.contains(note.id),
                        isMerged: model.mergedPageIDs.contains(note.id))
                }
                .buttonStyle(.plain)
                .onCardTagTap(onSelectTag)
                .matchedGeometryEffect(id: note.id, in: cards, properties: .position)
                .contextMenu {
                    if model.currentDatabase?.noteSort == .manual {
                        Button {
                            isShowingReorder = true
                        } label: {
                            Label("カードを並べる", systemImage: "line.3.horizontal")
                        }
                    }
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
        if !model.hasLoadedNotes(dataSourceID: database.dataSourceID) {
            // 端末から読み終わるまでは、ノートが無いとは言わない
            Color.clear
        } else if filtered {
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

    /// 左上のデータベース名。押すと切り替えの一覧が出る（仕様4.3）。
    private var databaseTitle: ToolbarItem<Void, some View> {
        ToolbarItem(placement: .topBarLeading) {
            Button {
                isShowingSwitcher = true
            } label: {
                HStack(spacing: 6) {
                    Text(model.currentDatabase?.title ?? "")
                        .font(.system(size: 17, weight: .bold))
                        .lineLimit(1)
                        // 長い名前が右のボタンまではみ出さないように省略する（issue #41）
                        .limitedWidth(max(120, screenWidth - 210))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Palette.faint)
                }
                .foregroundStyle(Palette.text)
                // 文字は小さくても、押せる高さは残す
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("データベースを切り替え：\(model.currentDatabase?.title ?? "")")
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        // iOS 26がボタンに付ける白い枠を消して、文字だけにする（issue #141）
        #if compiler(>=6.2)
        if #available(iOS 26, *) {
            databaseTitle.sharedBackgroundVisibility(.hidden)
        } else {
            databaseTitle
        }
        #else
        databaseTitle
        #endif
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                path = [.search]
            } label: {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Palette.text)
            }
            .accessibilityLabel("検索")
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                isShowingSettings = true
            } label: {
                Image(systemName: "gearshape")
                    .foregroundStyle(Palette.text)
            }
            .accessibilityLabel("設定")
        }
    }
}

private extension UINavigationController {
    /// いま画面を重ねているナビゲーション
    static var shownStack: UINavigationController? {
        func find(in controller: UIViewController) -> UINavigationController? {
            if let stack = controller as? UINavigationController, stack.viewControllers.count > 1 { return stack }
            return controller.children.lazy.compactMap(find).first
        }
        return UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .compactMap(\.rootViewController)
            .lazy.compactMap(find).first
    }
}

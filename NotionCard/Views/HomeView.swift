import SwiftUI

/// S1 カード一覧。M2では枠と同期だけ（カードはM3）。
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var isShowingSwitcher = false
    @State private var isShowingDatabaseSettings = false

    var body: some View {
        NavigationStack {
            Group {
                if let database = model.currentDatabase {
                    ContentUnavailableView {
                        Label(database.title, systemImage: "square.grid.2x2")
                    } description: {
                        Text(tagDescription(database.tagProperty))
                        Text(storedDescription(database.dataSourceID))
                    }
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        isShowingSwitcher = true
                    } label: {
                        HStack(spacing: 4) {
                            Text(model.currentDatabase?.title ?? "")
                                .font(.headline)
                            Image(systemName: "chevron.down")
                                .font(.caption.bold())
                        }
                        .foregroundStyle(.primary)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        isShowingDatabaseSettings = true
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                    }
                    .accessibilityLabel("このデータベースの設定")
                }
            }
            .navigationDestination(isPresented: $isShowingDatabaseSettings) {
                if let database = model.currentDatabase {
                    DatabaseSettingsView(dataSourceID: database.dataSourceID)
                }
            }
            .sheet(isPresented: $isShowingSwitcher) {
                DatabaseSwitcherSheet()
            }
            .refreshable {
                await model.syncNow()
            }
            // 開いたとき・DBを切り替えたときに裏で同期（保存済みの内容はそのまま見せる）
            .task(id: model.currentDatabase?.dataSourceID) {
                if let id = model.currentDatabase?.dataSourceID {
                    await model.refreshSyncStatus(dataSourceID: id)
                }
                model.startSync()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { model.startSync() }
            }
        }
    }

    private func storedDescription(_ dataSourceID: String) -> String {
        let status = model.syncStatuses[dataSourceID] ?? .empty
        let syncing = model.syncingDataSourceID == dataSourceID ? "（同期中）" : ""
        return "\(status.storedCount.formatted()) / \(status.totalCount.formatted())件を保存済み\(syncing)"
    }

    private func tagDescription(_ tagProperty: TagProperty) -> String {
        switch tagProperty {
        case let .property(_, name): return "「\(name)」で絞り込みます。カードの一覧はこれから作ります。"
        case .unused: return "タグで絞り込みません。カードの一覧はこれから作ります。"
        case .notChosen: return "絞り込みに使う項目を、右上の設定で選んでください。"
        }
    }
}

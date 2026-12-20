import SwiftUI

/// S1 カード一覧。M1では枠だけ（カードはM3、同期はM2）。
struct HomeView: View {
    @Environment(AppModel.self) private var model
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
        }
    }

    private func tagDescription(_ tagProperty: TagProperty) -> String {
        switch tagProperty {
        case let .property(_, name): return "「\(name)」で絞り込みます。カードの一覧はこれから作ります。"
        case .unused: return "タグで絞り込みません。カードの一覧はこれから作ります。"
        case .notChosen: return "絞り込みに使う項目を、右上の設定で選んでください。"
        }
    }
}

import NoteStore
import SwiftUI

/// S2 DB切り替えシート（仕様4.3）。選ぶとそのDBの一覧に切り替わる。いちばん下に「データベースを追加」。
struct DatabaseSwitcherSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(model.settings.databases) { database in
                        Button {
                            try? model.selectDatabase(database.dataSourceID)
                            dismiss()
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(database.title)
                                        .font(.system(size: 17, weight: .medium))
                                        .foregroundStyle(.primary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                    Text(DatabaseSummary.meta(database, status: model.syncStatuses[database.dataSourceID]))
                                        .font(.system(size: 12))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if database.dataSourceID == model.currentDatabase?.dataSourceID {
                                    Image(systemName: "checkmark").foregroundStyle(.tint)
                                }
                            }
                        }
                    }
                }
                Section {
                    NavigationLink {
                        AddDatabaseView()
                    } label: {
                        Label("データベースを追加", systemImage: "plus")
                    }
                }
            }
            .navigationTitle("データベース")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("閉じる") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .task {
            for database in model.settings.databases {
                await model.refreshSyncStatus(dataSourceID: database.dataSourceID)
            }
        }
    }
}

/// DBの行の小さな説明（「94件・絞り込み：タグ」）。
enum DatabaseSummary {
    static func meta(_ database: RegisteredDatabase, status: SyncStatus?) -> String {
        let filter: String
        switch database.tagProperty {
        case let .property(_, name): filter = "絞り込み：\(name)"
        case .unused: filter = "絞り込みなし"
        case .notChosen: filter = "絞り込みの項目が未設定"
        }
        guard let status, status.lastSyncedAt != nil else { return filter }
        return "\(status.totalCount.formatted())件・\(filter)"
    }
}

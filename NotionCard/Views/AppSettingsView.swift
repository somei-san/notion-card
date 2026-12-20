import SwiftUI

/// S6 アプリの設定。M1では、DBの一覧・追加と接続の解除だけ。外観とFace IDロックはM7。
struct AppSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var isConfirmingDisconnect = false

    var body: some View {
        Form {
            Section("データベース") {
                ForEach(model.settings.databases) { database in
                    NavigationLink {
                        DatabaseSettingsView(dataSourceID: database.dataSourceID)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(database.title)
                            Text(DatabaseSummary.meta(database, status: model.syncStatuses[database.dataSourceID]))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                NavigationLink {
                    AddDatabaseView()
                } label: {
                    Label("データベースを追加", systemImage: "plus")
                }
            }

            Section {
                Text("タップすると、そのデータベースの設定（絞り込みに使う項目など）を開きます。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .listRowBackground(Color.clear)
            }

            Section {
                Button("接続を解除", role: .destructive) {
                    isConfirmingDisconnect = true
                }
            } footer: {
                Text("トークンと、この端末に保存した内容をすべて消します。Notionのデータは消えません。")
            }
        }
        .navigationTitle("アプリの設定")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
            "Notionとの接続を解除しますか？",
            isPresented: $isConfirmingDisconnect,
            titleVisibility: .visible
        ) {
            Button("接続を解除", role: .destructive) {
                Task { try? await model.disconnect() }
            }
        }
    }
}

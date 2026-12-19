import SwiftUI

/// S6 アプリの設定。M1では、DBの一覧・追加と接続の解除だけ。外観とFace IDロックはM7。
struct AppSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var isConfirmingDisconnect = false

    var body: some View {
        Form {
            Section("データベース") {
                ForEach(model.settings.databases) { database in
                    NavigationLink(database.title) {
                        DatabaseSettingsView(dataSourceID: database.dataSourceID)
                    }
                }
                NavigationLink {
                    AddDatabaseView()
                } label: {
                    Label("データベースを追加", systemImage: "plus")
                }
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

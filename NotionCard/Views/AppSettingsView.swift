import SwiftUI

/// S6 アプリの設定（仕様4.4）。DBの一覧・追加、外観、Face IDロック、接続の解除。
struct AppSettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppLock.self) private var lock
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

            Section("外観") {
                Picker("外観", selection: Binding(
                    get: { model.settings.appearance },
                    set: { try? model.setAppearance($0) }
                )) {
                    ForEach(Appearance.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
            }

            Section {
                Toggle("Face IDでロック", isOn: Binding(
                    get: { model.settings.lockEnabled },
                    set: { enabled in
                        try? model.setLockEnabled(enabled)
                        if !enabled { lock.disable() }
                    }
                ))
            } footer: {
                Text("オンにすると、アプリを離れたときに画面を隠し、戻るときにFace IDを求めます。")
            }

            Section {
                Toggle("チェック済みのToDoを下にまとめる", isOn: Binding(
                    get: { model.settings.groupCheckedToDos },
                    set: { try? model.setGroupCheckedToDos($0) }
                ))
            } footer: {
                Text("ToDoだけのページ（買い物リストなど）で、チェックした項目を下にまとめて折りたためるようにします。Notionの並びは変えません。")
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

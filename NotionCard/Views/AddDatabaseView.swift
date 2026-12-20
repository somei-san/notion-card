import NotionKit
import SwiftUI

/// S7 DBの追加。インテグレーションに共有されているDBから選ぶ。選んだら S9 へ。
struct AddDatabaseView: View {
    var isInitialSetup = false

    @Environment(AppModel.self) private var model
    @State private var dataSources: [DataSource] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var addingID: String?
    @State private var added: RegisteredDatabase?

    var body: some View {
        List {
            if let errorMessage {
                Section {
                    Label(errorMessage, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                    Button("もう一度読み込む") { Task { await load() } }
                }
            }

            Section {
                ForEach(dataSources, id: \.id) { dataSource in
                    Button {
                        add(dataSource)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(title(of: dataSource))
                                    .foregroundStyle(.primary)
                                Text(summary(of: dataSource))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if addingID == dataSource.id {
                                ProgressView()
                            } else if model.database(id: dataSource.id) != nil {
                                Text("追加済み")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .disabled(addingID != nil)
                }
            } footer: {
                if !isLoading && dataSources.isEmpty && errorMessage == nil {
                    Text("共有されているデータベースがありません。Notionで、データベースの「…」→「接続」から、このアプリのインテグレーションを追加してください。")
                }
            }
        }
        .overlay {
            if isLoading && dataSources.isEmpty {
                ProgressView()
            }
        }
        .navigationTitle("データベースを追加")
        .refreshable { await load() }
        .task { await load() }
        .navigationDestination(item: $added) { database in
            DatabaseSettingsView(dataSourceID: database.dataSourceID, isInitialSetup: isInitialSetup)
        }
    }

    private func title(of dataSource: DataSource) -> String {
        let title = dataSource.title.plainText
        return title.isEmpty ? "無題のデータベース" : title
    }

    private func summary(of dataSource: DataSource) -> String {
        let names = dataSource.multiSelectProperties.map(\.name)
        return names.isEmpty ? "マルチセレクトの項目なし" : "マルチセレクト：" + names.joined(separator: "、")
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            dataSources = try await model.searchDataSources(query: nil)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func add(_ dataSource: DataSource) {
        addingID = dataSource.id
        Task {
            defer { addingID = nil }
            do {
                added = try await model.addDatabase(dataSourceID: dataSource.id)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

extension RegisteredDatabase: Hashable {
    func hash(into hasher: inout Hasher) {
        hasher.combine(dataSourceID)
    }
}

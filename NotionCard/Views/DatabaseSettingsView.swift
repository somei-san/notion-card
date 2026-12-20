import NotionKit
import SwiftUI

/// S9 このデータベースの設定（仕様4.4・4.5）。
struct DatabaseSettingsView: View {
    let dataSourceID: String
    /// DBの追加の流れから来たとき。下に「完了」を出す。
    var isInitialSetup = false

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var dataSource: DataSource?
    @State private var errorMessage: String?
    @State private var isConfirmingRemove = false

    private var database: RegisteredDatabase? {
        model.database(id: dataSourceID)
    }

    var body: some View {
        Form {
            if let database {
                tagPropertySection(database)

                Section("同期") {
                    LabeledContent("最終同期", value: "まだ同期していません")
                }

                if let url = database.notionURL {
                    Section {
                        Link(destination: url) {
                            Label("Notionでこのデータベースを開く", systemImage: "arrow.up.right.square")
                        }
                    }
                }

                if isInitialSetup {
                    Section {
                        Button("完了") { model.finishSetup() }
                            .frame(maxWidth: .infinity)
                            .disabled(database.tagProperty == .notChosen)
                    } footer: {
                        if database.tagProperty == .notChosen {
                            Text("絞り込みに使う項目を選んでください。")
                        }
                    }
                } else {
                    Section {
                        Button("このデータベースをアプリから外す", role: .destructive) {
                            isConfirmingRemove = true
                        }
                    }
                }
            }
        }
        .navigationTitle(database?.title ?? "データベースの設定")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadSchema() }
        .confirmationDialog(
            "このデータベースをアプリから外しますか？",
            isPresented: $isConfirmingRemove,
            titleVisibility: .visible
        ) {
            Button("外す", role: .destructive) {
                try? model.removeDatabase(dataSourceID)
                dismiss()
            }
        } message: {
            Text("Notionのデータは消えません。端末に保存した内容だけ消えます。")
        }
    }

    @ViewBuilder
    private func tagPropertySection(_ database: RegisteredDatabase) -> some View {
        Section {
            if let dataSource {
                ForEach(dataSource.multiSelectProperties, id: \.id) { property in
                    choiceRow(
                        title: property.name,
                        caption: examples(of: property),
                        isSelected: isSameProperty(database.tagProperty, property)
                    ) {
                        select(.property(id: property.id, name: property.name))
                    }
                }
            } else if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
            } else {
                ProgressView()
            }
            choiceRow(
                title: "使わない（タグで絞り込まない）",
                caption: nil,
                isSelected: database.tagProperty == .unused
            ) {
                select(.unused)
            }
        } header: {
            Text("絞り込みに使う項目")
        } footer: {
            Text("マルチセレクトの項目から1つ選びます。選んだ項目の選択肢が、一覧の上のタグになります。")
        }
    }

    private func choiceRow(
        title: String,
        caption: String?,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack {
                Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(isSelected ? AnyShapeStyle(TintShapeStyle()) : AnyShapeStyle(HierarchicalShapeStyle.secondary))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(.primary)
                    if let caption {
                        Text(caption)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// 名前が変わっていてもIDが同じなら選択中とみなす。
    private func isSameProperty(_ tagProperty: TagProperty, _ property: PropertySchema) -> Bool {
        if case let .property(id, _) = tagProperty { return id == property.id }
        return false
    }

    private func examples(of property: PropertySchema) -> String {
        let options = property.multiSelect?.options ?? []
        guard !options.isEmpty else { return "選択肢なし" }
        let shown = options.prefix(4).map { "#\($0.name)" }.joined(separator: " ")
        return options.count > 4 ? shown + " ほか\(options.count - 4)件" : shown
    }

    private func select(_ tagProperty: TagProperty) {
        try? model.setTagProperty(tagProperty, for: dataSourceID)
    }

    private func loadSchema() async {
        do {
            dataSource = try await model.fetchDataSource(id: dataSourceID)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

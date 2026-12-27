import NoteStore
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
    @State private var isShowingReorder = false

    private var database: RegisteredDatabase? {
        model.database(id: dataSourceID)
    }

    var body: some View {
        Form {
            if let database {
                tagPropertySection(database)

                if !isInitialSetup {
                    listSection(database)
                }

                syncSection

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
        .task {
            await model.refreshSyncStatus(dataSourceID: dataSourceID)
            await loadSchema()
        }
        .sheet(isPresented: $isShowingReorder) {
            NoteReorderView(initial: model.notes) { ids in
                try? model.setManualOrder(ids, for: dataSourceID)
            }
        }
        .confirmationDialog(
            "このデータベースをアプリから外しますか？",
            isPresented: $isConfirmingRemove,
            titleVisibility: .visible
        ) {
            Button("外す", role: .destructive) {
                Task {
                    try? await model.removeDatabase(dataSourceID)
                    dismiss()
                }
            }
        } message: {
            Text("Notionのデータは消えません。端末に保存した内容だけ消えます。")
        }
    }

    /// 一覧の見せ方と並び順（issue #39・#43・#61）。
    private func listSection(_ database: RegisteredDatabase) -> some View {
        Section("一覧の表示") {
            Picker("カード", selection: Binding(
                get: { database.cardLayout },
                set: { try? model.setCardLayout($0, for: dataSourceID) }
            )) {
                ForEach(CardLayout.allCases) { Text($0.label).tag($0) }
            }
            Picker("本文の長さ", selection: Binding(
                get: { database.cardLength },
                set: { try? model.setCardLength($0, for: dataSourceID) }
            )) {
                ForEach(CardLength.allCases) { Text("\($0.label)（\($0.lineCount)行）").tag($0) }
            }
            Picker("ノートの並び順", selection: Binding(
                get: { database.noteSort },
                set: { try? model.setNoteSort($0, for: dataSourceID) }
            )) {
                ForEach(NoteSort.allCases) { Text($0.label).tag($0) }
            }
            // 並べられるのは、端末から読んである今のDBだけ
            if database.noteSort == .manual, dataSourceID == model.currentDatabase?.dataSourceID {
                Button {
                    isShowingReorder = true
                } label: {
                    Label("カードを並べる", systemImage: "line.3.horizontal")
                }
            }
            if case .property = database.tagProperty {
                Picker("タグの並び順", selection: Binding(
                    get: { database.tagSort },
                    set: { try? model.setTagSort($0, for: dataSourceID) }
                )) {
                    ForEach(TagSort.allCases) { Text($0.label).tag($0) }
                }
                let tags = firstTagOptions(database)
                Picker("最初に開くタグ", selection: Binding(
                    get: { database.firstTag?.find(in: tags)?.name },
                    set: { name in try? model.setFirstTag(tags.first { $0.name == name }, for: dataSourceID) }
                )) {
                    Text("決めない").tag(String?.none)
                    ForEach(tags, id: \.name) { Text("#\($0.name)").tag(Optional($0.name)) }
                }
            }
        }
    }

    /// 「最初に開くタグ」に選べるタグ。今のDBは端末に保存したもの、ほかのDBはNotionから取り直したものを使う。
    private func firstTagOptions(_ database: RegisteredDatabase) -> [SelectOption] {
        guard case let .property(id, _) = database.tagProperty else { return [] }
        var options = dataSource?.multiSelectProperties.first { $0.id == id }?.multiSelect?.options ?? []
        if dataSourceID == model.currentDatabase?.dataSourceID {
            options = NoteListLogic.tagOptions(snapshot: model.snapshot, propertyID: id, notes: model.notes)
        }
        // 圏外などで選択肢を読めないときも、決めてあるタグは出す
        if let first = database.firstTag, first.find(in: options) == nil {
            options.append(SelectOption(id: first.id, name: first.name, color: .default))
        }
        return options
    }

    /// 最終同期と件数（仕様4.8：取り込みの進み具合はここに出し、一覧には出さない）。
    private var syncSection: some View {
        let status = model.syncStatuses[dataSourceID] ?? .empty
        let isSyncing = model.syncingDataSourceID == dataSourceID
        return Section {
            LabeledContent("最終同期") {
                if let date = status.lastSyncedAt {
                    Text(date.formatted(date: .abbreviated, time: .shortened))
                } else {
                    Text("まだ同期していません")
                }
            }
            LabeledContent("保存済み") {
                Text("\(status.storedCount.formatted()) / \(status.totalCount.formatted())件")
                    .monospacedDigit()
            }
            if let message = model.syncErrorMessage, !isSyncing {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
            Button {
                model.startSync(dataSourceID: dataSourceID)
            } label: {
                HStack {
                    Text(isSyncing ? "同期中…" : "今すぐ同期")
                    if isSyncing {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(isSyncing)
        } header: {
            Text("同期")
        } footer: {
            if isSyncing && !status.isComplete && status.totalCount > 0 {
                Text("新しいノートから順に保存しています。保存したものからオフラインでも読めます。")
            }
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

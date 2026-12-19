import SwiftUI

/// S2 DB切り替えシート（いちばん下に「アプリの設定」）。複数DBの本格対応はM6。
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
                                Text(database.title).foregroundStyle(.primary)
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
                        AppSettingsView()
                    } label: {
                        Label("アプリの設定", systemImage: "gearshape")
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
    }
}

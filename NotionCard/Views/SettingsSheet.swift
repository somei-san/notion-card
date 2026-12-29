import SwiftUI

/// 設定（issue #63）。このデータベースの設定（S9）とアプリの設定（S6）を、上の切り替えで行き来する。
struct SettingsSheet: View {
    enum Scope: CaseIterable, Identifiable {
        case database, app

        var id: Self { self }

        var label: String {
            switch self {
            case .database: return "このデータベース"
            case .app: return "アプリ全体"
            }
        }
    }

    let dataSourceID: String

    @Environment(\.dismiss) private var dismiss
    @State private var scope = Scope.database

    var body: some View {
        NavigationStack {
            Group {
                switch scope {
                case .database: DatabaseSettingsView(dataSourceID: dataSourceID)
                case .app: AppSettingsView()
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                Picker("設定の範囲", selection: $scope) {
                    ForEach(Scope.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .background(Color(.systemGroupedBackground))
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    BarSymbolButton("閉じる", .close) { dismiss() }
                }
            }
        }
    }
}

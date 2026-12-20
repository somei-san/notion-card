import SwiftUI

/// 起動時の分かれ道（screens.md の遷移図）。Face IDロックはM7で足す。
struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        switch model.phase {
        case .needsToken:
            ConnectView()
        case .needsDatabase:
            NavigationStack {
                AddDatabaseView(isInitialSetup: true)
            }
        case .ready:
            HomeView()
        }
    }
}

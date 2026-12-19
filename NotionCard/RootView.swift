import NotionKit
import SwiftUI

/// M0では土台だけ。M1で初回の接続（S8）、M3でカード一覧（S1）に置き換える。
struct RootView: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "square.grid.2x2")
                .font(.system(size: 48))
                .foregroundStyle(.tint)
            Text("NotionCard")
                .font(.title2.bold())
            Text("Notion API \(NotionClient.defaultVersion)")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding()
    }
}

#Preview {
    RootView()
}

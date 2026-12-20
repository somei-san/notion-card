import NoteStore
import NotionKit
import SwiftUI

/// S5 検索（仕様4.10）。今のDBのタイトルと本文を、端末に保存した内容から探す（オフラインでも使える）。
struct SearchView: View {
    let dataSourceID: String
    let tagPropertyID: String?

    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var results: [SearchResult] = []
    @State private var searched = false

    var body: some View {
        List {
            ForEach(results) { result in
                NavigationLink(value: result.note) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(result.note.title.isEmpty ? "無題" : result.note.title)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Palette.text)
                        if let snippet = result.snippet {
                            Text(snippet)
                                .font(.system(size: 13))
                                .foregroundStyle(Palette.sub)
                                .lineLimit(2)
                        }
                        HStack(spacing: 6) {
                            let tags = tagPropertyID.map { result.note.tags(propertyID: $0) } ?? []
                            ForEach(tags.prefix(3), id: \.name) { SmallTagChip(option: $0) }
                            Text(NoteListLogic.dateLabel(result.note.lastEditedTime))
                                .font(.system(size: 11))
                                .foregroundStyle(Palette.sub)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .listStyle(.plain)
        .overlay {
            if searched && results.isEmpty && !query.isEmpty {
                ContentUnavailableView.search(text: query)
            }
        }
        .navigationTitle("検索")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "タイトルと本文を検索")
        .task(id: query) {
            // 打つたびに探す（少し待って、打ち終わってから）
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            results = await model.search(query, in: dataSourceID)
            searched = true
        }
        .navigationDestination(for: NoteSummary.self) { note in
            NoteDetailView(note: note, tagPropertyID: tagPropertyID)
        }
    }
}

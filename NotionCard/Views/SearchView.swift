import NoteStore
import NotionKit
import SwiftUI

/// S5 検索（仕様4.10、issue #42）。今のDBのタイトルと本文を、端末に保存した内容から探す（オフラインでも使える）。
///
/// 開いたらすぐ打てる。打つ前は、最近の検索とタグを並べて、打たずに選べるようにする。
struct SearchView: View {
    let dataSourceID: String
    let tagPropertyID: String?

    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var results: [SearchResult] = []
    /// `results` を探したときの文字。打っている途中に「見つかりません」を出さないために持つ。
    @State private var searchedQuery = ""
    /// 絞り込むタグ
    @State private var tag: SelectOption?
    @State private var isSearching = false
    @State private var didOpen = false

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 画面に出す結果。文字が無くタグだけのときは、そのタグのノート全部。
    private var shown: [SearchResult] {
        let base = trimmedQuery.isEmpty
            ? (tag == nil ? [] : model.notes.map { SearchResult(note: $0, snippet: nil) })
            : results
        guard let tag, let tagPropertyID else { return base }
        return base.filter { $0.note.tags(propertyID: tagPropertyID).contains { $0.name == tag.name } }
    }

    var body: some View {
        let shown = self.shown
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                if let tag { selectedTagChip(tag) }

                if trimmedQuery.isEmpty && tag == nil {
                    suggestions
                } else if !shown.isEmpty {
                    Text("\(shown.count.formatted())件")
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.sub)
                    ForEach(shown) { result in
                        NavigationLink(value: result.note) {
                            SearchResultCard(result: result, query: trimmedQuery, tagPropertyID: tagPropertyID)
                        }
                        .buttonStyle(.plain)
                        // 開いた検索だけを覚える（打ち間違いを残さない）
                        .simultaneousGesture(TapGesture().onEnded { remember() })
                    }
                } else if trimmedQuery.isEmpty || searchedQuery == query {
                    ContentUnavailableView(
                        "見つかりませんでした", systemImage: "magnifyingglass",
                        description: Text("ほかの言葉で試してください。空白で区切ると、すべての言葉を含むノートを探します。")
                    )
                    .padding(.top, 40)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .scrollDismissesKeyboard(.immediately)
        .background(Palette.ground)
        .navigationTitle("検索")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(
            text: $query, isPresented: $isSearching,
            placement: .navigationBarDrawer(displayMode: .always), prompt: "タイトルと本文を検索"
        )
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .onSubmit(of: .search) { remember() }
        .onAppear {
            // 結果を開いて戻ったときは、キーボードを出し直さない
            guard !didOpen else { return }
            didOpen = true
            isSearching = true
        }
        .task(id: SearchKey(query: query, notes: model.notes)) {
            // 打つたびに探す（少し待って、打ち終わってから）
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            let found = trimmedQuery.isEmpty ? [] : await model.search(query, in: dataSourceID)
            guard !Task.isCancelled else { return }
            results = found
            searchedQuery = query
        }
        .navigationDestination(for: NoteSummary.self) { note in
            NoteDetailView(note: note, tagPropertyID: tagPropertyID)
        }
    }

    /// 同期や編集でノートが変わったときも探し直す。
    private struct SearchKey: Equatable {
        var query: String
        var notes: [NoteSummary]
    }

    private func remember() {
        try? model.rememberSearch(trimmedQuery, for: dataSourceID)
    }

    // MARK: - 打つ前

    @ViewBuilder
    private var suggestions: some View {
        let recent = model.database(id: dataSourceID)?.recentSearches ?? []
        if !recent.isEmpty {
            HStack {
                heading("最近の検索")
                Spacer()
                Button("消す") { try? model.clearRecentSearches(for: dataSourceID) }
                    .font(.system(size: 14))
                    .accessibilityLabel("最近の検索をすべて消す")
            }
            VStack(spacing: 0) {
                ForEach(recent, id: \.self) { text in
                    Button {
                        query = text
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.system(size: 14))
                                .foregroundStyle(Palette.faint)
                            Text(text)
                                .font(.system(size: 16))
                                .foregroundStyle(Palette.text)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.bottom, 12)
        }

        let tags = NoteListLogic.tagOptions(snapshot: model.snapshot, propertyID: tagPropertyID, notes: model.notes)
        if !tags.isEmpty {
            heading("タグで絞り込む")
            FlowLayout(spacing: 8) {
                ForEach(tags, id: \.name) { option in
                    tagChip(option) { tag = option }
                }
            }
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Palette.sub)
            .accessibilityAddTraits(.isHeader)
    }

    private func tagChip(_ option: SelectOption, action: @escaping () -> Void) -> some View {
        let colors = TagColors.of(option.color)
        return Button(action: action) {
            Text("#\(option.name)")
                .font(.system(size: 14, weight: .medium))
                .lineLimit(1)
                .foregroundStyle(colors.foreground)
                .padding(.horizontal, 14)
                .frame(height: 36)
                .background(colors.background, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    /// 絞り込んでいるタグ。押すと外れる。
    private func selectedTagChip(_ option: SelectOption) -> some View {
        Button {
            tag = nil
        } label: {
            HStack(spacing: 6) {
                Text("#\(option.name)").lineLimit(1)
                Image(systemName: "xmark").font(.system(size: 11, weight: .bold))
            }
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(Palette.ground)
            .padding(.horizontal, 14)
            .frame(height: 36)
            .background(Palette.text, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("#\(option.name)の絞り込みを外す")
    }
}

/// 検索の結果の1枚。一覧のカードと同じ見た目で、見つかった言葉に色を付ける。
private struct SearchResultCard: View {
    let result: SearchResult
    let query: String
    let tagPropertyID: String?

    var body: some View {
        let note = result.note
        VStack(alignment: .leading, spacing: 6) {
            Text(highlighted(NoteListLogic.headline(note)))
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(Palette.text)
                .lineLimit(2)
            if let snippet = result.snippet {
                Text(highlighted(snippet))
                    .font(.system(size: 14))
                    .lineSpacing(3)
                    .foregroundStyle(Palette.sub)
                    .lineLimit(3)
            }
            let tags = tagPropertyID.map { note.tags(propertyID: $0) } ?? []
            if !tags.isEmpty {
                FlowLayout(spacing: 4) {
                    ForEach(tags, id: \.name) { SmallTagChip(option: $0) }
                }
            }
            Text(NoteListLogic.dateLabel(note.lastEditedTime))
                .font(.system(size: 11))
                .foregroundStyle(Palette.sub)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Palette.cardBorder))
        .contentShape(RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }

    private func highlighted(_ text: String) -> AttributedString {
        var result = AttributedString()
        var position = text.startIndex
        for range in SearchLogic.matches(in: text, query: query) {
            result += AttributedString(String(text[position..<range.lowerBound]))
            var match = AttributedString(String(text[range]))
            match.backgroundColor = Palette.searchMatch
            match.foregroundColor = Palette.text
            result += match
            position = range.upperBound
        }
        return result + AttributedString(String(text[position...]))
    }
}

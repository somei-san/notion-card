import NoteStore
import NotionKit
import SwiftUI

/// S5 検索（仕様4.10）。今のDBのタイトルと本文を、端末に保存した内容から探す（オフラインでも使える）。
struct SearchView: View {
    let dataSourceID: String
    let tagPropertyID: String?
    @Binding var shown: Bool
    @State private var onScreen = false

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [SearchResult] = []
    /// `results` を探したときの言葉
    @State private var searchedQuery = ""
    /// 開いたらすぐ打てるように、はじめから欄を選んでおく
    @State private var isFieldActive = true
    @State private var openedNote: NoteSummary?

    var body: some View {
        List {
            if query.isEmpty {
                recentSearches
            }
            let near = results.filter(\.isNear)
            section("\((results.count - near.count).formatted())件", results.filter { !$0.isNear })
            section("近い言葉で見つかったノート \(near.count.formatted())件", near)
        }
        .listStyle(.plain)
        .overlay {
            if results.isEmpty && !query.isEmpty && searchedQuery == query {
                ContentUnavailableView.search(text: query)
            }
        }
        .navigationTitle("検索")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, isPresented: $isFieldActive, placement: .navigationBarDrawer(displayMode: .always), prompt: "タイトルと本文を検索")
        .overlay(alignment: .leading) {
            // 欄を選んでいる間は、上のバーと一緒に標準の「端からなぞって戻る」も無くなるので、代わりに受ける
            if isFieldActive {
                Color.clear
                    .frame(width: 20)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 10).onEnded { drag in
                        let move = drag.translation
                        if move.width > 60, move.width > abs(move.height) * 2 { dismiss() }
                    })
                    .accessibilityHidden(true)
            }
        }
        .onChange(of: isFieldActive) { _, isActive in
            // 欄の右の×（iOS 18までは「キャンセル」）で、そのまま一覧に戻る。結果を開いたときは戻さない
            note("active=\(isActive) opened=\(openedNote != nil)")
            guard !isActive, openedNote == nil else { return }
            Task { @MainActor in
                if ProcessInfo.processInfo.environment["CLOSE_MODE"] == "delay" {
                    try? await Task.sleep(for: .milliseconds(500))
                    dismiss()
                    try? await Task.sleep(for: .milliseconds(1500))
                    note("delay onScreen=\(onScreen) shown=\(shown)")
                    return
                }
                dismiss()
                note("dismiss1 shown=\(shown)")
                try? await Task.sleep(for: .milliseconds(1500))
                note("after1 onScreen=\(onScreen) shown=\(shown)")
                guard onScreen else { return }
                dismiss()
                try? await Task.sleep(for: .milliseconds(1500))
                note("after2 onScreen=\(onScreen) shown=\(shown)")
                guard onScreen else { return }
                shown = true
                try? await Task.sleep(for: .milliseconds(300))
                shown = false
                try? await Task.sleep(for: .milliseconds(1500))
                note("after3 onScreen=\(onScreen) shown=\(shown)")
            }
        }
        .onAppear { onScreen = true; note("appear") }
        .onDisappear { onScreen = false; note("disappear") }
        .onChange(of: shown) { _, value in note("shown=\(value)")
        }
        .task { await model.prepareSearch(in: dataSourceID) }
        .task(id: query) {
            // 打つたびに探す（少し待って、打ち終わってから）
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            let found = await model.search(query, in: dataSourceID)
            guard !Task.isCancelled else { return }
            results = found
            searchedQuery = query
        }
        .navigationDestination(item: $openedNote) { note in
            NoteDetailView(note: note, tagPropertyID: tagPropertyID)
        }
    }

    private func note(_ text: String) {
        guard let folder = ProcessInfo.processInfo.environment["UITEST_DIRECTORY"] else { return }
        let url = URL(fileURLWithPath: folder).appendingPathComponent("close.log")
        let old = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        try? (old + "\(Date().timeIntervalSince1970) \(text)\n").write(to: url, atomically: true, encoding: .utf8)
    }

    /// 見つかったノート。1件も無ければ見出しも出さない。
    @ViewBuilder
    private func section(_ title: String, _ results: [SearchResult]) -> some View {
        if !results.isEmpty {
            Text(title)
                .listFont(12)
                .foregroundStyle(Palette.sub)
                .listRowSeparator(.hidden)
        }
        ForEach(results) { result in
            Button {
                model.rememberSearch(searchedQuery)
                openedNote = result.note
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(result.note.title.isEmpty
                        ? AttributedString("無題")
                        : SearchHighlight.attributed(result.note.title, hits: result.titleHits))
                        .listFont(16, weight: .semibold)
                        .foregroundStyle(Palette.text)
                    if let snippet = result.snippet {
                        Text(SearchHighlight.attributed(snippet, hits: result.snippetHits))
                            .listFont(13)
                            .foregroundStyle(Palette.sub)
                            .lineLimit(2)
                    }
                    HStack(spacing: 6) {
                        let tags = tagPropertyID.map { result.note.tags(propertyID: $0) } ?? []
                        ForEach(tags.prefix(3), id: \.name) { SmallTagChip(option: $0) }
                        Text(NoteListLogic.dateLabel(result.note.lastEditedTime))
                            .listFont(11)
                            .foregroundStyle(Palette.sub)
                    }
                }
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    /// 何も打っていないときは、最近の検索を出す（issue #42）。
    @ViewBuilder
    private var recentSearches: some View {
        let recent = model.settings.recentSearches
        if !recent.isEmpty {
            HStack {
                Text("最近の検索")
                    .listFont(13, weight: .semibold)
                    .foregroundStyle(Palette.sub)
                Spacer()
                Button("消す") { model.clearRecentSearches() }
                    .listFont(13)
                    .buttonStyle(.borderless)
                    .accessibilityLabel("最近の検索を消す")
            }
            .listRowSeparator(.hidden)
            ForEach(recent, id: \.self) { text in
                Button {
                    query = text
                } label: {
                    Label(text, systemImage: "clock")
                        .listFont(16)
                        .foregroundStyle(Palette.text)
                        .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

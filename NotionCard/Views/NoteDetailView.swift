import NoteStore
import NotionKit
import SwiftUI

/// S3 全文。M3では仮の表示（タイトル・タグ・本文の冒頭・Notionで開く）。ブロックごとの表示はM4。
struct NoteDetailView: View {
    let note: NoteSummary
    let tagPropertyID: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                let tags = tagPropertyID.map { note.tags(propertyID: $0) } ?? []
                if !tags.isEmpty {
                    FlowLayout(spacing: 6) {
                        ForEach(tags, id: \.name) { SmallTagChip(option: $0) }
                    }
                }
                Text(note.title)
                    .font(.system(size: 24, weight: .bold))
                    .padding(.top, 14)
                Text("最終更新 \(note.lastEditedTime.formatted(date: .abbreviated, time: .shortened))")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.sub)
                    .padding(.top, 4)
                    .padding(.bottom, 16)
                ForEach(Array(note.preview.enumerated()), id: \.offset) { _, line in
                    switch line {
                    case let .text(text):
                        Text(text).font(.system(size: 16)).lineSpacing(6)
                    case let .toDo(text, checked):
                        Label(text, systemImage: checked ? "checkmark.square.fill" : "square")
                            .font(.system(size: 16))
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.vertical, 8)
        }
        .background(Palette.card)
        .toolbar {
            if let url = note.url {
                ToolbarItem(placement: .topBarTrailing) {
                    Link(destination: url) {
                        Label("Notionで開く", systemImage: "arrow.up.right.square")
                            .labelStyle(.titleAndIcon)
                    }
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }
}

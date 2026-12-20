import NoteStore
import NotionKit
import SwiftUI

/// S3 全文（仕様4.6）。端末に保存したブロックを表示する。右上に常に「Notionで開く」。
struct NoteDetailView: View {
    let note: NoteSummary
    let tagPropertyID: String?

    @Environment(AppModel.self) private var model
    @State private var blocks: [StoredBlock]?

    /// 同期で更新されていれば新しい方。
    private var current: NoteSummary {
        model.note(id: note.id) ?? note
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                if let blocks {
                    if blocks.isEmpty {
                        emptyBody
                    } else {
                        BlockListView(blocks: blocks, pageURL: current.url)
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.top, 8)
            .padding(.bottom, 40)
        }
        .background(Palette.page)
        .foregroundStyle(Palette.text)
        .toolbar {
            if let url = current.url {
                ToolbarItem(placement: .topBarTrailing) {
                    Link(destination: url) {
                        Label("Notionで開く", systemImage: "arrow.up.right.square")
                            .labelStyle(.titleAndIcon)
                            .font(.system(size: 14, weight: .medium))
                    }
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        // 開いたとき、同期で本文が変わったときに読み直す
        .task(id: current.lastEditedTime) {
            blocks = await model.blocks(pageID: note.id)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            let tags = tagPropertyID.map { current.tags(propertyID: $0) } ?? []
            if !tags.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(tags, id: \.name) { SmallTagChip(option: $0) }
                }
            }
            Text(current.title.isEmpty ? "無題" : current.title)
                .font(.system(size: 24, weight: .bold))
                .lineSpacing(4)
                .padding(.top, 14)
                .textSelection(.enabled)
            Text("最終更新 \(current.lastEditedTime.formatted(date: .abbreviated, time: .shortened))")
                .font(.system(size: 12))
                .foregroundStyle(Palette.sub)
                .padding(.top, 4)
                .padding(.bottom, 16)
        }
    }

    @ViewBuilder
    private var emptyBody: some View {
        if current.isBodyStored {
            Text("本文はありません")
                .font(.system(size: 15))
                .foregroundStyle(Palette.sub)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Label("本文を保存しています。少し待つと読めるようになります。", systemImage: "arrow.down.circle")
                    .font(.system(size: 14))
                    .foregroundStyle(Palette.sub)
                if let url = current.url {
                    Link("Notionで開く", destination: url)
                        .font(.system(size: 14, weight: .medium))
                }
            }
        }
    }
}

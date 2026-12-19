import NoteStore
import NotionKit
import SwiftUI

/// S3 全文（仕様4.6）。端末に保存したブロックを表示する。右上に常に「Notionで開く」。
struct NoteDetailView: View {
    let note: NoteSummary
    let tagPropertyID: String?

    @Environment(AppModel.self) private var model
    @State private var blocks: [StoredBlock]?
    @State private var pendingIDs: Set<String> = []
    @State private var notice: String?

    /// 同期で更新されていれば新しい方。
    private var current: NoteSummary {
        model.note(id: note.id) ?? note
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                if let notice {
                    Label(notice, systemImage: "arrow.triangle.2.circlepath")
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.sub)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Palette.banner, in: RoundedRectangle(cornerRadius: 10))
                        .padding(.bottom, 14)
                }
                if let blocks {
                    if blocks.isEmpty {
                        emptyBody
                    } else {
                        progress(blocks)
                        BlockListView(blocks: blocks, context: BlockContext(
                            pageID: note.id,
                            pageURL: current.url,
                            pendingIDs: pendingIDs,
                            onToggle: { blockID, checked in toggle(blockID, checked) },
                            loadImage: { [model, pageID = note.id] block in
                                try await model.imageFile(pageID: pageID, block: block)
                            }
                        ))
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
        // 開いたとき、同期で本文が変わったとき、送信が済んだときに読み直す
        .task(id: ReloadKey(edited: current.lastEditedTime, revision: model.pendingRevision)) {
            await reload()
            if let message = await model.notice(pageID: note.id) {
                notice = message
                await model.clearNotice(pageID: note.id)
            }
        }
    }

    private struct ReloadKey: Equatable {
        let edited: Date
        let revision: Int
    }

    private func reload() async {
        blocks = await model.blocks(pageID: note.id)
        pendingIDs = await model.pendingBlockIDs(pageID: note.id)
    }

    private func toggle(_ blockID: String, _ checked: Bool) {
        Task {
            await model.toggleToDo(pageID: note.id, blockID: blockID, checked: checked)
            await reload()
        }
    }

    /// 「3 / 7 完了」（仕様4.7）。ToDoが無ければ出さない。
    @ViewBuilder
    private func progress(_ blocks: [StoredBlock]) -> some View {
        let count = ToDoProgress.count(blocks)
        if count.total > 0 {
            VStack(alignment: .leading, spacing: 6) {
                Text("\(count.done) / \(count.total) 完了")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Palette.sub)
                    .monospacedDigit()
                ProgressView(value: Double(count.done), total: Double(count.total))
                    .tint(Palette.text)
            }
            .padding(.bottom, 14)
            .accessibilityElement(children: .combine)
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

import NoteStore
import SwiftUI
import UIKit

/// Notionの内容に合わせる前の、自分の文章の一覧（docs/editing.md 3.3）。
/// 各行に「コピー」と「本文の末尾に足す」。足すのは新しい段落としてだけで、Notion側の内容は書き換えない。
struct KeptEditsSheet: View {
    let edits: [KeptEdit]
    var onAppend: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var copiedID: Int?
    @State private var appendedIDs: Set<Int> = []

    var body: some View {
        NavigationStack {
            List(edits) { edit in
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(edit.label)・\(edit.createdAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.sub)
                    Text(edit.mine.isEmpty ? "（空）" : edit.mine)
                        .font(.system(size: 16))
                        .foregroundStyle(Palette.text)
                        .textSelection(.enabled)
                    if !edit.notion.isEmpty {
                        Text("Notionの内容：\(edit.notion)")
                            .font(.system(size: 13))
                            .foregroundStyle(Palette.faint)
                            .lineLimit(3)
                    }
                    if !edit.mine.isEmpty {
                        HStack(spacing: 10) {
                            Button {
                                UIPasteboard.general.string = edit.mine
                                copiedID = edit.id
                            } label: {
                                Label(copiedID == edit.id ? "コピーしました" : "コピー", systemImage: "doc.on.doc")
                            }
                            Button {
                                onAppend(edit.mine)
                                appendedIDs.insert(edit.id)
                            } label: {
                                Label(appendedIDs.contains(edit.id) ? "足しました" : "本文の末尾に足す",
                                      systemImage: "text.append")
                            }
                            .disabled(appendedIDs.contains(edit.id))
                        }
                        .buttonStyle(.bordered)
                        .font(.system(size: 14, weight: .medium))
                        .tint(Palette.text)
                    }
                }
                .padding(.vertical, 6)
            }
            .listStyle(.plain)
            .navigationTitle("合わせる前の自分の文章")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    BarSymbolButton("閉じる", .close) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

import NoteStore
import SwiftUI

/// カードを自分で並べる画面（仕様4.1、issue #39）。行をつかんで動かす。動かすたびに端末に残す。
///
/// 一覧のカードは高さの違う2列なので、そこで直接動かすと行き先が分かりにくい。1列の行にして並べる。
struct NoteReorderView: View {
    /// 今の並びのノート（タグで絞り込んでいれば、その分だけ）
    let initial: [NoteSummary]
    let onChange: ([String]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var notes: [NoteSummary] = []

    var body: some View {
        NavigationStack {
            ReorderList(
                items: $notes,
                rowHeight: 60,
                label: { "\(NoteListLogic.headline($0))、\(NoteListLogic.dateLabel($0.lastEditedTime))" },
                onChange: { onChange($0.map(\.id)) },
                row: { note in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(NoteListLogic.headline(note))
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(Palette.text)
                            .lineLimit(1)
                        Text(NoteListLogic.dateLabel(note.lastEditedTime))
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.sub)
                    }
                },
                footer: { EmptyView() }
            )
            .navigationTitle("カードを並べる")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    BarSymbolButton("閉じる", .close) { dismiss() }
                }
            }
        }
        .onAppear {
            if notes.isEmpty { notes = initial }
        }
    }
}

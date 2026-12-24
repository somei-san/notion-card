import NoteStore
import SwiftUI

/// カードを自分で並べる画面（仕様4.1、issue #39）。右の持ち手をつまんで動かす。動かすたびに端末に残す。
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
            List {
                ForEach(notes) { note in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(NoteListLogic.headline(note))
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(Palette.text)
                            .lineLimit(1)
                        Text(NoteListLogic.dateLabel(note.lastEditedTime))
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.sub)
                    }
                    .frame(minHeight: 40)
                }
                .onMove { source, destination in
                    notes.move(fromOffsets: source, toOffset: destination)
                    onChange(notes.map(\.id))
                }
            }
            .listStyle(.plain)
            .environment(\.editMode, .constant(.active))
            .navigationTitle("カードを並べる")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("閉じる") { dismiss() }
                }
            }
        }
        .onAppear {
            if notes.isEmpty { notes = initial }
        }
    }
}

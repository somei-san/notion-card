import NoteStore
import SwiftUI

/// 一覧の左上の、データベース名の前に出すアイコン（仕様4.3）。Notionで付けた絵文字を出し、絵文字でなければノートの印にする。
struct DatabaseIcon: View {
    /// 端末に保存したデータベースの情報。読み終わるまで nil
    let snapshot: DataSourceSnapshot?

    var body: some View {
        Group {
            if let emoji = snapshot?.emoji {
                Text(emoji).font(.system(size: 15))
            } else {
                // 読み終わるまでは、別の印が一瞬見えないように空けておく
                Image(systemName: "note.text")
                    .font(.system(size: 13, weight: .medium))
                    .opacity(snapshot == nil ? 0 : 1)
            }
        }
        .frame(width: 24, height: 24)
        .background(Palette.banner, in: RoundedRectangle(cornerRadius: 6))
    }
}

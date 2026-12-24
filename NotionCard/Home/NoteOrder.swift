import Foundation
import NoteStore

/// カードを並べる順（仕様4.1、issue #39）。DBごとに選ぶ。
enum NoteOrder: String, Codable, CaseIterable, Identifiable {
    case edited
    case createdNewest
    case createdOldest
    case title
    /// 自分で並べた順。Notionには並びを書く場所が無いので、端末にだけ持つ。
    case manual

    var id: String { rawValue }

    var label: String {
        switch self {
        case .edited: return "編集が新しい順"
        case .createdNewest: return "作成が新しい順"
        case .createdOldest: return "作成が古い順"
        case .title: return "タイトル順"
        case .manual: return "自分で並べた順"
        }
    }

    /// カードに出す日付。作成日で並べているときは作成日にして、並びと合わせる。
    func date(of note: NoteSummary) -> Date {
        switch self {
        case .createdNewest, .createdOldest: return note.createdTime
        case .edited, .title, .manual: return note.lastEditedTime
        }
    }

    /// `notes` は編集が新しい順で渡す。同じ順位のものはその順のまま。
    func sorted(_ notes: [NoteSummary], manualOrder: [String]) -> [NoteSummary] {
        switch self {
        case .edited:
            return notes
        case .createdNewest:
            return stable(notes) { $0.createdTime > $1.createdTime }
        case .createdOldest:
            return stable(notes) { $0.createdTime < $1.createdTime }
        case .title:
            // タイトルの無いノートは後ろにまとめる
            return stable(notes) { a, b in
                if a.title.isEmpty || b.title.isEmpty { return !a.title.isEmpty && b.title.isEmpty }
                return a.title.localizedStandardCompare(b.title) == .orderedAscending
            }
        case .manual:
            // まだ並べていないノート（新しく作ったもの）は、見落とさないように先頭へ
            let rank = Dictionary(manualOrder.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: min)
            return stable(notes) { (rank[$0.id] ?? -1) < (rank[$1.id] ?? -1) }
        }
    }

    private func stable(
        _ notes: [NoteSummary], by isBefore: (NoteSummary, NoteSummary) -> Bool
    ) -> [NoteSummary] {
        notes.enumerated().sorted { a, b in
            if isBefore(a.element, b.element) { return true }
            if isBefore(b.element, a.element) { return false }
            return a.offset < b.offset
        }.map(\.element)
    }

    /// 一部のノート（タグで絞り込んだ分）だけを並べ替えた結果を、全体の順に戻す。
    /// 並べ替えたノートが元々あった場所に、新しい順で入れ直す。ほかのノートは動かない。
    static func merging(_ reordered: [String], into all: [String]) -> [String] {
        let moved = Set(reordered)
        var next = reordered.makeIterator()
        let merged = all.map { moved.contains($0) ? next.next() ?? $0 : $0 }
        return merged + Array(next)
    }
}

/// カードの見せ方（仕様4.1、issue #43）。DBごとに選ぶ。
enum CardLayout: String, Codable, CaseIterable, Identifiable {
    case grid
    case single

    var id: String { rawValue }

    var label: String {
        switch self {
        case .grid: return "2列"
        case .single: return "1列"
        }
    }

    var systemImage: String {
        switch self {
        case .grid: return "square.grid.2x2"
        case .single: return "rectangle.grid.1x2"
        }
    }

    var columnCount: Int { self == .grid ? 2 : 1 }
}

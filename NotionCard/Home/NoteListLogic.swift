import Foundation
import NoteStore
import NotionKit

/// 一覧の絞り込みと並べ方。画面から切り離してテストする。
enum NoteListLogic {
    /// タグで絞り込む（仕様4.2）。複数タグのノートは、どのタグでも出る。
    static func filter(_ notes: [NoteSummary], propertyID: String?, tag: String?) -> [NoteSummary] {
        guard let propertyID, let tag else { return notes }
        return notes.filter { $0.tags(propertyID: propertyID).contains { $0.name == tag } }
    }

    /// 並べ替える（issue #39）。同じ値どうしは元の順（更新が新しい順）のまま。
    /// - Parameter manualOrder: 自分で並べたノートのID（`.manual` のときだけ使う）。
    static func sorted(_ notes: [NoteSummary], by sort: NoteSort, manualOrder: [String] = []) -> [NoteSummary] {
        let newestFirst = notes.enumerated().sorted {
            ($1.element.lastEditedTime, $0.offset) < ($0.element.lastEditedTime, $1.offset)
        }.map(\.element)
        switch sort {
        case .lastEdited:
            return newestFirst
        case .created:
            return newestFirst.enumerated().sorted {
                ($1.element.createdTime, $0.offset) < ($0.element.createdTime, $1.offset)
            }.map(\.element)
        case .title:
            // 無題は後ろにまとめる
            let titled = newestFirst.filter { !$0.title.isEmpty }
            let untitled = newestFirst.filter(\.title.isEmpty)
            return titled.enumerated().sorted {
                switch $0.element.title.localizedStandardCompare($1.element.title) {
                case .orderedAscending: return true
                case .orderedDescending: return false
                case .orderedSame: return $0.offset < $1.offset
                }
            }.map(\.element) + untitled
        case .manual:
            // まだ並べていないノート（新しく作ったもの）は、見落とさないように先頭へ
            let rank = Dictionary(manualOrder.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: min)
            return newestFirst.enumerated().sorted {
                (rank[$0.element.id] ?? -1, $0.offset) < (rank[$1.element.id] ?? -1, $1.offset)
            }.map(\.element)
        }
    }

    /// 一部のノート（タグで絞り込んだ分）だけを並べ替えた結果を、全体の順に戻す。
    /// 並べ替えたノートが元々あった場所に、新しい順で入れ直す。ほかのノートは動かない。
    static func merging(_ reordered: [String], into all: [String]) -> [String] {
        let moved = Set(reordered)
        var next = reordered.makeIterator()
        let merged = all.map { moved.contains($0) ? next.next() ?? $0 : $0 }
        return merged + Array(next)
    }

    /// カードに出す本文の行。ToDoだけのノートは、まだの項目を先に並べる（全文で「チェック済み」を下にまとめるのと同じ）。
    static func cardLines(_ preview: [PreviewLine], openToDosFirst: Bool) -> [PreviewLine] {
        guard openToDosFirst else { return preview }
        var open: [PreviewLine] = []
        var done: [PreviewLine] = []
        for line in preview {
            guard case let .toDo(_, checked) = line else { return preview }
            if checked { done.append(line) } else { open.append(line) }
        }
        return open + done
    }

    static let untitled = "無題"

    /// タイトルも本文の冒頭の文字も無い
    static func isBlank(_ note: NoteSummary) -> Bool {
        note.title.isEmpty && note.preview.allSatisfy { line in
            switch line {
            case let .text(text), let .toDo(text, _):
                DateLabel.display(text).allSatisfy(\.isWhitespace)
            }
        }
    }

    /// 1行で見せるときの見出し。タイトルが無ければ本文の最初の文字。
    static func headline(_ note: NoteSummary) -> String {
        if !note.title.isEmpty { return note.title }
        for line in note.preview {
            switch line {
            case let .text(text), let .toDo(text, _):
                let shown = DateLabel.display(text)
                if !shown.isEmpty { return shown }
            }
        }
        return untitled
    }

    /// タグを並べ替える（issue #61）。「最近選んだ順」では、まだ選んでいないタグを元の順で後ろに置く。
    static func sortedTags(_ options: [SelectOption], by sort: TagSort, recent: [String]) -> [SelectOption] {
        guard sort == .recent else { return options }
        let recentOptions = recent.compactMap { name in options.first { $0.name == name } }
        let recentNames = Set(recent)
        return recentOptions + options.filter { !recentNames.contains($0.name) }
    }

    /// タグごとのノートの数。
    static func tagCounts(_ notes: [NoteSummary], propertyID: String?) -> [String: Int] {
        guard let propertyID else { return [:] }
        return notes.reduce(into: [:]) { counts, note in
            for tag in note.tags(propertyID: propertyID) { counts[tag.name, default: 0] += 1 }
        }
    }

    /// 上に並べるタグ。Notionの選択肢の順（保存したスキーマ）。スキーマに無いものはノートから拾って後ろに足す。
    static func tagOptions(snapshot: DataSourceSnapshot?, propertyID: String?, notes: [NoteSummary]) -> [SelectOption] {
        guard let propertyID else { return [] }
        var options = snapshot?.multiSelectProperties.first { $0.id == propertyID }?.multiSelect?.options ?? []
        var seen = Set(options.map(\.name))
        for note in notes {
            for tag in note.tags(propertyID: propertyID) where !seen.contains(tag.name) {
                options.append(tag)
                seen.insert(tag.name)
            }
        }
        return options
    }

    /// 列の数。iPhoneでは2列、iPadでは幅に合わせて増やす（issue #34）。
    static func columnCount(width: Double, layout: CardLayout) -> Int {
        switch layout {
        case .stack: return 1
        case .grid: return max(2, Int(width / 240))
        }
    }

    /// メイソンリーの列に分ける。高さは中身から見積もり、いちばん低い列に足していく。
    /// 実際の高さを測らないので、どの列も遅延読み込み（LazyVStack）にできる。
    static func columns(_ notes: [NoteSummary], count: Int, tagPropertyID: String?, maxLines: Int) -> [[NoteSummary]] {
        guard count > 1 else { return [notes] }
        var columns = Array(repeating: [NoteSummary](), count: count)
        var heights = Array(repeating: 0.0, count: count)
        for note in notes {
            // 同じ高さなら左の列から埋める
            let shortest = heights.indices.min { heights[$0] < heights[$1] } ?? 0
            columns[shortest].append(note)
            heights[shortest] += estimatedHeight(note, tagPropertyID: tagPropertyID, maxLines: maxLines)
        }
        return columns
    }

    /// カードの高さの見積もり（pt）。列の幅は全角11文字くらいとして数える。
    static func estimatedHeight(_ note: NoteSummary, tagPropertyID: String?, maxLines: Int) -> Double {
        let charsPerLine = 11.0
        func lines(_ text: String, max: Double) -> Double {
            min(max, Swift.max(1, (Double(text.count) / charsPerLine).rounded(.up)))
        }
        var height = 26.0 + 16 // 上下の余白、すき間
        height += lines(note.title, max: 3) * 21
        let bodyLines = note.preview.reduce(0.0) { total, line in
            switch line {
            case let .text(text), let .toDo(text, _):
                total + lines(DateLabel.display(text), max: Double(maxLines))
            }
        }
        height += min(bodyLines, Double(maxLines)) * 19
        if let tagPropertyID, !note.tags(propertyID: tagPropertyID).isEmpty {
            height += 30
        }
        return height
    }

    /// 一覧に添える日付（検索の結果など）。今年なら「12/18」、それ以外は「2025/12/18」。
    static func dateLabel(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let monthDay = "\(parts.month ?? 0)/\(parts.day ?? 0)"
        return parts.year == calendar.component(.year, from: now) ? monthDay : "\(parts.year ?? 0)/\(monthDay)"
    }
}

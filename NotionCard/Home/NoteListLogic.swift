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

    /// タグごとのノートの数。
    static func tagCounts(_ notes: [NoteSummary], propertyID: String?) -> [String: Int] {
        guard let propertyID else { return [:] }
        var counts: [String: Int] = [:]
        for note in notes {
            for name in Set(note.tags(propertyID: propertyID).map(\.name)) { counts[name, default: 0] += 1 }
        }
        return counts
    }

    /// 2列のメイソンリーに分ける。高さは中身から見積もり、低い方の列に足していく。
    /// 実際の高さを測らないので、どちらの列も遅延読み込み（LazyVStack）にできる。
    static func columns(_ notes: [NoteSummary], tagPropertyID: String?) -> (left: [NoteSummary], right: [NoteSummary]) {
        var left: [NoteSummary] = []
        var right: [NoteSummary] = []
        var leftHeight = 0.0
        var rightHeight = 0.0
        for note in notes {
            let height = estimatedHeight(note, tagPropertyID: tagPropertyID)
            if leftHeight <= rightHeight {
                left.append(note)
                leftHeight += height
            } else {
                right.append(note)
                rightHeight += height
            }
        }
        return (left, right)
    }

    /// カードの高さの見積もり（pt）。列の幅は全角11文字くらいとして数える。
    static func estimatedHeight(_ note: NoteSummary, tagPropertyID: String?) -> Double {
        let charsPerLine = 11.0
        func lines(_ text: String, max: Double) -> Double {
            min(max, Swift.max(1, (Double(text.count) / charsPerLine).rounded(.up)))
        }
        var height = 26.0 + 16 + 18 // 上下の余白、日付
        height += lines(note.title, max: 3) * 21
        for line in note.preview {
            switch line {
            case let .text(text): height += lines(DateLabel.display(text), max: 3) * 21
            case let .toDo(text, _): height += lines(DateLabel.display(text), max: 3) * 21
            }
        }
        if let tagPropertyID, !note.tags(propertyID: tagPropertyID).isEmpty {
            height += 30
        }
        return height
    }

    /// カードの日付。今年なら「12/18」、それ以外は「2025/12/18」。
    static func dateLabel(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let monthDay = "\(parts.month ?? 0)/\(parts.day ?? 0)"
        return parts.year == calendar.component(.year, from: now) ? monthDay : "\(parts.year ?? 0)/\(monthDay)"
    }
}

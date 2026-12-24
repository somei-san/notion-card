import Foundation
import NotionKit

/// タグを並べる順（仕様4.2、issue #61）。DBごとに選ぶ。アプリの見せ方だけで、Notionの順は変えない。
enum TagOrder: String, Codable, CaseIterable, Identifiable {
    /// Notionの項目に書かれている順
    case property
    case name
    /// 最近選んだ順
    case recent
    /// 付いているノートの多い順
    case count

    var id: String { rawValue }

    var label: String {
        switch self {
        case .property: return "Notionの順"
        case .name: return "名前順"
        case .recent: return "最近選んだ順"
        case .count: return "ノートの多い順"
        }
    }

    /// `options` はNotionの順で渡す。同じ順位のものはNotionの順のまま。
    func sorted(_ options: [SelectOption], recent: [String], counts: [String: Int]) -> [SelectOption] {
        switch self {
        case .property:
            return options
        case .name:
            return stable(options) { $0.name.localizedStandardCompare($1.name) }
        case .recent:
            let rank = Dictionary(recent.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: min)
            return stable(options) { compare(rank[$0.name] ?? .max, rank[$1.name] ?? .max) }
        case .count:
            return stable(options) { compare(counts[$1.name] ?? 0, counts[$0.name] ?? 0) }
        }
    }

    private func compare(_ a: Int, _ b: Int) -> ComparisonResult {
        a == b ? .orderedSame : (a < b ? .orderedAscending : .orderedDescending)
    }

    private func stable(
        _ options: [SelectOption], by compare: (SelectOption, SelectOption) -> ComparisonResult
    ) -> [SelectOption] {
        options.enumerated().sorted { a, b in
            let result = compare(a.element, b.element)
            return result == .orderedSame ? a.offset < b.offset : result == .orderedAscending
        }.map(\.element)
    }
}

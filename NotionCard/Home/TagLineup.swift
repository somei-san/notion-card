import NotionKit

/// 一覧の上のタグの並び（仕様4.2）。「すべて」の前に置けるタグは1つだけ。
struct TagLineup: Equatable {
    /// 「すべて」より前に置くタグ。アプリを開いたときに、その一覧から始める
    private(set) var first: SelectOption?
    /// 「すべて」の後ろのタグ
    private(set) var others: [SelectOption]

    init(_ options: [SelectOption], first: FirstTag?) {
        let found = first?.find(in: options)
        self.first = found
        others = options.filter { $0.name != found?.name }
    }

    /// 並べ替えの画面の行。
    enum Row: Equatable, Identifiable {
        case all
        case tag(SelectOption)

        var id: String {
            switch self {
            // Notionのタグの名前にはコンマを使えないので、重ならない
            case .all: return ",all"
            case let .tag(option): return option.name
            }
        }

        var label: String {
            switch self {
            case .all: return "すべて"
            case let .tag(option): return "#\(option.name)"
            }
        }
    }

    var rows: [Row] {
        [first].compactMap { $0 }.map(Row.tag) + [.all] + others.map(Row.tag)
    }

    /// 行を動かしたあとの並びにする。「すべて」の上に2つ目を置いたら入れ替え、前のタグはNotionの並びの場所へ戻す。
    mutating func move(to rows: [Row], notionOrder: [SelectOption]) {
        let above = Self.options(rows.prefix { $0 != .all })
        let below = Self.options(rows.drop { $0 != .all })
        let replaced = above.count > 1 ? above.first { $0.name == first?.name } : nil
        let candidates = above.filter { $0.name != replaced?.name }
        first = candidates.first
        others = Array(candidates.dropFirst()) + below
        if let replaced { others = Self.putBack(replaced, into: others, notionOrder: notionOrder) }
    }

    /// Notionへ送る並び。先頭に置いただけなら、Notionの並びは変えない（nil）。
    func changedNotionOrder(from notionOrder: [SelectOption]) -> [String]? {
        guard let first else { return others == notionOrder ? nil : others.map(\.name) }
        guard others != notionOrder.filter({ $0.name != first.name }) else { return nil }
        return Self.putBack(first, into: others, notionOrder: notionOrder).map(\.name)
    }

    private static func options(_ rows: some Sequence<Row>) -> [SelectOption] {
        rows.compactMap { if case let .tag(option) = $0 { option } else { nil } }
    }

    /// Notionの並びで1つ前にあったタグの、すぐ後ろに入れる。
    private static func putBack(
        _ tag: SelectOption, into tags: [SelectOption], notionOrder: [SelectOption]
    ) -> [SelectOption] {
        let before = notionOrder.prefix { $0.name != tag.name }
        let previous = before.reversed().lazy.compactMap { option in tags.firstIndex { $0.name == option.name } }.first
        var result = tags
        result.insert(tag, at: previous.map { $0 + 1 } ?? 0)
        return result
    }
}

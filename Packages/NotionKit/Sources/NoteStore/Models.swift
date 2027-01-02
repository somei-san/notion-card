import Foundation
import NotionKit

/// カードに出す本文の冒頭の1行。日付は1文字の印（`DateMention.token`）で入っている。
public enum PreviewLine: Codable, Equatable, Sendable {
    case text(String)
    case toDo(String, checked: Bool)
}

/// カード一覧の1件。
public struct NoteSummary: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let url: URL?
    public let createdTime: Date
    public let lastEditedTime: Date
    /// マルチセレクトの値（項目のIDごと）。
    public let multiSelects: [String: [SelectOption]]
    /// 本文の冒頭。本文をまだ保存していなければ空。
    public let preview: [PreviewLine]
    /// 本文を保存済みか（初回の取り込み中は false のものがある）。
    public let isBodyStored: Bool

    public init(
        id: String,
        title: String,
        url: URL?,
        createdTime: Date,
        lastEditedTime: Date,
        multiSelects: [String: [SelectOption]],
        preview: [PreviewLine],
        isBodyStored: Bool
    ) {
        self.id = id
        self.title = title
        self.url = url
        self.createdTime = createdTime
        self.lastEditedTime = lastEditedTime
        self.multiSelects = multiSelects
        self.preview = preview
        self.isBodyStored = isBodyStored
    }

    /// 絞り込みに使う項目のタグ。
    public func tags(propertyID: String) -> [SelectOption] {
        multiSelects[propertyID] ?? []
    }

    /// タグの色を、データソースの選択肢の色に合わせる。
    /// 色を変えてもノートは変わらず、次に同期するまで前の色が残っているため。
    public func matchingTagColors(of snapshot: DataSourceSnapshot?) -> NoteSummary {
        var selects = multiSelects
        for property in snapshot?.multiSelectProperties ?? [] {
            guard let tags = selects[property.id], let options = property.multiSelect?.options else { continue }
            selects[property.id] = tags.map { tag in
                guard let color = options.first(where: { $0.name == tag.name })?.color else { return tag }
                return SelectOption(id: tag.id, name: tag.name, color: color)
            }
        }
        guard selects != multiSelects else { return self }
        return NoteSummary(
            id: id, title: title, url: url, createdTime: createdTime, lastEditedTime: lastEditedTime,
            multiSelects: selects, preview: preview, isBodyStored: isBodyStored
        )
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

/// 端末に保存したブロック（子ブロックつき）。
public struct StoredBlock: Equatable, Sendable, Identifiable {
    public var id: String { block.id }
    public let block: Block
    public let children: [StoredBlock]

    public init(block: Block, children: [StoredBlock]) {
        self.block = block
        self.children = children
    }
}

/// データソースのスキーマのうち、オフラインで要るもの（タグのチップと色）。
public struct DataSourceSnapshot: Codable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let multiSelectProperties: [PropertySchema]

    public init(id: String, title: String, multiSelectProperties: [PropertySchema]) {
        self.id = id
        self.title = title
        self.multiSelectProperties = multiSelectProperties
    }

    public init(_ dataSource: DataSource) {
        self.init(
            id: dataSource.id,
            title: dataSource.title.plainText,
            multiSelectProperties: dataSource.multiSelectProperties
        )
    }
}

/// 同期の進み具合（「1,240 / 10,000件を保存済み」）。
public struct SyncStatus: Equatable, Sendable {
    /// DBのページ数（最後に一覧を取ったとき）。
    public let totalCount: Int
    /// 本文まで最新を保存したページ数。
    public let storedCount: Int
    /// 最後にページの一覧を取り終えた日時。
    public let lastSyncedAt: Date?

    public init(totalCount: Int, storedCount: Int, lastSyncedAt: Date?) {
        self.totalCount = totalCount
        self.storedCount = storedCount
        self.lastSyncedAt = lastSyncedAt
    }

    public static let empty = SyncStatus(totalCount: 0, storedCount: 0, lastSyncedAt: nil)

    public var isComplete: Bool {
        lastSyncedAt != nil && storedCount >= totalCount
    }
}

/// 本文から、カードの冒頭と検索用の文字列を作る。
enum BodySummary {
    /// カードに出す行数のいちばん長い設定（12行）より1つ多く持ち、続きがあることが分かるようにする。
    static let maxPreviewLines = 13

    /// カードの冒頭に使うブロック。段組みは、左の列から順に中身へ開く（全文の並びと同じ）。
    /// - Parameter rows: 1ページ分のブロック。同じ親の中では並び順になっていること。
    static func topLevel(pageID: String, rows: [(parentID: String, block: Block)]) -> [Block] {
        let byParent = Dictionary(grouping: rows, by: \.parentID)
        func expand(_ parentID: String) -> [Block] {
            (byParent[parentID] ?? []).flatMap { row -> [Block] in
                switch row.block.content {
                case .columnList, .column: return expand(row.block.id)
                default: return [row.block]
                }
            }
        }
        return expand(pageID)
    }

    static func preview(of topLevel: [Block]) -> [PreviewLine] {
        if let checklist = checklistPreview(of: topLevel) { return checklist }
        var lines: [PreviewLine] = []
        for block in topLevel {
            guard lines.count < maxPreviewLines else { break }
            switch block.content {
            case let .toDo(toDo):
                lines.append(.toDo(toDo.richText.textWithDates, checked: toDo.checked))
            case .divider, .table, .tableRow, .image, .columnList, .column, .unsupported:
                continue
            default:
                let text = block.textWithDates.trimmingCharacters(in: .whitespacesAndNewlines)
                // 先頭の空行は飛ばす。途中の空行は1つだけ残す。
                if text.isEmpty {
                    if let last = lines.last, last != .text("") { lines.append(.text("")) }
                    continue
                }
                for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
                    guard lines.count < maxPreviewLines else { break }
                    lines.append(.text(String(line)))
                }
            }
        }
        while lines.last == .text("") { lines.removeLast() }
        return lines
    }

    /// ToDoだけのノート（空の行は数えない）の冒頭。ほかのものがあれば nil。
    /// 先頭からの分に加えて、まだの項目も同じ数まで持つ。カードで「まだ」を先に並べても、本文の順のままでも足りるように。
    private static func checklistPreview(of topLevel: [Block]) -> [PreviewLine]? {
        var lines: [PreviewLine] = []
        var count = 0
        var openCount = 0
        for block in topLevel {
            switch block.content {
            case let .toDo(toDo):
                if count < maxPreviewLines || (!toDo.checked && openCount < maxPreviewLines) {
                    lines.append(.toDo(toDo.richText.textWithDates, checked: toDo.checked))
                }
                count += 1
                if !toDo.checked { openCount += 1 }
            case .divider, .table, .tableRow, .image, .columnList, .column, .unsupported:
                return nil
            default:
                let isBlank = block.textWithDates.allSatisfy(\.isWhitespace) && !block.hasChildren
                guard isBlank else { return nil }
            }
        }
        return lines.isEmpty ? nil : lines
    }

    static func searchText(of blocks: [Block]) -> String {
        blocks.map(\.plainText).filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

/// 送信待ちのチェック1件（仕様4.8.1）。
public struct PendingCheck: Equatable, Sendable {
    public let blockID: String
    public let pageID: String
    /// 変えたい値
    public let checked: Bool
    /// 変える前に端末が持っていたブロックのJSON
    public let before: Data
}

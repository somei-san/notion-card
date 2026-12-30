import NoteStore
import NotionKit

/// 全文画面でそのまま書くときの、行の操作（docs/editing.md 2.2）。画面から切り離してテストできるようにしている。
enum LineEditing {
    /// 行頭の記法。Notionと同じく、行頭に打つとその種類に変わる。
    static let shortcuts: [(prefix: String, kind: EditableBlock.Kind)] = [
        ("### ", .heading3), ("## ", .heading2), ("# ", .heading1),
        ("- ", .bulletedListItem), ("* ", .bulletedListItem), ("・", .bulletedListItem),
        ("1. ", .numberedListItem),
        ("[] ", .toDo), ("[ ] ", .toDo), ("【】", .toDo),
        ("> ", .quote),
        ("```", .code),
    ]

    /// 段落の行頭に記法が打たれたら、種類を変えて記法の文字を消す。それ以外は nil。
    static func applyingShortcut(_ block: EditableBlock) -> EditableBlock? {
        guard block.kind == .paragraph else { return nil }
        for (prefix, kind) in shortcuts where block.text.hasPrefix(prefix) {
            return block.slice(prefix.count ..< block.text.count).converted(to: kind)
        }
        return nil
    }

    /// 行の文字が `text` に変わったあとの中身。行頭に記法があれば種類も変える。
    static func typing(_ text: String, in block: EditableBlock, canChangeKind: Bool) -> EditableBlock {
        let block = block.replacingText(with: text)
        return (canChangeKind ? applyingShortcut(block) : nil) ?? block
    }

    /// 改行したとき。
    enum ReturnResult: Equatable {
        /// 今の行をこの内容にして、後ろに新しい行を足す（カーソルは新しい行の先頭へ）。
        case split(current: EditableBlock, next: EditableBlock)
        /// 空の箇条書き・ToDoで改行したら、普通の段落に戻す（行は増やさない）。
        case convert(EditableBlock)
        /// 枠（コールアウト、コード）の中で、次の行へ続ける。
        case newLine
    }

    /// - Parameters:
    ///   - text: 改行を押した時点の行の文字（改行は含まない）
    ///   - cursor: 改行を押した位置（文字数で数える）
    ///   - hasInner: 枠の中に、ほかの行が続いている（コールアウト）
    static func onReturn(_ block: EditableBlock, cursor: Int, hasInner: Bool = false) -> ReturnResult {
        if block.kind.isBox { return onReturnInBox(block, cursor: cursor, hasInner: hasInner) }
        let listLike: Set<EditableBlock.Kind> = [.bulletedListItem, .numberedListItem, .toDo]
        if listLike.contains(block.kind) && block.text.isEmpty {
            return .convert(EditableBlock(kind: .paragraph, text: ""))
        }
        let cursor = min(max(cursor, 0), block.text.count)
        let current = block.slice(0 ..< cursor)
        // 次の行：ToDoならToDo、箇条書きなら箇条書き。見出しや引用の次は普通の段落
        let nextKind: EditableBlock.Kind = listLike.contains(block.kind) ? block.kind : .paragraph
        var next = block.slice(cursor ..< block.text.count).converted(to: nextKind)
        next.checked = false
        return .split(current: current, next: next)
    }

    /// 枠の中で改行したとき（docs/editing.md 2.15）。空の行で終わっていたら、その空の行を消して、枠の下の段落へ出る。
    /// コードは空の行もよく使うので、2つ続いてから。
    private static func onReturnInBox(_ block: EditableBlock, cursor: Int, hasInner: Bool) -> ReturnResult {
        guard !hasInner, cursor >= block.text.count else { return .newLine }
        let paragraph = EditableBlock(kind: .paragraph, text: "")
        if block.kind == .callout, block.text.isEmpty { return .convert(paragraph) }
        let blanks = block.kind == .code ? "\n\n" : "\n"
        guard block.text.hasSuffix(blanks) else { return .newLine }
        let current = block.slice(0 ..< block.text.count - blanks.count)
        return current.text.isEmpty ? .convert(paragraph) : .split(current: current, next: paragraph)
    }

    /// 行の先頭で削除（⌫）したとき。
    enum BackspaceResult: Equatable {
        /// 段落以外は、まず普通の段落に戻す（Notionと同じ）。
        case convert(EditableBlock)
        /// 前の行とつなげる。前の行をこの内容にして今の行を消し、カーソルを `cursor` へ。
        case merge(previous: EditableBlock, cursor: Int)
        /// 今の行を消して、前の行の末尾へ（前の行が書けないブロックのとき、空の行だけ）。
        case delete
        /// 何もしない（先頭の行で、前に行が無いときなど）。
        case none
    }

    /// - Parameter previous: 前の行（書けるブロックなら中身。書けない・無いときは nil）
    /// - Parameter hasPrevious: 前に何かブロックがあるか
    static func onBackspaceAtStart(_ block: EditableBlock, previous: EditableBlock?, hasPrevious: Bool) -> BackspaceResult {
        if block.kind != .paragraph {
            return .convert(block.converted(to: .paragraph))
        }
        if let previous {
            return .merge(previous: previous.appending(block), cursor: previous.text.count)
        }
        if block.text.isEmpty && hasPrevious {
            return .delete
        }
        return .none
    }
}

import NoteStore
import NotionKit
import SwiftUI

/// 全文の中のブロックに渡すもの。
struct BlockContext {
    var pageID: String = ""
    var pageURL: URL?
    /// 送信待ちのToDo
    var pendingIDs: Set<String> = []
    /// 押したばかりのToDoの値（端末から読み直すまでの間だけ）
    var justToggled: [String: Bool] = [:]
    /// ToDoをタップしたとき（ブロックID、新しい値）
    var onToggle: ((String, Bool) -> Void)?
    /// 画像のファイルを取る（保存済みなら端末から）。無ければ画像は出さず枠だけにする。
    var loadImage: ((Block) async throws -> URL)?
}

/// 本文の文字の大きさと行間。iPhoneのNotionに合わせる（折り返した行の間は約24pt、次の項目までは約30pt）。
/// 書ける行（`EditableLineRow`）と読むだけの行（`BlockView`）で同じ値を使う。
enum BodyText {
    static let size: CGFloat = 16
    /// 折り返した行の間に足す高さ
    static let lineSpacing: CGFloat = 4
    /// 箇条書き・番号の項目の下の余白。折り返しより広くして、どこまでが1つの項目か分かるようにする
    static let listGap: CGFloat = 10

    /// 書ける行の文字の大きさ。iPhoneの文字サイズの設定が大きければ広げる。
    /// 小さい設定でも縮めない（読むだけの行は設定で変わらず、Notionより小さくなるため）。
    static func scaled(_ size: CGFloat, compatibleWith traits: UITraitCollection? = nil) -> CGFloat {
        max(size, UIFontMetrics.default.scaledValue(for: size, compatibleWith: traits))
    }
}

/// ブロックの並び。番号付きリストの番号は、続いている間だけ数える。
struct BlockListView: View {
    let blocks: [StoredBlock]
    let context: BlockContext
    var depth = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(BlockNumbering.numbers(for: blocks.map(\.block)).enumerated()), id: \.offset) { index, number in
                BlockView(stored: blocks[index], number: number, context: context, depth: depth)
            }
        }
    }
}

enum BlockNumbering {
    /// 各ブロックの番号（番号付きリストでなければ nil）。
    static func numbers(for blocks: [Block]) -> [Int?] {
        numbers(kinds: blocks.map { block in
            if case .numberedListItem = block.content { return true }
            return false
        })
    }

    /// 番号付きリストかどうかの並びから、各行の番号を数える（続いている間だけ数える）。
    static func numbers(kinds isNumbered: [Bool]) -> [Int?] {
        var current = 0
        return isNumbered.map { numbered in
            if numbered {
                current += 1
                return current
            }
            current = 0
            return nil
        }
    }
}

/// 1ブロックと、その子ブロック（字下げ）。
struct BlockView: View {
    let stored: StoredBlock
    let number: Int?
    let context: BlockContext
    let depth: Int

    private var block: Block { stored.block }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content
            // 対応しているブロックの中の子だけ字下げして表示する（仕様4.6）。
            // トグル・コールアウト・表・段組みは、子を自分の中に出す。
            if !stored.children.isEmpty, Self.showsChildrenBelow(block), depth < 8 {
                BlockListView(blocks: stored.children, context: context, depth: depth + 1)
                    .padding(.leading, 20)
            }
        }
    }

    /// 子ブロックを、このブロックの下に字下げして出すか。
    static func showsChildrenBelow(_ block: Block) -> Bool {
        switch block.content {
        case .unsupported, .toggle, .callout, .table, .tableRow, .image, .columnList, .column:
            return false
        case let .heading1(text), let .heading2(text), let .heading3(text):
            return !text.isToggleable
        default:
            return true
        }
    }

    private var childList: BlockListView {
        BlockListView(blocks: stored.children, context: context, depth: depth + 1)
    }

    @ViewBuilder
    private var content: some View {
        switch block.content {
        case let .heading1(text) where text.isToggleable:
            ToggleBlockView(children: stored.children.isEmpty ? nil : childList) {
                rich(text.richText, size: 24, bold: true).accessibilityAddTraits(.isHeader)
            }
            .padding(.top, 16)
        case let .heading2(text) where text.isToggleable:
            ToggleBlockView(children: stored.children.isEmpty ? nil : childList) {
                rich(text.richText, size: 20, bold: true).accessibilityAddTraits(.isHeader)
            }
            .padding(.top, 12)
        case let .heading3(text) where text.isToggleable:
            ToggleBlockView(children: stored.children.isEmpty ? nil : childList) {
                rich(text.richText, size: 18, bold: true).accessibilityAddTraits(.isHeader)
            }
            .padding(.top, 8)
        case let .paragraph(text):
            if text.richText.isEmpty {
                Spacer().frame(height: 12)
            } else {
                rich(text.richText, size: BodyText.size)
                    .lineSpacing(BodyText.lineSpacing)
                    .padding(.bottom, 10)
            }
        case let .heading1(text):
            rich(text.richText, size: 24, bold: true)
                .padding(.top, 24).padding(.bottom, 8)
                .accessibilityAddTraits(.isHeader)
        case let .heading2(text):
            rich(text.richText, size: 20, bold: true)
                .padding(.top, 20).padding(.bottom, 8)
                .accessibilityAddTraits(.isHeader)
        case let .heading3(text):
            rich(text.richText, size: 18, bold: true)
                .padding(.top, 16).padding(.bottom, 6)
                .accessibilityAddTraits(.isHeader)
        case let .bulletedListItem(text):
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(depth % 2 == 0 ? "•" : "◦").foregroundStyle(Palette.sub)
                rich(text.richText, size: BodyText.size).lineSpacing(BodyText.lineSpacing)
            }
            .padding(.bottom, BodyText.listGap)
        case let .numberedListItem(text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(number ?? 1).")
                    .foregroundStyle(Palette.sub)
                    .monospacedDigit()
                rich(text.richText, size: BodyText.size).lineSpacing(BodyText.lineSpacing)
            }
            .padding(.bottom, BodyText.listGap)
        case let .toDo(toDo):
            let checked = context.justToggled[block.id] ?? toDo.checked
            ToDoRow(toDo: toDo, checked: checked, isPending: context.pendingIDs.contains(block.id)) {
                context.onToggle?(block.id, !checked)
            }
        case let .quote(text):
            HStack(spacing: 12) {
                Rectangle().fill(Palette.sub).frame(width: 3)
                rich(text.richText, size: BodyText.size)
                    .lineSpacing(BodyText.lineSpacing)
                    .foregroundStyle(Palette.sub)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 6)
        case let .code(code):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code.richText.plainText)
                    .font(.system(size: 13, design: .monospaced))
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
            }
            .background(Palette.codeBackground, in: RoundedRectangle(cornerRadius: 10))
            .padding(.vertical, 6)
        case .divider:
            Rectangle().fill(Palette.line).frame(height: 1)
                .padding(.vertical, 18)
        case let .toggle(text):
            ToggleBlockView(children: stored.children.isEmpty ? nil : childList) {
                rich(text.richText, size: BodyText.size).lineSpacing(BodyText.lineSpacing)
            }
        case let .callout(callout):
            CalloutBlockView(callout: callout, text: rich(callout.richText, size: BodyText.size), children: stored.children.isEmpty ? nil : childList)
        case let .table(table):
            TableBlockView(table: table, rows: stored.children.compactMap { child in
                if case let .tableRow(row) = child.block.content { return row }
                return nil
            })
        case .tableRow:
            // 表の行は表の中で出す。表の外に出てきたときは何も出さない
            EmptyView()
        case let .image(image):
            ImageBlockView(block: block, image: image, context: context)
        case .columnList:
            let columns = ColumnsBlockView.visibleColumns(stored.children)
            if columns.isEmpty {
                // 中身が端末に無いときに、黙って消さない
                UnsupportedBlockView(type: block.type, pageURL: context.pageURL)
            } else {
                ColumnsBlockView(columns: columns, context: context, depth: depth)
            }
        case .column:
            // 列は段組みの中で出す。外に出てきたときは中身だけ出す
            childList
        case .unsupported:
            UnsupportedBlockView(type: block.type, pageURL: context.pageURL)
        }
    }

    private func rich(_ texts: [RichText], size: CGFloat, bold: Bool = false) -> Text {
        Text(RichTextRenderer.attributed(texts, baseSize: size, bold: bold))
    }
}

/// ToDoの1行（仕様4.7）。行全体がタップ対象で、高さは44pt以上。
/// チェックした項目は薄くして取り消し線。並び順は変えない。
struct ToDoRow: View {
    let toDo: Block.ToDo
    let checked: Bool
    var isPending = false
    var onToggle: (() -> Void)?

    var body: some View {
        Button {
            onToggle?()
        } label: {
            HStack(spacing: 0) {
                Image(systemName: checked ? "checkmark.square.fill" : "square")
                    .font(.system(size: 22))
                    .foregroundStyle(checked ? Palette.faint : Palette.sub)
                    .frame(width: ToDoLayout.textOffset, alignment: .leading)
                Text(RichTextRenderer.attributed(toDo.richText, baseSize: BodyText.size))
                    .strikethrough(checked)
                    .foregroundStyle(checked ? Palette.faint : Palette.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if isPending {
                    Text("未送信")
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.sub)
                }
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(onToggle == nil)
        .sensoryFeedback(.selection, trigger: checked)
        .accessibilityValue(checked ? "完了" : "未完了")
        .accessibilityHint(isPending ? "まだNotionへ送れていません" : "")
    }
}

/// 本文のToDoの数（子ブロックも数える）。
enum ToDoProgress {
    static func count(_ blocks: [StoredBlock]) -> (done: Int, total: Int) {
        var done = 0
        var total = 0
        func walk(_ blocks: [StoredBlock]) {
            for stored in blocks {
                if case let .toDo(toDo) = stored.block.content {
                    total += 1
                    if toDo.checked { done += 1 }
                }
                walk(stored.children)
            }
        }
        walk(blocks)
        return (done, total)
    }
}

/// 対応しないブロック：種類名と「Notionで開く」を書いたグレーの枠（仕様4.6）。中身を勝手に省略しない。
struct UnsupportedBlockView: View {
    let type: String
    let pageURL: URL?

    var body: some View {
        let frame = HStack(spacing: 12) {
            Image(systemName: BlockTypeName.symbol(type))
                .font(.system(size: 20))
                .foregroundStyle(Palette.sub)
            VStack(alignment: .leading, spacing: 2) {
                Text(BlockTypeName.japanese(type))
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Palette.text)
                Text("このアプリでは表示できません")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.sub)
            }
            Spacer()
            if pageURL != nil {
                Text("Notionで開く")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Palette.text)
            }
        }
        .padding(14)
        .background(Palette.codeBackground, in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Palette.sub, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        )
        .padding(.vertical, 8)

        if let pageURL {
            Link(destination: pageURL) { frame }
                .buttonStyle(.plain)
        } else {
            frame
        }
    }
}

/// ブロックの種類の名前（日本語）とアイコン。
enum BlockTypeName {
    static func japanese(_ type: String) -> String {
        switch type {
        case "image": return "画像"
        case "video": return "動画"
        case "audio": return "音声"
        case "file": return "ファイル"
        case "pdf": return "PDF"
        case "bookmark": return "ブックマーク"
        case "embed": return "埋め込み"
        case "link_preview": return "リンクのプレビュー"
        case "toggle": return "トグル"
        case "callout": return "コールアウト"
        case "table": return "表"
        case "column_list", "column": return "段組み"
        case "child_page": return "ページ"
        case "child_database": return "データベース"
        case "link_to_page": return "ページへのリンク"
        case "synced_block": return "同期ブロック"
        case "equation": return "数式"
        case "table_of_contents": return "目次"
        case "breadcrumb": return "パンくずリスト"
        case "template": return "テンプレートボタン"
        case "meeting_notes": return "会議メモ"
        default: return "対応していないブロック（\(type)）"
        }
    }

    static func symbol(_ type: String) -> String {
        switch type {
        case "image": return "photo"
        case "video": return "play.rectangle"
        case "audio": return "waveform"
        case "file", "pdf": return "doc"
        case "bookmark", "link_preview", "link_to_page": return "link"
        case "embed": return "rectangle.on.rectangle"
        case "table": return "tablecells"
        case "child_page": return "doc.text"
        case "child_database": return "square.grid.3x2"
        case "equation": return "function"
        default: return "square.dashed"
        }
    }
}

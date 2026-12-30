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
    /// 画像を長く押すと出るメニュー。書けない所の画像では nil（出さない）
    var imageActions: ImageActions?

    struct ImageActions {
        var writeBelow: () -> Void
        var delete: () -> Void
    }
}

/// 本文の文字の大きさと行間。どれも、アプリの設定の倍率（`TextScale`）を掛けた値。iPhoneのNotionの画像から測った値に合わせる（docs/spec.md 4.6）。
/// 書ける行（`EditableLineRow`）と読むだけの行（`BlockView`）で同じ値を使う。
enum BodyText {
    static var title: CGFloat { 34 * TextScale.current }
    static var heading1: CGFloat { 28 * TextScale.current }
    static var heading2: CGFloat { 22 * TextScale.current }
    static var heading3: CGFloat { 20 * TextScale.current }
    static var size: CGFloat { 17 * TextScale.current }
    static var code: CGFloat { 14.5 * TextScale.current }
    static var table: CGFloat { 14 * TextScale.current }
    static var caption: CGFloat { 13 * TextScale.current }
    static let codeLineSpacing: CGFloat = 6.7
    /// 折り返した行の間に足す高さ
    static var lineSpacing: CGFloat { 3.7 * TextScale.current }
    /// 見出しの上に足す余白（前の行の下の余白とは別に）
    static var heading1Top: CGFloat { 24.5 * TextScale.current }
    static var heading2Top: CGFloat { 20 * TextScale.current }
    static var heading3Top: CGFloat { 16 * TextScale.current }
    /// 囲みや画像など、文字の行でないものの下の余白
    static var boxGap: CGFloat { 18 * TextScale.current }

    /// すぐ下に来るもの。下の余白は、次に来るもので変わる
    enum Next {
        case text, list, toDo, toggle, divider, box
        /// 囲みの中の最後
        case end
    }

    /// 文字の行の下の余白。
    static func gap(isList: Bool = false, next: Next) -> CGFloat {
        let gap: CGFloat = switch next {
        // 続く項目は、段落より近づける
        case .list: isList ? 10 : 20
        case .text: 20
        // 行の高さが文字より大きい分を引いて、文字どうしの間を段落とそろえる
        case .toDo: 6
        case .toggle: 12
        case .divider: 16.5
        case .box: 18
        case .end: 0
        }
        return gap * TextScale.current
    }

    static func lineSpacing(for size: CGFloat) -> CGFloat {
        size > BodyText.size ? 1 : lineSpacing
    }

    /// 書ける行の文字の大きさ。iPhoneの文字サイズの設定が大きければ広げる。
    /// 小さい設定でも縮めない（読むだけの行は設定で変わらず、Notionより小さくなるため）。
    static func scaled(_ size: CGFloat, compatibleWith traits: UITraitCollection? = nil) -> CGFloat {
        max(size, UIFontMetrics.default.scaledValue(for: size, compatibleWith: traits))
    }
}

/// 箇条書き・番号の寸法。iPhoneのNotionに合わせる。
enum ListLayout {
    /// 行の左端から文字までの幅
    static let textOffset: CGFloat = 30
    /// 行の左端から「•」の中心まで
    static let bulletCenter: CGFloat = 12
    static let bulletSize: CGFloat = 6.3
    /// 並び替えるときにつかめる範囲：「•」や番号の幅から、左の余白へ広げる幅と、高さ（項目の間隔と同じで、次の項目に重ならない）
    static let gripOutset: CGFloat = 18
    static let gripHeight: CGFloat = 30
    /// 項目の中の行を右へずらす幅
    static let childIndent: CGFloat = 32
    /// 箇条書き・番号でない行の中の行を右へずらす幅
    static let otherChildIndent: CGFloat = 20
    static let quoteBar: CGFloat = 3
    /// 引用の縦線から文字まで
    static let quoteSpacing: CGFloat = 22
}

/// コールアウトとコードの枠の寸法。書ける行と読むだけの行で同じ値を使う。
enum BoxLayout {
    static let radius: CGFloat = 10
    static let calloutSide: CGFloat = 18
    static let calloutVertical: CGFloat = 22.5
    /// 絵文字から文字まで
    static let emojiSpacing: CGFloat = 8
    static let emojiSize: CGFloat = 18
    static let codeSide: CGFloat = 24
    static let codeVertical: CGFloat = 20
}

/// 項目の頭の「•」や番号。文字の1行目と高さをそろえる。
struct ListMarker: View {
    /// 番号。箇条書きなら nil
    let number: Int?
    var depth = 0

    var body: some View {
        let font = UIFont.systemFont(ofSize: BodyText.scaled(BodyText.size))
        Group {
            if let number {
                Text("\(number).").font(Font(font)).monospacedDigit()
                    // 「•」と同じ所を中心にする
                    .frame(minWidth: ListLayout.bulletCenter * 2)
                    .padding(.trailing, ListLayout.textOffset - ListLayout.bulletCenter * 2)
            } else {
                bullet
                    .frame(width: ListLayout.bulletSize, height: ListLayout.bulletSize)
                    .padding(.leading, ListLayout.bulletCenter - ListLayout.bulletSize / 2)
                    .accessibilityElement()
                    .accessibilityLabel("•")
            }
        }
        .foregroundStyle(Palette.text)
        .fixedSize()
        .frame(minWidth: ListLayout.textOffset, minHeight: font.lineHeight, alignment: .leading)
    }

    @ViewBuilder
    private var bullet: some View {
        switch depth % 3 {
        case 0: Circle()
        case 1: Circle().strokeBorder(lineWidth: 1.2)
        default: Rectangle().padding(0.4)
        }
    }
}

/// ブロックの並び。番号付きリストの番号は、続いている間だけ数える。
struct BlockListView: View {
    let blocks: [StoredBlock]
    let context: BlockContext
    var depth = 0
    /// この並びのすぐ下に来るもの
    var next = BodyText.Next.text

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(BlockNumbering.numbers(for: blocks.map(\.block)).enumerated()), id: \.offset) { index, number in
                BlockView(
                    stored: blocks[index], number: number, context: context, depth: depth,
                    next: index + 1 < blocks.count ? blocks[index + 1].block.asNext : next
                )
            }
        }
    }
}

extension Block {
    /// 箇条書きか番号付きリスト
    var isListItem: Bool {
        switch content {
        case .bulletedListItem, .numberedListItem: true
        default: false
        }
    }

    /// 前の行から見た、このブロックの種類
    var asNext: BodyText.Next {
        switch content {
        case .bulletedListItem, .numberedListItem: .list
        case .toDo: .toDo
        case .toggle: .toggle
        case .divider: .divider
        case .callout, .code, .table, .image, .unsupported: .box
        default: .text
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
    /// この行（と、その中の行）のすぐ下に来るもの
    var next = BodyText.Next.text

    private var block: Block { stored.block }

    /// 文字の下の余白。中に行があれば、その先頭が次の行になる
    private var bottom: CGFloat {
        let child = depth < 8 && Self.showsChildrenBelow(block) ? stored.children.first?.block.asNext : nil
        return BodyText.gap(isList: block.isListItem, next: child ?? next)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content
            // 対応しているブロックの中の子だけ字下げして表示する（仕様4.6）。
            // トグル・コールアウト・表・段組みは、子を自分の中に出す。
            if !stored.children.isEmpty, Self.showsChildrenBelow(block), depth < 8 {
                BlockListView(blocks: stored.children, context: context, depth: depth + 1, next: next)
                    .padding(.leading, block.isListItem ? ListLayout.childIndent : ListLayout.otherChildIndent)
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

    private func childList(next: BodyText.Next) -> BlockListView {
        BlockListView(blocks: stored.children, context: context, depth: depth + 1, next: next)
    }

    @ViewBuilder
    private var content: some View {
        switch block.content {
        case let .heading1(text) where text.isToggleable:
            ToggleBlockView(children: stored.children.isEmpty ? nil : childList(next: next)) {
                rich(text.richText, size: BodyText.heading1, bold: true).accessibilityAddTraits(.isHeader)
            }
            .padding(.top, BodyText.heading1Top - 1)
        case let .heading2(text) where text.isToggleable:
            ToggleBlockView(children: stored.children.isEmpty ? nil : childList(next: next)) {
                rich(text.richText, size: BodyText.heading2, bold: true).accessibilityAddTraits(.isHeader)
            }
            .padding(.top, BodyText.heading2Top - 5)
        case let .heading3(text) where text.isToggleable:
            ToggleBlockView(children: stored.children.isEmpty ? nil : childList(next: next)) {
                rich(text.richText, size: BodyText.heading3, bold: true).accessibilityAddTraits(.isHeader)
            }
            .padding(.top, BodyText.heading3Top - 6)
        case let .paragraph(text):
            if text.richText.isEmpty {
                // 空の行も、1行分の高さを取る
                Text(" ").font(.system(size: BodyText.size)).padding(.bottom, bottom).accessibilityHidden(true)
            } else {
                rich(text.richText, size: BodyText.size)
                    .lineSpacing(BodyText.lineSpacing)
                    .padding(.bottom, bottom)
            }
        case let .heading1(text):
            rich(text.richText, size: BodyText.heading1, bold: true)
                .lineSpacing(1)
                .padding(.top, BodyText.heading1Top).padding(.bottom, bottom)
                .accessibilityAddTraits(.isHeader)
        case let .heading2(text):
            rich(text.richText, size: BodyText.heading2, bold: true)
                .lineSpacing(1)
                .padding(.top, BodyText.heading2Top).padding(.bottom, bottom)
                .accessibilityAddTraits(.isHeader)
        case let .heading3(text):
            rich(text.richText, size: BodyText.heading3, bold: true)
                .lineSpacing(1)
                .padding(.top, BodyText.heading3Top).padding(.bottom, bottom)
                .accessibilityAddTraits(.isHeader)
        case let .bulletedListItem(text):
            HStack(alignment: .top, spacing: 0) {
                ListMarker(number: nil, depth: depth)
                rich(text.richText, size: BodyText.size).lineSpacing(BodyText.lineSpacing)
            }
            .padding(.bottom, bottom)
        case let .numberedListItem(text):
            HStack(alignment: .top, spacing: 0) {
                ListMarker(number: number ?? 1)
                rich(text.richText, size: BodyText.size).lineSpacing(BodyText.lineSpacing)
            }
            .padding(.bottom, bottom)
        case let .toDo(toDo):
            let checked = context.justToggled[block.id] ?? toDo.checked
            ToDoRow(toDo: toDo, checked: checked, isPending: context.pendingIDs.contains(block.id)) {
                context.onToggle?(block.id, !checked)
            }
        case let .quote(text):
            HStack(spacing: ListLayout.quoteSpacing) {
                Rectangle().fill(Palette.text).frame(width: ListLayout.quoteBar)
                rich(text.richText, size: BodyText.size)
                    .lineSpacing(BodyText.lineSpacing)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.bottom, bottom)
        case let .code(code):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code.richText.plainText)
                    .font(.system(size: BodyText.code, design: .monospaced))
                    .lineSpacing(BodyText.codeLineSpacing)
                    .textSelection(.enabled)
                    .padding(.horizontal, BoxLayout.codeSide)
                    .padding(.vertical, BoxLayout.codeVertical)
            }
            .background(Palette.codeBackground, in: RoundedRectangle(cornerRadius: BoxLayout.radius))
            .padding(.bottom, BodyText.boxGap)
        case .divider:
            Rectangle().fill(Palette.line).frame(height: 1)
                .padding(.bottom, BodyText.gap(next: .divider))
        case let .toggle(text):
            ToggleBlockView(children: stored.children.isEmpty ? nil : childList(next: next)) {
                rich(text.richText, size: BodyText.size).lineSpacing(BodyText.lineSpacing)
            }
        case let .callout(callout):
            CalloutBlockView(callout: callout, text: rich(callout.richText, size: BodyText.size), children: stored.children.isEmpty ? nil : childList(next: .end))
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
            childList(next: next)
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
                    .contentTransition(.opacity)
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
        .padding(.bottom, BodyText.boxGap)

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

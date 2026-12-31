import NoteStore
import NotionKit
import SwiftUI

/// 一覧の1枚（仕様4.1）。カード自体は色分けしない。
struct NoteCardView: View {
    let note: NoteSummary
    let tagPropertyID: String?
    /// 本文を何行まで出すか。超えた分は、下をぼかして切る
    let maxLines: Int
    /// ToDoだけのノートで、まだの項目を先に出す
    let openToDosFirst: Bool
    /// Notionへ送れていない変更がある（docs/editing.md 2.4）
    var isUnsent = false
    /// Notionの内容に合わせた（競合。issue #25）
    var isMerged = false

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.textScale) private var textScale

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !note.title.isEmpty {
                Text(note.title)
                    .listFont(15, weight: .bold)
                    .lineSpacing(2)
                    .lineLimit(3)
                    .foregroundStyle(Palette.text)
                    .padding(.bottom, 6)
            } else if note.isBodyStored && NoteListLogic.isBlank(note) {
                // 何も書いていないノートが、真っ白なカードにならないように
                Text(NoteListLogic.untitled)
                    .listFont(13)
                    .foregroundStyle(Palette.faint)
            }

            if note.preview.isEmpty && !note.isBodyStored {
                Text("保存中…")
                    .listFont(13)
                    .foregroundStyle(Palette.faint)
            }

            if !note.preview.isEmpty {
                let lines = NoteListLogic.cardLines(note.preview, openToDosFirst: openToDosFirst)
                FadingCutLayout(maxLines: maxLines, fontSize: ListText.scaled(PreviewMetrics.fontSize, for: typeSize, scale: textScale)) {
                    VStack(alignment: .leading, spacing: PreviewMetrics.lineSpacing) {
                        // 切れる所より先は並べない。1つ多く並べて、続きがあることを伝える
                        ForEach(Array(lines.prefix(maxLines + 1).enumerated()), id: \.offset) { _, line in
                            PreviewLineView(line: line, lineLimit: maxLines + 1)
                        }
                    }
                    LinearGradient(colors: [Palette.card.opacity(0), Palette.card], startPoint: .top, endPoint: .bottom)
                        .accessibilityHidden(true)
                }
                .clipped()
            }

            let tags = tagPropertyID.map { note.tags(propertyID: $0) } ?? []
            if !tags.isEmpty || isUnsent {
                FlowLayout(spacing: 4) {
                    ForEach(tags, id: \.name) { tag in
                        SmallTagChip(option: tag)
                            .anchorPreference(key: CardTagKey.self, value: .bounds) { [CardTag(name: tag.name, bounds: $0)] }
                    }
                    if isUnsent {
                        // 全文の日付の右と同じアイコン。タグの右に、タグと高さをそろえて出す
                        Image(systemName: "icloud.slash")
                            .listFont(12)
                            .foregroundStyle(Palette.sub)
                            .padding(.leading, tags.isEmpty ? 0 : 2)
                            .frame(height: ListText.scaled(20, for: typeSize, scale: textScale))
                            .accessibilityLabel("まだNotionへ送れていません")
                    }
                }
                .padding(.top, 10)
            }

            if isMerged {
                Label("Notionに合わせました", systemImage: "arrow.triangle.2.circlepath")
                    .labelStyle(.titleAndIcon)
                    .listFont(11, weight: .medium)
                    .foregroundStyle(Palette.infoAccent)
                    .padding(.top, 8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(EdgeInsets(top: 14, leading: 14, bottom: 12, trailing: 14))
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Palette.cardBorder))
        .contentShape(RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }
}

/// カードの中のタグの場所。
struct CardTag {
    let name: String
    let bounds: Anchor<CGRect>
}

struct CardTagKey: PreferenceKey {
    static let defaultValue: [CardTag] = []

    static func reduce(value: inout [CardTag], nextValue: () -> [CardTag]) {
        value += nextValue()
    }
}

extension View {
    /// カードのタグを押すと、カードを開く代わりに `onSelect` を呼ぶ（issue #146）。
    /// カード全体がボタンなので、その上に、タグの所だけを受けるボタンを重ねる。
    func onCardTagTap(_ onSelect: @escaping (String) -> Void) -> some View {
        overlayPreferenceValue(CardTagKey.self) { tags in
            GeometryReader { proxy in
                ForEach(tags, id: \.name) { tag in
                    // 小さいので、押せる所をまわりへ少し広げる
                    let frame = proxy[tag.bounds].insetBy(dx: -2, dy: -6)
                    Button {
                        onSelect(tag.name)
                    } label: {
                        Color.clear.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .frame(width: frame.width, height: frame.height)
                    .position(x: frame.midX, y: frame.midY)
                    .accessibilityLabel("#\(tag.name) の一覧を開く")
                }
            }
        }
    }
}

/// カードの本文の文字の寸法。
enum PreviewMetrics {
    static let fontSize: CGFloat = 13
    /// 折り返した行の間も、段落の間も同じにして、行数と高さをそろえる
    static let lineSpacing: CGFloat = 3

    static func lineHeight(fontSize: CGFloat) -> CGFloat {
        UIFont.systemFont(ofSize: fontSize).lineHeight
    }

    static func height(lines: Int, fontSize: CGFloat = PreviewMetrics.fontSize) -> CGFloat {
        CGFloat(lines) * lineHeight(fontSize: fontSize) + CGFloat(max(lines - 1, 0)) * lineSpacing
    }
}

/// 1つ目（本文）が `maxLines` 行に収まればそのまま出し、超えたらその高さで切って、2つ目（ぼかし）を下の2行に重ねる。
/// 切れているかは並べるときに分かるので、測ってから描き直さなくて済む。はみ出した分は、使う側で `clipped()` する。
struct FadingCutLayout: Layout {
    let maxLines: Int
    /// 本文の文字の大きさ
    var fontSize = PreviewMetrics.fontSize

    /// 出す高さ。`isCut` なら続きがある。
    static func fit(contentHeight: CGFloat, maxLines: Int, fontSize: CGFloat = PreviewMetrics.fontSize) -> (height: CGFloat, isCut: Bool) {
        let limit = PreviewMetrics.height(lines: maxLines, fontSize: fontSize)
        // チェックの印などで行が少し高くなっても、ちょうど収まる本文は切らない
        guard contentHeight > limit + PreviewMetrics.lineHeight(fontSize: fontSize) / 2 else { return (contentHeight, false) }
        return (limit, true)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        let size = content.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        let height = Self.fit(contentHeight: size.height, maxLines: maxLines, fontSize: fontSize).height
        return CGSize(width: proposal.width ?? size.width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        let size = subviews[0].sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: size.height))
        let isCut = Self.fit(contentHeight: size.height, maxLines: maxLines, fontSize: fontSize).isCut
        let fade = isCut ? min(PreviewMetrics.height(lines: 2, fontSize: fontSize), bounds.height) : 0
        subviews[1].place(
            at: CGPoint(x: bounds.minX, y: bounds.maxY - fade),
            proposal: ProposedViewSize(width: bounds.width, height: fade)
        )
    }
}

/// 本文の冒頭の1行。ToDoはチェックボックスつき（カードの上ではタップしても切り替えない：仕様4.7）。
private struct PreviewLineView: View {
    let line: PreviewLine
    let lineLimit: Int

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.textScale) private var textScale

    private var fontSize: CGFloat { ListText.scaled(PreviewMetrics.fontSize, for: typeSize, scale: textScale) }

    var body: some View {
        switch line {
        case let .text(text):
            Text(text.isEmpty ? " " : RichTextRenderer.attributed(text, font: .system(size: fontSize)))
                .font(.system(size: fontSize))
                .lineSpacing(PreviewMetrics.lineSpacing)
                .lineLimit(lineLimit)
                .foregroundStyle(Palette.sub)
        case let .toDo(text, checked):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: checked ? "checkmark.square.fill" : "square")
                    .listFont(12)
                    .foregroundStyle(checked ? Palette.faint : Palette.sub)
                    .accessibilityLabel(checked ? "完了" : "未完了")
                Text(RichTextRenderer.attributed(text, font: .system(size: fontSize)))
                    .font(.system(size: fontSize))
                    .lineSpacing(PreviewMetrics.lineSpacing)
                    .lineLimit(lineLimit)
                    .strikethrough(checked)
                    .foregroundStyle(checked ? Palette.faint : Palette.sub)
            }
        }
    }
}

/// カードの中の小さなタグ（#料理）。色はNotionの選択肢の色。
struct SmallTagChip: View {
    let option: SelectOption

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.textScale) private var textScale

    var body: some View {
        let colors = TagColors.of(option.color)
        Text("#\(option.name)")
            .listFont(11, weight: .medium)
            .lineLimit(1)
            .foregroundStyle(colors.foreground)
            .padding(.horizontal, 7)
            .frame(height: ListText.scaled(20, for: typeSize, scale: textScale))
            .background(colors.background, in: Capsule())
    }
}

/// タグの右の「＋」。タグのチップと高さをそろえる。
struct SmallPlusChip: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.textScale) private var textScale

    var body: some View {
        let size = ListText.scaled(20, for: typeSize, scale: textScale)
        Image(systemName: "plus")
            .listFont(10, weight: .semibold)
            .foregroundStyle(Palette.sub)
            .frame(width: size, height: size)
            .background(Palette.codeBackground, in: Circle())
    }
}

extension View {
    /// 押せる所を広げる。並びを変えないように、ボタンの外で `padding(insets.negated)` を付けて使う。
    func tapArea(_ insets: EdgeInsets) -> some View {
        padding(insets).contentShape(Rectangle())
    }
}

extension EdgeInsets {
    var negated: EdgeInsets { EdgeInsets(top: -top, leading: -leading, bottom: -bottom, trailing: -trailing) }
}

/// 中身の幅に合わせ、`maxWidth` を超えるときだけそこで止める。
/// `frame(maxWidth:)` は、短い文字でも上限まで広がってしまうので使わない。
struct LimitedWidthLayout: Layout {
    let maxWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        let ideal = content.sizeThatFits(.unspecified)
        return CGSize(width: min(ideal.width, maxWidth), height: ideal.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

extension View {
    func limitedWidth(_ maxWidth: CGFloat) -> some View {
        LimitedWidthLayout(maxWidth: maxWidth) { self }
    }
}

/// 横に並べて、入りきらなければ折り返す。1つで幅を超えるものは、その幅で止める（文字は「…」で省略される）。
struct FlowLayout: Layout {
    var spacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = fittedSize(subviews[index], width: bounds.width)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func fittedSize(_ subview: LayoutSubview, width: CGFloat) -> CGSize {
        let ideal = subview.sizeThatFits(.unspecified)
        return CGSize(width: min(ideal.width, width), height: ideal.height)
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = fittedSize(subviews[index], width: width)
            let needed = rows[rows.count - 1].indices.isEmpty ? size.width : rows[rows.count - 1].width + spacing + size.width
            if needed > width, !rows[rows.count - 1].indices.isEmpty {
                rows.append(Row())
            }
            var row = rows[rows.count - 1]
            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
            rows[rows.count - 1] = row
        }
        return rows.filter { !$0.indices.isEmpty }
    }
}

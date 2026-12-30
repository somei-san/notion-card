import ImageIO
import NoteStore
import NotionKit
import SwiftUI
import UIKit

// M8で足したブロック：トグル、コールアウト、表、画像。issue #44で足したブロック：段組み。

/// 段組みの列の並べ方。iPhoneでは横に並べず、左の列から順に縦に並べ、列の境目に細い線を引く。
struct ColumnStack<Column: Identifiable, Content: View>: View {
    let columns: [Column]
    @ViewBuilder let content: (Column) -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(columns.enumerated()), id: \.element.id) { index, column in
                if index > 0 {
                    Rectangle().fill(Palette.line).frame(height: 1)
                        .padding(.top, 4).padding(.bottom, 16)
                        .accessibilityHidden(true)
                }
                content(column)
            }
        }
    }
}

/// 読むだけの段組み（トグルの中など）。
struct ColumnsBlockView: View {
    let columns: [StoredBlock]
    let context: BlockContext
    let depth: Int

    var body: some View {
        ColumnStack(columns: columns) { BlockListView(blocks: $0.children, context: context, depth: depth) }
    }

    /// 中身のある列だけ。空の列は線が余るので出さない。
    static func visibleColumns(_ columns: [StoredBlock]) -> [StoredBlock] {
        columns.filter { !$0.children.isEmpty }
    }
}

/// トグル（と、見出しのトグル）。最初は閉じている。行全体がタップ対象。
struct ToggleBlockView<Label: View>: View {
    let children: BlockListView?
    @ViewBuilder let label: () -> Label
    @State private var isOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeOut(duration: 0.15)) { isOpen.toggle() }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: ListLayout.textOffset - ListLayout.bulletCenter * 2) {
                    Image(systemName: "arrowtriangle.right.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(Palette.text)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                        .frame(width: ListLayout.bulletCenter * 2)
                    label()
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 36)
                // 開くと、中身は見出しに近づき、次の行からは離れる
                .padding(.bottom, isOpen ? 6 : BodyText.gap(next: .toggle))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isOpen ? "開いています" : "閉じています")
            .accessibilityHint(children == nil ? "中身はありません" : "タップで開閉します")

            if isOpen {
                if let children {
                    children.padding(.leading, ListLayout.childIndent).padding(.bottom, 6)
                } else {
                    Text("中身はありません")
                        .font(.system(size: 14))
                        .foregroundStyle(Palette.faint)
                        .padding(.leading, ListLayout.childIndent)
                        .padding(.bottom, BodyText.gap(next: .text))
                }
            }
        }
    }
}

/// コールアウト：絵文字のアイコンと背景色つきの囲み。子ブロックも中に出す。
struct CalloutBlockView: View {
    let callout: Block.Callout
    let text: Text
    let children: BlockListView?

    var body: some View {
        HStack(alignment: .top, spacing: BoxLayout.emojiSpacing) {
            if let emoji = callout.emoji {
                Text(emoji)
                    .font(.system(size: BoxLayout.emojiSize))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: BodyText.gap(next: .text)) {
                text.lineSpacing(BodyText.lineSpacing)
                if let children { children }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, BoxLayout.calloutSide)
        .padding(.vertical, BoxLayout.calloutVertical)
        .background(Self.background(callout.color), in: RoundedRectangle(cornerRadius: BoxLayout.radius))
        .padding(.bottom, BodyText.boxGap)
    }

    /// 背景色。Notionの「〜の背景」はその色、文字色や指定なしは薄いグレー。
    static func background(_ color: NotionColor?) -> Color {
        switch color {
        case .orangeBackground, .blueBackground, .greenBackground, .purpleBackground, .redBackground,
             .yellowBackground, .pinkBackground, .brownBackground, .grayBackground:
            return TagColors.of(color ?? .default).background
        default:
            return Palette.codeBackground
        }
    }
}

/// 表。はみ出すときは横にスクロールする。見出しの行・列は太字で薄い背景。
struct TableBlockView: View {
    let table: Block.Table
    let rows: [Block.TableRow]

    private var columnCount: Int {
        max(table.width, rows.map(\.cells.count).max() ?? 0)
    }

    var body: some View {
        if rows.isEmpty {
            EmptyView()
        } else {
            ScrollView(.horizontal, showsIndicators: true) {
                Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                        GridRow {
                            ForEach(0..<columnCount, id: \.self) { column in
                                cell(row: row, rowIndex: rowIndex, column: column)
                            }
                        }
                    }
                }
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.line))
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .padding(.bottom, BodyText.boxGap)
        }
    }

    private func isHeader(rowIndex: Int, column: Int) -> Bool {
        (table.hasColumnHeader && rowIndex == 0) || (table.hasRowHeader && column == 0)
    }

    private func cell(row: Block.TableRow, rowIndex: Int, column: Int) -> some View {
        let texts = column < row.cells.count ? row.cells[column] : []
        let header = isHeader(rowIndex: rowIndex, column: column)
        return Text(RichTextRenderer.attributed(texts, baseSize: BodyText.table, bold: header))
            .lineSpacing(3)
            .frame(minWidth: 72, maxWidth: 220, minHeight: 36, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(header ? Palette.codeBackground : Color.clear)
            .overlay(alignment: .trailing) {
                Rectangle().fill(Palette.line).frame(width: column < columnCount - 1 ? 1 : 0)
            }
            .overlay(alignment: .bottom) {
                Rectangle().fill(Palette.line).frame(height: rowIndex < rows.count - 1 ? 1 : 0)
            }
            .textSelection(.enabled)
    }
}

/// 画像。開いたときに端末へ保存し、次からはオフラインでも出す（仕様4.8）。
struct ImageBlockView: View {
    let block: Block
    let image: Block.Image
    let context: BlockContext

    enum Phase {
        case loading
        case loaded(UIImage)
        case failed
    }

    @State private var phase: Phase = .loading
    @State private var attempt = 0
    @State private var showsFull = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            switch phase {
            case .loading:
                ImagePlaceholder(label: "画像を読み込んでいます")
            case let .loaded(uiImage):
                Button {
                    showsFull = true
                } label: {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: 520)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(image.caption.isEmpty ? "画像" : image.caption.plainText)
                .accessibilityHint("タップで大きく表示します")
                .fullScreenCover(isPresented: $showsFull) {
                    FullImageView(image: uiImage)
                }
            case .failed:
                failedFrame
            }
            if !image.caption.isEmpty {
                Text(RichTextRenderer.attributed(image.caption, baseSize: BodyText.caption))
                    .foregroundStyle(Palette.sub)
            }
        }
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 8))
        .contextMenu {
            if let actions = context.imageActions {
                Button(action: actions.writeBelow) { Label("下に文字を書く", systemImage: "text.append") }
                Button(role: .destructive, action: actions.delete) { Label("削除", systemImage: "trash") }
            }
        }
        .padding(.bottom, BodyText.boxGap)
        .task(id: "\(block.id)-\(attempt)") { await load() }
    }

    private var failedFrame: some View {
        HStack(spacing: 12) {
            Image(systemName: "photo")
                .font(.system(size: 20))
                .foregroundStyle(Palette.sub)
            VStack(alignment: .leading, spacing: 2) {
                Text("画像を読み込めませんでした")
                    .font(.system(size: 14, weight: .medium))
                Text("一度開いた画像はオフラインでも表示できます")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.sub)
            }
            Spacer()
            Button("再読み込み") { attempt += 1 }
                .font(.system(size: 13, weight: .medium))
            if let url = context.pageURL {
                Link("Notionで開く", destination: url)
                    .font(.system(size: 13, weight: .medium))
            }
        }
        .padding(14)
        .background(Palette.codeBackground, in: RoundedRectangle(cornerRadius: 12))
    }

    private func load() async {
        guard let loadImage = context.loadImage else {
            phase = .failed
            return
        }
        if case .loaded = phase { return }
        phase = .loading
        do {
            let file = try await loadImage(block)
            let decoded = await Task.detached(priority: .userInitiated) {
                ImageDecoding.downsampled(file, maxPixelSize: 2048)
            }.value
            phase = decoded.map(Phase.loaded) ?? .failed
        } catch {
            phase = .failed
        }
    }
}

/// 画像が出るまでの、灰色の枠。
struct ImagePlaceholder: View {
    let label: String

    var body: some View {
        RoundedRectangle(cornerRadius: 8)
            .fill(Palette.codeBackground)
            .frame(height: 180)
            .overlay(ProgressView())
            .accessibilityElement()
            .accessibilityLabel(label)
    }
}

/// 画像を大きく表示する。ピンチで拡大、下のボタンで閉じる。
struct FullImageView: View {
    let image: UIImage
    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            GeometryReader { geometry in
                ScrollView([.horizontal, .vertical], showsIndicators: false) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(width: geometry.size.width * scale * pinch)
                        .frame(minHeight: geometry.size.height)
                }
            }
            .gesture(
                MagnificationGesture()
                    .updating($pinch) { value, state, _ in state = value }
                    .onEnded { value in scale = min(max(scale * value, 1), 5) }
            )
            .onTapGesture(count: 2) {
                withAnimation { scale = scale > 1 ? 1 : 2.5 }
            }
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 30))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .white.opacity(0.25))
                    .padding(16)
            }
            .accessibilityLabel("閉じる")
        }
    }
}

enum ImageDecoding {
    /// 大きな写真をそのまま読むとメモリを食うので、縮小して読む。
    static func downsampled(_ url: URL, maxPixelSize: Int) -> UIImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions) else { return nil }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ] as CFDictionary
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

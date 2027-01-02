import SwiftUI
import UIKit

/// 並べ替えるためだけの、1列の行（タグの並べ替えとカードの並べ替え）。
///
/// 左の6つの点は触ってすぐ、行のほかの所は少し長く押すと動かせる。すばやくなぞればスクロールする。
/// 標準の `List` の並べ替えは、右端の持ち手しかすぐにつかめないので使わない。
struct ReorderList<Item: Identifiable, Row: View, Footer: View>: View where Item.ID == String {
    @Binding var items: [Item]
    /// 行の高さ。どの行も同じにして、つかんだ所から行を決める
    let rowHeight: CGFloat
    /// 読み上げに使う、行の名前
    let label: (Item) -> String
    /// 並びが変わるたびに呼ぶ
    var onChange: ([Item]) -> Void = { _ in }
    var accessory: ReorderAccessory<Item>?
    @ViewBuilder let row: (Item) -> Row
    @ViewBuilder let footer: () -> Footer

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var reorder: LineReorder?
    /// つかんでいる所。もう1本の指で別の行をつかませない
    @State private var grip: Grip?

    private enum Grip { case dots, row }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(items) { item in
                    line(item)
                }
            }
            .overlay(alignment: .top) { handles }
            footer()
                .font(.system(size: 13))
                .foregroundStyle(Palette.sub)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
        }
        .background(Palette.ground)
    }

    private func line(_ item: Item) -> some View {
        let isLifted = reorder?.id == item.id
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                HStack(spacing: 0) {
                    GripDots(isLifted: isLifted)
                        .frame(width: ReorderListLayout.dotsWidth)
                    row(item)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.trailing, accessory == nil ? 20 : 0)
                .frame(maxHeight: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label(item))
                .accessibilityIdentifier("並べ替え：\(label(item))")
                .accessibilityAction(named: "上へ移動") { step(item, by: -1) }
                .accessibilityAction(named: "下へ移動") { step(item, by: 1) }
                if let accessory {
                    accessory.button(item).frame(width: accessory.width)
                }
            }
            .frame(height: rowHeight)
            if let accessory, accessory.openID == item.id {
                accessory.detail(item)
                    .frame(height: accessory.detailHeight)
                    .transition(.opacity)
            }
        }
        .lifted(isLifted, inset: 8, reduceMotion: reduceMotion)
        // 点と文字が別々に動いて見えないよう、行を1つのまとまりとして動かす
        .geometryGroup()
        .offset(y: reorder?.offset(of: item.id) ?? 0)
        // つかんだ行は指にぴったりつける。よける行だけ動きをつける
        .animation(isLifted || reduceMotion ? nil : ReorderMotion.settle, value: reorder?.target)
        .zIndex(isLifted ? 1 : 0)
    }

    /// 中身を開いている行の番号
    private var openIndex: Int? {
        accessory?.openID.flatMap { id in items.firstIndex { $0.id == id } }
    }

    /// つかむ所。右端の部品と、開いた中身の上には重ねない。
    @ViewBuilder
    private var handles: some View {
        if let accessory, let openIndex {
            VStack(spacing: 0) {
                handles(from: 0).frame(height: rowHeight * CGFloat(openIndex + 1))
                Color.clear.frame(height: accessory.detailHeight).allowsHitTesting(false)
                if openIndex + 1 < items.count { handles(from: openIndex + 1) }
            }
        } else {
            handles(from: 0)
        }
    }

    private func handles(from firstRow: Int) -> some View {
        HStack(spacing: 0) {
            handle(.dots, from: firstRow).frame(width: ReorderListLayout.dotsWidth)
            handle(.row, from: firstRow)
        }
        .padding(.trailing, accessory?.width ?? 0)
    }

    private func handle(_ grip: Grip, from firstRow: Int) -> some View {
        DragHandle(
            pressDuration: grip == .dots ? 0 : ReorderListLayout.rowPressDuration,
            isExclusive: true,
            onBegin: { begin(grip, row: firstRow + Int($0 / rowHeight)) },
            onMove: { translation in
                guard self.grip == grip else { return }
                move(translation)
            },
            onEnd: { commits in
                guard self.grip == grip else { return }
                end(commits: commits)
            }
        )
    }

    private func begin(_ grip: Grip, row: Int) {
        guard self.grip == nil, !items.isEmpty else { return }
        let index = min(max(row, 0), items.count - 1)
        let ids = items.map(\.id)
        var heights = Dictionary(ids.map { ($0, rowHeight) }, uniquingKeysWith: { $1 })
        if let accessory, let openIndex { heights[ids[openIndex]] = rowHeight + accessory.detailHeight }
        self.grip = grip
        reorder = LineReorder(id: ids[index], ids: ids, heights: heights)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    private func move(_ translation: CGFloat) {
        guard var next = reorder else { return }
        let old = next.target
        next.translation = translation
        reorder = next
        if next.target != old { UISelectionFeedbackGenerator().selectionChanged() }
    }

    private func end(commits: Bool) {
        let finished = reorder
        withAnimation(reduceMotion ? nil : ReorderMotion.settle) {
            reorder = nil
            grip = nil
            if commits, let finished { place(from: finished.source, to: finished.target) }
        }
    }

    private func step(_ item: Item, by step: Int) {
        guard grip == nil, let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        place(from: index, to: index + step)
    }

    private func place(from source: Int, to target: Int) {
        guard source != target, items.indices.contains(source), items.indices.contains(target) else { return }
        items.insert(items.remove(at: source), at: target)
        onChange(items)
    }
}

/// 行の右端に置く、動かす操作とは別に押せる部品と、行のすぐ下に開く中身。
struct ReorderAccessory<Item> {
    /// 右端の部品の幅。ここでは行をつかめない
    let width: CGFloat
    let button: (Item) -> AnyView
    /// 中身を開いている行
    let openID: String?
    let detailHeight: CGFloat
    let detail: (Item) -> AnyView
}

enum ReorderListLayout {
    static let dotsWidth: CGFloat = 56
    /// これより短く触ってなぞったら、スクロールにする
    static let rowPressDuration: TimeInterval = 0.25
}

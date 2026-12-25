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
            .overlay {
                HStack(spacing: 0) {
                    handle(.dots).frame(width: ReorderListLayout.dotsWidth)
                    handle(.row)
                }
            }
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
        return HStack(spacing: 0) {
            GripDots(isLifted: isLifted)
                .frame(width: ReorderListLayout.dotsWidth)
            row(item)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.trailing, 20)
        .frame(height: rowHeight)
        .background {
            if isLifted {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Palette.banner)
                    .shadow(color: .black.opacity(0.3), radius: 10, y: 5)
                    .padding(.horizontal, 8)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label(item))
        .accessibilityIdentifier("並べ替え：\(label(item))")
        .accessibilityAction(named: "上へ移動") { step(item, by: -1) }
        .accessibilityAction(named: "下へ移動") { step(item, by: 1) }
        // 点と文字が別々に動いて見えないよう、行を1つのまとまりとして動かす
        .geometryGroup()
        .offset(y: reorder?.offset(of: item.id) ?? 0)
        // つかんだ行は指にぴったりつける。よける行だけ動きをつける
        .animation(isLifted || reduceMotion ? nil : .easeOut(duration: 0.18), value: reorder?.target)
        .zIndex(isLifted ? 1 : 0)
    }

    private func handle(_ grip: Grip) -> some View {
        DragHandle(
            pressDuration: grip == .dots ? 0 : ReorderListLayout.rowPressDuration,
            isExclusive: true,
            onBegin: { begin(grip, at: $0) },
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

    private func begin(_ grip: Grip, at y: CGFloat) {
        guard self.grip == nil, !items.isEmpty else { return }
        let index = min(max(Int(y / rowHeight), 0), items.count - 1)
        let ids = items.map(\.id)
        self.grip = grip
        reorder = LineReorder(
            id: ids[index], ids: ids, heights: Dictionary(ids.map { ($0, rowHeight) }, uniquingKeysWith: { $1 })
        )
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
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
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

enum ReorderListLayout {
    static let dotsWidth: CGFloat = 56
    /// これより短く触ってなぞったら、スクロールにする
    static let rowPressDuration: TimeInterval = 0.25
}

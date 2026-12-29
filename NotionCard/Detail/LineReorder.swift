import SwiftUI
import UIKit

/// つまんで並び替えるときの計算（issue #58）。画面から切り離してテストできるようにしている。
struct LineReorder: Equatable {
    /// 動かせる行のID（見えている順）
    let ids: [String]
    let heights: [CGFloat]
    /// つまんだ行の、`ids` の中での位置
    let source: Int
    /// 指が動いた距離（下が正）
    var translation: CGFloat = 0

    init?(id: String, ids: [String], heights: [String: CGFloat]) {
        guard let source = ids.firstIndex(of: id) else { return nil }
        self.ids = ids
        self.heights = ids.map { heights[$0] ?? 48 }
        self.source = source
    }

    var id: String { ids[source] }

    /// 動ける範囲（最初の行の上から、最後の行の下まで）に収めた距離。
    var offset: CGFloat {
        let up = heights[..<source].reduce(0, +)
        let down = heights[(source + 1)...].reduce(0, +)
        return min(max(translation, -up), down)
    }

    /// 離したら入る位置。動かしている行の端が、隣の行の真ん中を越えたら入れ替わる。
    var target: Int {
        var target = source
        var passed: CGFloat = 0
        if offset > 0 {
            for index in (source + 1)..<ids.count {
                guard offset > passed + heights[index] / 2 else { break }
                passed += heights[index]
                target = index
            }
        } else {
            for index in (0..<source).reversed() {
                guard -offset > passed + heights[index] / 2 else { break }
                passed += heights[index]
                target = index
            }
        }
        return target
    }

    /// 行をずらす量。つまんだ行は指についていき、間の行はよける。
    func offset(of id: String) -> CGFloat {
        guard let index = ids.firstIndex(of: id) else { return 0 }
        if index == source { return offset }
        if index > source, index <= target { return -heights[source] }
        if index < source, index >= target { return heights[source] }
        return 0
    }

    /// 動かした行の、本文での新しい場所（このIDの行の後ろ。nil なら先頭）。場所が変わらなければ `unchanged`。
    enum Destination: Equatable {
        case unchanged
        case after(String?)
    }

    func destination(in lineIDs: [String]) -> Destination {
        Self.destination(of: id, to: target, movable: ids, lineIDs: lineIDs)
    }

    /// - Parameters:
    ///   - movable: 動かせる行（見えている順）
    ///   - lineIDs: 本文の全部の行（チェック済みや、見せていない空の行も含む）
    static func destination(of id: String, to target: Int, movable: [String], lineIDs: [String]) -> Destination {
        guard let source = movable.firstIndex(of: id), source != target, movable.indices.contains(target) else { return .unchanged }
        let others = movable.filter { $0 != id }
        // 見えている1つ上の行のすぐ後ろ
        if target > 0 { return .after(others[target - 1]) }
        // いちばん上：見えている最初の行のすぐ前
        let rest = lineIDs.filter { $0 != id }
        guard let first = others.first, let index = rest.firstIndex(of: first) else { return .unchanged }
        return .after(index > 0 ? rest[index - 1] : nil)
    }
}

/// 行の高さを覚えておく入れ物。高さが変わっても画面は作り直さない。
@MainActor
final class RowHeights {
    var values: [String: CGFloat] = [:]
}

/// 並び替えのつまみ（6つの点）。触った瞬間に行をつかみ、画面の端まで持っていくと本文が流れる。
///
/// SwiftUIのジェスチャーだとスクロールに横取りされて途中で終わることがあるので、UIKitで受ける。
struct DragHandle: UIViewRepresentable {
    /// 読み上げに使う名前。nil なら読み上げの対象にしない（行のほうで読み上げる）
    var label: String?
    /// つかむまでに押し続ける時間
    var pressDuration: TimeInterval = 0
    /// つまんでいる間、シートを下げるなどのほかの操作を同時に効かせない
    var isExclusive = false
    /// つかんだ所の、上の端からの距離を渡す
    var onBegin: (CGFloat) -> Void
    /// つまんだ所からの距離（本文が流れた分も含む）
    var onMove: (CGFloat) -> Void
    /// 離したら true、途中でやめたら false
    var onEnd: (Bool) -> Void
    var onStep: (Int) -> Void = { _ in }
    /// つかむ前に離したとき
    var onTap: (() -> Void)?

    func makeUIView(context: Context) -> DragHandleView { DragHandleView() }

    func updateUIView(_ view: DragHandleView, context: Context) {
        view.onBegin = onBegin
        view.onMove = onMove
        view.onEnd = onEnd
        view.onTap = onTap
        view.pressDuration = pressDuration
        view.isExclusive = isExclusive
        guard let label else { return }
        view.isAccessibilityElement = true
        view.accessibilityLabel = "\(label)を並び替える"
        view.accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: "上へ移動") { _ in onStep(-1); return true },
            UIAccessibilityCustomAction(name: "下へ移動") { _ in onStep(1); return true },
        ]
    }

    static func dismantleUIView(_ view: DragHandleView, coordinator: ()) { view.stop() }
}

final class DragHandleView: UIView, UIGestureRecognizerDelegate {
    var onBegin: (CGFloat) -> Void = { _ in }
    var onMove: (CGFloat) -> Void = { _ in }
    var onEnd: (Bool) -> Void = { _ in }

    var onTap: (() -> Void)? {
        didSet { tap.isEnabled = onTap != nil }
    }

    var isExclusive = false
    var pressDuration: TimeInterval = 0 {
        didSet {
            guard pressDuration != oldValue else { return }
            press.minimumPressDuration = pressDuration
            // 長く押す形では、待っている間に動いたらスクロールに譲る
            press.allowableMovement = pressDuration > 0 ? 10 : .greatestFiniteMagnitude
        }
    }

    private let press = UILongPressGestureRecognizer()
    private let tap = UITapGestureRecognizer()
    private weak var scrollView: UIScrollView?
    private var start: CGPoint = .zero
    /// 上下に動かし始めたか
    private var isMovingVertically = false
    private var link: CADisplayLink?

    override init(frame: CGRect) {
        super.init(frame: frame)
        press.minimumPressDuration = 0
        press.allowableMovement = .greatestFiniteMagnitude
        press.delegate = self
        press.addTarget(self, action: #selector(pressed))
        addGestureRecognizer(press)
        tap.isEnabled = false
        tap.addTarget(self, action: #selector(tapped))
        addGestureRecognizer(tap)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) は使わない") }

    /// スクロールより先に受ける。長く押す形では、スクロールは待たせず、先に動いたほうを効かせる。
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        guard other is UIPanGestureRecognizer else { return false }
        return other.view is UIScrollView ? pressDuration == 0 : isExclusive
    }

    /// 画面の左端から右へなぞって戻る操作は、つまみの上でも効くようにする。
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        !isExclusive && other !== tap && !(other.view is UIScrollView)
    }

    @objc private func tapped() { onTap?() }

    @objc private func pressed() {
        switch press.state {
        case .began:
            scrollView = sequence(first: superview, next: { $0?.superview }).lazy.compactMap { $0 as? UIScrollView }.first
            start = press.location(in: scrollView)
            isMovingVertically = false
            onBegin(press.location(in: self).y)
            let link = CADisplayLink(target: self, selector: #selector(tick))
            link.add(to: .main, forMode: .common)
            self.link = link
        case .changed:
            let location = press.location(in: scrollView)
            // 横へなぞったら並び替えではない（前の画面へ戻る操作など）
            if abs(location.y - start.y) > 10 { isMovingVertically = true }
            if !isExclusive, !isMovingVertically, abs(location.x - start.x) > 24 {
                press.isEnabled = false
                press.isEnabled = true
                return
            }
            onMove(location.y - start.y)
        case .ended:
            stop()
            onEnd(true)
        case .cancelled, .failed:
            stop()
            onEnd(false)
        default:
            break
        }
    }

    func stop() {
        link?.invalidate()
        link = nil
    }

    /// 指が画面の上下の端に近いとき、本文を流す。
    @objc private func tick() {
        guard let scrollView else { return }
        let insets = scrollView.adjustedContentInset
        let y = press.location(in: scrollView).y - scrollView.contentOffset.y
        let step = Self.scrollStep(y: y, top: insets.top, bottom: scrollView.bounds.height - insets.bottom)
        guard step != 0 else { return }
        let lowest = -insets.top
        let highest = max(lowest, scrollView.contentSize.height + insets.bottom - scrollView.bounds.height)
        let next = min(max(scrollView.contentOffset.y + step, lowest), highest)
        guard next != scrollView.contentOffset.y else { return }
        scrollView.contentOffset.y = next
        onMove(press.location(in: scrollView).y - start.y)
    }

    /// 端から60ptの内側で、端に近いほど速く（1コマ最大10pt）。
    static func scrollStep(y: CGFloat, top: CGFloat, bottom: CGFloat) -> CGFloat {
        let edge: CGFloat = 60
        guard bottom - top > edge * 2 else { return 0 }
        if y < top + edge { return -10 * min((top + edge - y) / edge, 1) }
        if y > bottom - edge { return 10 * min((y - (bottom - edge)) / edge, 1) }
        return 0
    }
}

/// つまみの見た目。
struct GripDots: View {
    var isLifted: Bool

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<2, id: \.self) { _ in
                VStack(spacing: 4) {
                    ForEach(0..<3, id: \.self) { _ in
                        Circle().frame(width: 3.4, height: 3.4)
                    }
                }
            }
        }
        .foregroundStyle(isLifted ? Palette.text : Palette.faint)
        .accessibilityHidden(true)
    }
}

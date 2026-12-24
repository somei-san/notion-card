import SwiftUI
import UIKit

/// スクロールする画面の下の余白を、キーボードとその上のバーの実際の高さに合わせる。
///
/// SwiftUIの自動の余白は、ほかの行へ移ったりバーの高さが変わったりすると、
/// `inputAccessoryView` の高さを二重に数えたり、前の高さのままにしたりする（iOS 27.2 で確認）。
struct KeyboardInset: ViewModifier {
    /// 画面の下端から、キーボードとその上のバーの上端までの高さ。どちらも無ければ0
    @State private var height: CGFloat = 0
    @State private var homeBar: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .safeAreaPadding(.bottom, max(0, height - homeBar))
            .ignoresSafeArea(.keyboard, edges: .bottom)
            .background {
                KeyboardHeightReader { height, homeBar in
                    self.height = height
                    self.homeBar = homeBar
                }
                .ignoresSafeArea()
            }
    }
}

private struct KeyboardHeightReader: UIViewRepresentable {
    var onChange: (_ height: CGFloat, _ homeBar: CGFloat) -> Void

    func makeUIView(context: Context) -> KeyboardHeightView { KeyboardHeightView() }

    func updateUIView(_ view: KeyboardHeightView, context: Context) { view.onChange = onChange }
}

final class KeyboardHeightView: UIView {
    var onChange: ((_ height: CGFloat, _ homeBar: CGFloat) -> Void)?
    /// keyboardLayoutGuide の高さを測るためのビュー。上端を付けてあるので、キーボードが動くたびに layoutSubviews が呼ばれる
    private let probe = UIView()
    private weak var bar: InputBarView?
    private var reported: [CGFloat] = []
    /// 指でキーボードを下げ始める前の、キーボードの高さ。閉じるか元の高さへ戻るとnil
    private var heightBeforePull: CGFloat?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        keyboardLayoutGuide.usesBottomSafeArea = false
        probe.isHidden = true
        probe.translatesAutoresizingMaskIntoConstraints = false
        addSubview(probe)
        NSLayoutConstraint.activate([
            probe.topAnchor.constraint(equalTo: keyboardLayoutGuide.topAnchor),
            probe.bottomAnchor.constraint(equalTo: bottomAnchor),
            probe.leadingAnchor.constraint(equalTo: leadingAnchor),
            probe.widthAnchor.constraint(equalToConstant: 1),
        ])
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(barDidLayout), name: InputBarView.didLayout, object: nil)
        center.addObserver(self, selector: #selector(keyboardDidMove), name: UIResponder.keyboardDidChangeFrameNotification, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        report()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // 画面から外れている間はキーボードの高さを測れないので、戻ったときに測り直す
        if window != nil { report() }
    }

    @objc private func barDidLayout(_ notification: Notification) {
        bar = notification.object as? InputBarView
        report()
    }

    @objc private func keyboardDidMove() { report() }

    /// 画面の下端から、キーボードとその上のバーの上端までの高さ。
    /// 本文の行を書いている間はバーの位置から測る。バーの高さが変わったあと、keyboardLayoutGuide は実際と違う高さを返すことがある。
    private var height: CGFloat {
        guard let window, let bar, let barWindow = bar.window, bar.field?.isFirstResponder == true else {
            return max(0, probe.frame.height)
        }
        let top = barWindow.convert(bar.convert(bar.bounds, to: nil), to: window.screen.coordinateSpace).minY
        let bottom = window.convert(convert(bounds, to: nil), to: window.screen.coordinateSpace).maxY
        return max(0, bottom - top)
    }

    /// 高さを測り直し、変わっていれば `onChange` に知らせる。
    private func report() {
        // 余白をキーボードと同じ速さで動かす
        let duration = UIView.inheritedAnimationDuration
        // 画面の更新やバーの配置の途中で呼ばれるので、それが終わってから測る
        DispatchQueue.main.async { [weak self] in
            guard let self, let window else { return }
            let values = [height, window.safeAreaInsets.bottom]
            guard values != reported else { return }
            let oldHeight = reported.first ?? 0
            let isNarrower = values[0] > oldHeight
            let field = bar?.field.flatMap { $0.isFirstResponder ? $0 : nil }
            if field == nil {
                heightBeforePull = nil
            } else if !isNarrower, heightBeforePull == nil, field?.enclosingScroll?.isTracking == true {
                heightBeforePull = oldHeight
            }
            let isReturning = heightBeforePull != nil
            if let before = heightBeforePull, values[0] >= before { heightBeforePull = nil }
            reported = values
            withAnimation(duration > 0 ? .easeOut(duration: duration) : nil) {
                self.onChange?(values[0], values[1])
            }
            // 下げかけたキーボードが戻るだけのときは、読んでいる場所からカーソルの行へスクロールさせない
            if isNarrower, !isReturning { field?.revealCursor() }
        }
    }
}

import SwiftUI
import UIKit

/// 文の中のコードの見た目：赤い等幅の文字を、灰色の角丸で囲む（docs/editing.md 2.10）。
///
/// `.backgroundColor` は四角くしか塗れないので、文字の後ろに自分で描く。
enum CodeBox {
    /// 囲みの色。太字などの境目で囲みが分かれないように、いつも同じものを使う
    static let color = UIColor(Palette.inlineCodeBackground)
    /// 文字の左右に付ける余白
    static let padding: CGFloat = 3
    /// 隣の文字との間を空ける幅
    static let spacing: CGFloat = 5
    static let cornerRadius: CGFloat = 5

    /// 囲みが隣の文字に重ならないように、前後の文字との間を空ける。
    static func addSpacing(to storage: NSTextStorage) {
        let whole = NSRange(location: 0, length: storage.length)
        let string = storage.string as NSString
        for range in ranges(in: storage) {
            for location in [range.location - 1, NSMaxRange(range) - 1] where NSLocationInRange(location, whole) {
                storage.addAttribute(.kern, value: spacing, range: string.rangeOfComposedCharacterSequence(at: location))
            }
        }
    }

    /// 囲む文字の範囲。太字などの境目では分けず、続いていれば1つにする。
    static func ranges(in string: NSAttributedString) -> [NSRange] {
        var result: [NSRange] = []
        string.enumerateAttribute(.codeBox, in: NSRange(location: 0, length: string.length)) { value, range, _ in
            if value != nil { result.append(range) }
        }
        return result
    }
}

extension NSAttributedString.Key {
    /// インラインコードの囲みの色
    static let codeBox = NSAttributedString.Key("NotionCardCodeBox")
}

extension LineUITextView {
    /// 文字の後ろに、コードの囲みを描く。
    func drawCodeBoxes() {
        let ranges = CodeBox.ranges(in: textStorage)
        guard !ranges.isEmpty else {
            codeBoxes.forEach { $0.removeFromSuperlayer() }
            codeBoxes = []
            return
        }
        var boxes: [(rect: CGRect, color: UIColor)] = []
        for range in ranges {
            guard let color = textStorage.attribute(.codeBox, at: range.location, effectiveRange: nil) as? UIColor,
                  let layoutManager = textLayoutManager, let content = layoutManager.textContentManager,
                  let start = content.location(content.documentRange.location, offsetBy: range.location),
                  let end = content.location(start, offsetBy: range.length),
                  let textRange = NSTextRange(location: start, end: end)
            else { continue }
            layoutManager.ensureLayout(for: textRange)
            let font = textStorage.attribute(.font, at: range.location, effectiveRange: nil) as? UIFont ?? .systemFont(ofSize: 16)
            var lines: [CGRect] = []
            layoutManager.enumerateTextSegments(in: textRange, type: .standard, options: [.rangeNotRequired]) { _, frame, baseline, _ in
                // 行の高さは行間や隣の大きい文字も含むので、文字の高さに合わせる
                let top = frame.minY + baseline - font.ascender
                let line = CGRect(x: frame.minX, y: top, width: frame.width, height: font.ascender - font.descender)
                // 太字などの境目で分かれた分は、1つの囲みにする
                if let last = lines.last, abs(last.midY - line.midY) < 4, abs(last.maxX - line.minX) < 2 {
                    lines[lines.count - 1] = last.union(line)
                } else {
                    lines.append(line)
                }
                return true
            }
            for (index, line) in lines.enumerated() {
                var rect = line.offsetBy(dx: textContainerInset.left, dy: textContainerInset.top)
                if index == lines.count - 1 { rect.size.width -= CodeBox.spacing }
                boxes.append((rect.insetBy(dx: -CodeBox.padding, dy: -1.5), color))
            }
        }
        while codeBoxes.count < boxes.count {
            let box = CALayer()
            box.cornerRadius = CodeBox.cornerRadius
            layer.insertSublayer(box, at: 0)
            codeBoxes.append(box)
        }
        while codeBoxes.count > boxes.count { codeBoxes.removeLast().removeFromSuperlayer() }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (layer, box) in zip(codeBoxes, boxes) {
            layer.frame = box.rect
            layer.backgroundColor = box.color.resolvedColor(with: traitCollection).cgColor
        }
        CATransaction.commit()
    }
}

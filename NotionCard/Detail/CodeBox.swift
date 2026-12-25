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

    /// `addSpacing` で空けた幅を、iOSがその文字の範囲にどれだけ含めるか。
    ///
    /// 全部を含める版と、隣の文字と半分ずつ分ける版（iOS 27）があり、行の最後の文字だけ違う扱いのこともあるので、
    /// 短い文字を並べてみて測る。
    static let included: (inLine: CGFloat, atLineEnd: CGFloat) = {
        func width(kern: CGFloat, followed: Bool) -> CGFloat {
            let font = UIFont.systemFont(ofSize: 16)
            let string = NSMutableAttributedString(string: followed ? "ああ" : "あ", attributes: [.font: font])
            string.addAttribute(.kern, value: kern, range: NSRange(location: 0, length: 1))
            let content = NSTextContentStorage()
            let layoutManager = NSTextLayoutManager()
            layoutManager.textContainer = NSTextContainer(size: CGSize(width: 1000, height: 1000))
            content.addTextLayoutManager(layoutManager)
            content.textStorage?.setAttributedString(string)
            return layoutManager.segments(of: NSRange(location: 0, length: 1)).first?.frame.width ?? 0
        }
        func included(followed: Bool) -> CGFloat {
            min(max(width(kern: spacing, followed: followed) - width(kern: 0, followed: followed), 0), spacing)
        }
        return (included(followed: true), included(followed: false))
    }()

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

private extension NSTextLayoutManager {
    /// 文字の範囲が占める場所。行や書式の境目ごとに分かれる。
    func segments(of range: NSRange) -> [(frame: CGRect, baseline: CGFloat)] {
        guard let content = textContentManager,
              let start = content.location(content.documentRange.location, offsetBy: range.location),
              let end = content.location(start, offsetBy: range.length),
              let textRange = NSTextRange(location: start, end: end)
        else { return [] }
        ensureLayout(for: textRange)
        var result: [(frame: CGRect, baseline: CGFloat)] = []
        enumerateTextSegments(in: textRange, type: .standard, options: [.rangeNotRequired]) { _, frame, baseline, _ in
            result.append((frame, baseline))
            return true
        }
        return result
    }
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
                  let layoutManager = textLayoutManager
            else { continue }
            let font = textStorage.attribute(.font, at: range.location, effectiveRange: nil) as? UIFont ?? .systemFont(ofSize: 16)
            var lines: [CGRect] = []
            for (frame, baseline) in layoutManager.segments(of: range) {
                // 行の高さは行間や隣の大きい文字も含むので、文字の高さに合わせる
                let top = frame.minY + baseline - font.ascender
                let line = CGRect(x: frame.minX, y: top, width: frame.width, height: font.ascender - font.descender)
                // 太字などの境目で分かれた分や、同じ場所で2回返ってきた分は、1つの囲みにする
                if let last = lines.last, abs(last.midY - line.midY) < 4, line.minX - last.maxX < 2 {
                    lines[lines.count - 1] = last.union(line)
                } else {
                    lines.append(line)
                }
            }
            // 前後の文字が同じ行に続いているか
            func continues(_ location: Int, beside line: CGRect?) -> Bool {
                guard let line, location >= 0, location < textStorage.length else { return false }
                let string = textStorage.string as NSString
                let character = string.rangeOfComposedCharacterSequence(at: location)
                guard string.rangeOfCharacter(from: .newlines, range: character).location == NSNotFound else { return false }
                return layoutManager.segments(of: character).contains { $0.frame.minY < line.midY && line.midY < $0.frame.maxY }
            }
            let followsText = continues(range.location - 1, beside: lines.first)
            let precedesText = continues(NSMaxRange(range), beside: lines.last)
            for (index, line) in lines.enumerated() {
                var rect = line.offsetBy(dx: textContainerInset.left, dy: textContainerInset.top)
                // 隣の文字との間を空けた分は、囲みに入れない
                if index == 0, followsText {
                    let extra = CodeBox.spacing - CodeBox.included.inLine
                    rect.origin.x += extra
                    rect.size.width -= extra
                }
                if index == lines.count - 1 {
                    rect.size.width -= precedesText ? CodeBox.included.inLine : CodeBox.included.atLineEnd
                }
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

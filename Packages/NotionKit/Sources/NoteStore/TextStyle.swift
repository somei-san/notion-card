import Foundation
import NotionKit

/// 文字の装飾（太字、リンクなど）。Notionのリッチテキスト1件に付くものと同じ（issue #18）。
public struct TextStyle: Codable, Equatable, Hashable, Sendable {
    public var bold = false
    public var italic = false
    public var strikethrough = false
    public var underline = false
    public var code = false
    public var color: NotionColor = .default
    /// リンクの開く先
    public var link: String?

    public init(
        bold: Bool = false, italic: Bool = false, strikethrough: Bool = false, underline: Bool = false,
        code: Bool = false, color: NotionColor = .default, link: String? = nil
    ) {
        self.bold = bold
        self.italic = italic
        self.strikethrough = strikethrough
        self.underline = underline
        self.code = code
        self.color = color
        self.link = link
    }

    /// Notionから読んだ装飾。アプリで書き戻せないものなら nil。
    init?(_ text: RichText) {
        // Notionの中のページへのリンクは `/…` の形で返り、そのままでは送り返せない
        if let href = text.href, !LinkText.isAbsolute(href) { return nil }
        let a = text.annotations
        self.init(bold: a.bold, italic: a.italic, strikethrough: a.strikethrough, underline: a.underline,
                  code: a.code, color: a.color, link: text.date == nil ? text.href : nil)
    }

    public static let plain = TextStyle()

    public var isPlain: Bool { self == .plain }

    var annotations: [String: Any] {
        ["bold": bold, "italic": italic, "strikethrough": strikethrough,
         "underline": underline, "code": code, "color": color.rawValue]
    }
}

/// 同じ装飾が続く範囲。長さは文字数（Character）で数える。
public struct StyleRun: Codable, Equatable, Hashable, Sendable {
    public var length: Int
    public var style: TextStyle

    public init(length: Int, style: TextStyle) {
        self.length = length
        self.style = style
    }
}

/// リンクの文字と開く先の判定。
public enum LinkText {
    /// 入れてもらった文字から、リンクの開く先を作る。`https://` は省ける。URLにならなければ nil。
    public static func url(from input: String) -> String? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if isURL(text) { return text }
        guard !text.contains("://"), text.contains("."), !text.hasSuffix(".") else { return nil }
        let link = "https://" + text
        return isURL(link) ? link : nil
    }

    static func isAbsolute(_ link: String) -> Bool {
        guard let colon = link.firstIndex(of: ":") else { return false }
        return colon > link.startIndex && link[..<colon].allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "+-.".contains($0)) }
    }

    /// URLとして開ける文字か（書いている途中の `https://` だけのものなどは false）。
    static func isURL(_ text: String) -> Bool {
        let lower = text.lowercased()
        guard let scheme = ["https://", "http://"].first(where: lower.hasPrefix) else { return false }
        let rest = text.dropFirst(scheme.count)
        guard let first = rest.first, !"/?#".contains(first), !rest.contains(where: \.isWhitespace) else { return false }
        return URL(string: text) != nil
    }

    /// URLに使う文字か。URLのすぐ後ろに打ったとき、URLの続きとみるかに使う。
    static func isURLCharacter(_ character: Character) -> Bool {
        character.isASCII && !character.isWhitespace && !"<>\"".contains(character)
    }

    /// Notionは、送ったURLの末尾に `/` を足すなど、書き方をそろえて返すことがある。それを同じとみるための形。
    static func canonical(_ link: String) -> String {
        var result = link.removingPercentEncoding ?? link
        if result.hasSuffix("/") { result.removeLast() }
        guard let start = result.range(of: "://")?.upperBound else { return result }
        let end = result[start...].firstIndex { "/?#".contains($0) } ?? result.endIndex
        return result[..<end].lowercased() + result[end...]
    }

    /// 見えている文字が、開く先のURLそのままか（名前の付いたリンクなら false）。
    static func isBare(_ text: String, link: String) -> Bool {
        canonical(text) == canonical(link)
    }
}

/// 文字を書き換えたときの、装飾の付け直し。1文字ごとの装飾の並びで考える。
enum StyledText {
    static func expand(_ runs: [StyleRun], count: Int) -> [TextStyle] {
        var styles = runs.flatMap { Array(repeating: $0.style, count: max($0.length, 0)) }
        if styles.count < count { styles += Array(repeating: .plain, count: count - styles.count) }
        return Array(styles.prefix(count))
    }

    /// 隣どうしが同じならまとめる。装飾が無ければ空。
    static func runs(_ styles: [TextStyle]) -> [StyleRun] {
        guard styles.contains(where: { !$0.isPlain }) else { return [] }
        var result: [StyleRun] = []
        for style in styles {
            if result.last?.style == style {
                result[result.count - 1].length += 1
            } else {
                result.append(StyleRun(length: 1, style: style))
            }
        }
        return result
    }

    /// `position` に打った文字に付く装飾。前の文字と同じにする。
    /// リンクとコードは、その途中に打ったときだけ続ける（すぐ後ろに打った文字まで広がらないように）。
    static func insertionStyle(_ styles: [TextStyle], at position: Int) -> TextStyle {
        guard position > 0, position <= styles.count else { return .plain }
        var style = styles[position - 1]
        let next = position < styles.count ? styles[position] : .plain
        if style.link != next.link { style.link = nil }
        if style.code != next.code { style.code = false }
        return style
    }

    /// 文字を `old` から `new` に書き換えたときの装飾。変わった範囲は、前後の同じ文字を除いて求める。
    static func replacing(_ old: [Character], _ styles: [TextStyle], with new: [Character]) -> [TextStyle] {
        guard styles.contains(where: { !$0.isPlain }) else { return Array(repeating: .plain, count: new.count) }
        var start = 0
        while start < old.count, start < new.count, old[start] == new[start] { start += 1 }
        var tail = 0
        while tail < old.count - start, tail < new.count - start,
              old[old.count - 1 - tail] == new[new.count - 1 - tail] { tail += 1 }
        let removed = styles[start ..< old.count - tail]
        let inserted = new[start ..< new.count - tail]

        var style: TextStyle
        if let first = removed.first {
            // 選んで打ち直した文字は、選んだ先頭の文字と同じ。リンクは、選んだ範囲が同じリンクの中のときだけ残す
            style = first
            if !removed.allSatisfy({ $0.link == first.link }) { style.link = nil }
        } else {
            style = insertionStyle(styles, at: start)
            // URLそのままのリンクの末尾に続けて打ったら、URLの続き
            if style.link == nil, start > 0, let link = styles[start - 1].link, inserted.allSatisfy(LinkText.isURLCharacter),
               bareLinks(old, styles).contains(link) {
                style = styles[start - 1]
            }
        }
        var result = Array(styles[..<start])
        result += Array(repeating: style, count: inserted.count)
        result += styles[(old.count - tail)...]
        return followingURLs(new, result, bare: bareLinks(old, styles))
    }

    /// 見えている文字がURLそのままのリンク。
    static func bareLinks(_ text: [Character], _ styles: [TextStyle]) -> Set<String> {
        Set(linkRanges(styles).compactMap { LinkText.isBare(String(text[$0.range]), link: $0.link) ? $0.link : nil })
    }

    /// URLそのままだったリンクの開く先を、書き換えた文字にそろえる。URLでなくなったらリンクを外す。
    /// 途中に空白が入ったら、空白の前までをリンクにする。
    static func followingURLs(_ text: [Character], _ styles: [TextStyle], bare: Set<String>) -> [TextStyle] {
        guard !bare.isEmpty else { return styles }
        var result = styles
        for (link, range) in linkRanges(styles) where bare.contains(link) {
            let end = text[range].firstIndex(where: \.isWhitespace) ?? range.upperBound
            let shown = String(text[range.lowerBound ..< end])
            if end == range.upperBound, LinkText.isBare(shown, link: link) { continue }
            let newLink = LinkText.isURL(shown) ? shown : nil
            for index in range { result[index].link = index < end ? newLink : nil }
        }
        return result
    }

    static func linkRanges(_ styles: [TextStyle]) -> [(link: String, range: Range<Int>)] {
        var result: [(link: String, range: Range<Int>)] = []
        for (index, style) in styles.enumerated() {
            guard let link = style.link else { continue }
            if let last = result.last, last.link == link, last.range.upperBound == index {
                result[result.count - 1].range = last.range.lowerBound ..< index + 1
            } else {
                result.append((link, index ..< index + 1))
            }
        }
        return result
    }
}

// MARK: - 装飾を残したまま書き換える

extension EditableBlock {
    private var characterStyles: [TextStyle] { StyledText.expand(runs, count: text.count) }

    private init(kind: Kind, characters: [Character], styles: [TextStyle], checked: Bool, box: Box) {
        // 日付はリンクにできない（Notionが受け取らない）
        var styles = styles
        for (index, character) in characters.enumerated() where styles[index].link != nil && DateMention(token: character) != nil {
            styles[index].link = nil
        }
        self.init(kind: kind, text: String(characters), checked: checked, runs: StyledText.runs(styles), box: box)
    }

    /// 文字を書き換えたもの。変わっていない文字の装飾は残す。
    public func replacingText(with newText: String) -> EditableBlock {
        guard !runs.isEmpty else { return EditableBlock(kind: kind, text: newText, checked: checked, runs: [], box: box) }
        let new = Array(newText)
        return EditableBlock(kind: kind, characters: new,
                             styles: StyledText.replacing(Array(text), characterStyles, with: new), checked: checked, box: box)
    }

    /// その位置（文字数）に打つ文字に付く装飾。
    public func insertionStyle(at position: Int) -> TextStyle {
        runs.isEmpty ? .plain : StyledText.insertionStyle(characterStyles, at: position)
    }

    /// その範囲（文字数）に共通する装飾。一部の文字にだけ付いているものは、付いていないことにする。
    public func commonStyle(in range: Range<Int>) -> TextStyle {
        let styles = characterStyles[range.clamped(to: 0 ..< text.count)]
        guard var common = styles.first else { return .plain }
        for style in styles.dropFirst() {
            common.bold = common.bold && style.bold
            common.italic = common.italic && style.italic
            common.strikethrough = common.strikethrough && style.strikethrough
            common.underline = common.underline && style.underline
            common.code = common.code && style.code
            if common.color != style.color { common.color = .default }
            if common.link != style.link { common.link = nil }
        }
        return common
    }

    /// その範囲（文字数）の装飾を変えたもの。文字は変わらない。
    public func restyled(in range: Range<Int>, _ change: (inout TextStyle) -> Void) -> EditableBlock {
        var styles = characterStyles
        for index in range.clamped(to: 0 ..< styles.count) { change(&styles[index]) }
        return EditableBlock(kind: kind, characters: Array(text), styles: styles, checked: checked, box: box)
    }

    /// 種類だけを変えたもの。コードにするときは、装飾と日付をただの文字にする。
    public func converted(to kind: Kind) -> EditableBlock {
        if kind == self.kind { return self }
        if kind == .code { return EditableBlock(kind: .code, text: plainText) }
        return EditableBlock(kind: kind, text: text, checked: checked, runs: runs)
    }

    /// 文字の一部だけにしたもの。URLそのままのリンクを途中で切ったら、開く先も残った文字にそろえる。
    public func slice(_ range: Range<Int>) -> EditableBlock {
        let characters = Array(text)
        let styles = characterStyles
        let range = range.clamped(to: 0 ..< characters.count)
        let part = Array(characters[range])
        return EditableBlock(
            kind: kind, characters: part,
            styles: StyledText.followingURLs(part, Array(styles[range]), bare: StyledText.bareLinks(characters, styles)),
            checked: checked, box: box
        )
    }

    /// 後ろに `other` の文字をつなげたもの。
    public func appending(_ other: EditableBlock) -> EditableBlock {
        EditableBlock(kind: kind, characters: Array(text + other.text),
                      styles: characterStyles + other.characterStyles, checked: checked, box: box)
    }

    /// 同じ内容か。Notionがリンクや絵文字の書き方をそろえただけの違いは、同じとみる。
    public func isSameContent(as other: EditableBlock) -> Bool {
        func canonical(_ block: EditableBlock) -> EditableBlock {
            var block = block.withCanonicalEmoji
            for index in block.runs.indices {
                block.runs[index].style.link = block.runs[index].style.link.map(LinkText.canonical)
            }
            return block
        }
        return self == other || canonical(self) == canonical(other)
    }

    /// 装飾と日付の境目で分けたもの。
    public func pieces() -> [(segment: DateMention.Segment, style: TextStyle)] {
        guard !runs.isEmpty else { return DateMention.segments(of: text).map { ($0, .plain) } }
        var rest = Array(text)[...]
        return runs.flatMap { run -> [(segment: DateMention.Segment, style: TextStyle)] in
            let part = String(rest.prefix(run.length))
            rest = rest.dropFirst(run.length)
            return DateMention.segments(of: part).map { ($0, run.style) }
        }
    }
}

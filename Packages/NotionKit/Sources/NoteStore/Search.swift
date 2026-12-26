import Foundation

/// 検索の1件。
public struct SearchResult: Identifiable, Hashable, Sendable {
    public var id: String { note.id }
    public let note: NoteSummary
    /// 本文の中で見つかった行（タイトルだけに見つかったときは nil）。
    public let snippet: String?
    /// タイトルと `snippet` の中で見つかった所（UTF-16の位置）。
    public let titleHits: [Range<Int>]
    public let snippetHits: [Range<Int>]
    /// 打ち間違いなどを補って見つけた（「近い言葉」として分けて出す）。
    public let isNear: Bool
}

/// 探す対象の1ノート。
struct SearchDocument: Sendable {
    let id: String
    let title: String
    let body: String
}

/// 見つかった1ノート。
struct SearchMatch: Equatable, Sendable {
    let id: String
    let tier: Int
    let titleHits: [Range<Int>]
    let snippet: String?
    let snippetHits: [Range<Int>]
}

/// ひらがな・カタカナ・漢字の読みと、少しの打ち間違いを気にせずに探す（仕様4.10）。
///
/// 読みを付けるのに時間がかかるので、変わっていないノートの分は覚えておく。
/// その間も保存や同期を待たせないよう、`NoteStore` とは別の actor にする。
actor SearchIndex {
    /// 近い言葉で見つけたノートを出す数の上限
    static let nearLimit = 20

    private struct Entry {
        let title: String
        let body: String
        /// 最初の行がタイトル
        let lines: [SearchLine]
    }

    private let reader: SearchReading.Reader
    private var entries: [String: Entry] = [:]

    init(reader: @escaping SearchReading.Reader = SearchReading.system) {
        self.reader = reader
    }

    func prepare(_ documents: [SearchDocument]) {
        var updated: [String: Entry] = [:]
        for document in documents {
            if Task.isCancelled {
                // 途中までの分も残し、次はその続きから作る
                entries.merge(updated) { $1 }
                return
            }
            if let entry = entries[document.id], entry.title == document.title, entry.body == document.body {
                updated[document.id] = entry
            } else {
                let lines = SearchLine.lines(title: document.title, body: document.body, reader: reader)
                updated[document.id] = Entry(title: document.title, body: document.body, lines: lines)
            }
        }
        entries = updated
    }

    /// よく合う順に返す。同じくらい合うものは `documents` の順のまま。
    func matches(_ documents: [SearchDocument], query: String, limit: Int) -> [SearchMatch] {
        let variants = SearchQuery.variants(query).map { variant in
            (terms: variant.words.compactMap { SearchTerm($0, reader: reader) }, minimumTier: variant.minimumTier)
        }
        guard !variants.isEmpty, variants.allSatisfy({ !$0.terms.isEmpty }) else { return [] }
        prepare(documents)
        var found: [SearchMatch] = []
        for document in documents {
            if Task.isCancelled { return [] }
            guard let entry = entries[document.id] else { continue }
            let best = variants
                .compactMap { Self.match(entry.lines, terms: $0.terms, id: document.id, minimumTier: $0.minimumTier) }
                .min { $0.tier < $1.tier }
            if let best { found.append(best) }
        }
        let sorted = found.enumerated()
            .sorted { ($0.element.tier, $0.offset) < ($1.element.tier, $1.offset) }
            .map(\.element)
        let near = sorted.filter { $0.tier >= SearchTier.near }.prefix(Self.nearLimit)
        return Array((sorted.filter { $0.tier < SearchTier.near } + near).prefix(limit))
    }

    /// すべての語が見つかったときだけ返す。
    private static func match(_ lines: [SearchLine], terms: [SearchTerm], id: String, minimumTier: Int) -> SearchMatch? {
        var tier = minimumTier
        var hits: [[Int: [Range<Int>]]] = []
        for term in terms {
            guard let found = term.find(in: lines) else { return nil }
            tier = max(tier, found.tier)
            hits.append(found.hits)
        }
        // 本文は、先に打った語が見つかった行を1つだけ出す
        let bodyLine = hits.lazy.compactMap { $0.keys.filter { $0 > 0 }.min() }.first
        let snippet = bodyLine.map { line in
            SearchQuery.snippet(of: lines[line].text, hits: hits.flatMap { $0[line] ?? [] })
        }
        return SearchMatch(
            id: id, tier: tier, titleHits: hits.flatMap { $0[0] ?? [] },
            snippet: snippet?.text, snippetHits: snippet?.hits ?? []
        )
    }
}

/// どのくらい合っているか。小さいほどよく合う。
enum SearchTier {
    /// 打ったとおり
    static let exact = 0
    /// かな・カナ・読みをそろえると合う
    static let folded = 1
    /// 「の」の前と後ろに分けると合う
    static let split = 2
    /// 近い言葉。打ち間違いの数だけ足す
    static let near = 3
}

/// 検索語の扱い。
enum SearchQuery {
    /// 空白（全角も）で区切る。
    static func words(_ query: String) -> [String] {
        query.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// 探し方。「展示会のレイアウト」は、「展示会」と「レイアウト」に分けても探す。
    static func variants(_ query: String) -> [(words: [String], minimumTier: Int)] {
        let words = words(query)
        guard !words.isEmpty else { return [] }
        let split = words.flatMap { word -> [String] in
            let parts = word.split(separator: "の", omittingEmptySubsequences: false)
            return parts.allSatisfy { $0.count >= 2 } ? parts.map(String.init) : [word]
        }
        return split == words ? [(words, SearchTier.exact)] : [(words, SearchTier.exact), (split, SearchTier.split)]
    }

    /// 長い行は、最初に見つかった所の前後だけにする。
    static func snippet(of line: String, hits: [Range<Int>], maxLength: Int = 60) -> (text: String, hits: [Range<Int>]) {
        guard line.count > maxLength, let first = hits.map(\.lowerBound).min() else { return (line, hits) }
        let hit = String.Index(utf16Offset: first, in: line)
        let begin = line.index(hit, offsetBy: -maxLength / 3, limitedBy: line.startIndex) ?? line.startIndex
        let end = line.index(begin, offsetBy: maxLength, limitedBy: line.endIndex) ?? line.endIndex
        let prefix = begin > line.startIndex ? "…" : ""
        let shown = begin.utf16Offset(in: line) ..< end.utf16Offset(in: line)
        let shift = prefix.utf16.count - shown.lowerBound
        return (
            prefix + line[begin..<end] + (end < line.endIndex ? "…" : ""),
            hits.map { $0.clamped(to: shown) }.filter { !$0.isEmpty }.map { $0.lowerBound + shift ..< $0.upperBound + shift }
        )
    }
}

/// 1文字ずつ表記をそろえた文字列と、元の文字の位置（UTF-16）。
struct FoldedText: Sendable {
    private(set) var scalars: [UInt32] = []
    private(set) var ranges: [Range<Int32>] = []

    init() {}

    init(_ text: String) {
        var offset = 0
        for character in text {
            let end = offset + character.utf16.count
            append(character, range: offset..<end)
            offset = end
        }
    }

    mutating func append(_ character: Character, range: Range<Int>) {
        for scalar in Self.fold(character) {
            scalars.append(scalar)
            ranges.append(Int32(range.lowerBound) ..< Int32(range.upperBound))
        }
    }

    /// `position` 番目から `count` 文字の、元の文字での範囲。
    func source(_ range: Range<Int>) -> Range<Int> {
        Int(ranges[range.lowerBound].lowerBound) ..< Int(ranges[range.upperBound - 1].upperBound)
    }

    /// `pattern` がそのまま出てくる所を全部。
    func occurrences(of pattern: [UInt32]) -> [Range<Int>] {
        guard let first = pattern.first, scalars.count >= pattern.count else { return [] }
        var found: [Range<Int>] = []
        var start = 0
        while start <= scalars.count - pattern.count {
            if scalars[start] == first, scalars[start ..< start + pattern.count].elementsEqual(pattern) {
                found.append(start ..< start + pattern.count)
                start += pattern.count
            } else {
                start += 1
            }
        }
        return found
    }

    /// `pattern` にいちばん近い所。違い（足りない・余計・別の文字）が `maxErrors` 文字までのとき。
    func nearest(to pattern: [UInt32], maxErrors: Int) -> (range: Range<Int>, errors: Int)? {
        var best: (range: Range<Int>, errors: Int)?
        // errors[i]：pattern の先頭 i+1 文字を、いま見ている文字で終わる部分に合わせたときの違い。starts はその部分の始まり
        var errors = Array(1 ... pattern.count)
        var starts = [Int](repeating: 0, count: pattern.count)
        for position in scalars.indices {
            var diagonal = (errors: 0, start: position)
            var above = (errors: 0, start: position + 1)
            for index in pattern.indices {
                let left = (errors: errors[index], start: starts[index])
                var next = (errors: diagonal.errors + (scalars[position] == pattern[index] ? 0 : 1), start: diagonal.start)
                if left.errors + 1 < next.errors { next = (left.errors + 1, left.start) }
                if above.errors + 1 < next.errors { next = (above.errors + 1, above.start) }
                errors[index] = next.errors
                starts[index] = next.start
                diagonal = left
                above = next
            }
            if above.errors <= maxErrors, above.start <= position, above.errors < best?.errors ?? .max {
                best = (above.start ..< position + 1, above.errors)
            }
        }
        return best
    }

    /// 大文字と小文字、全角と半角、ひらがなとカタカナ、小さいかなをそろえ、伸ばす音は無いものとする。
    static func fold(_ character: Character) -> [UInt32] {
        let scalars = character.unicodeScalars
        if scalars.count == 1, let value = scalars.first?.value {
            switch value {
            case 0x41 ... 0x5A: return [value + 0x20]
            case 0 ..< 0x80, 0x4E00 ... 0x9FFF: return [value]
            case 0x3041 ... 0x3096, 0x30A1 ... 0x30FC: return kana(value).map { [$0] } ?? []
            default: break
            }
        }
        return String(character).precomposedStringWithCompatibilityMapping.lowercased()
            .unicodeScalars.compactMap { kana($0.value) }
    }

    private static func kana(_ value: UInt32) -> UInt32? {
        switch value {
        case 0x30FC: nil // ー
        case 0x3041 ... 0x3096: kana(value + 0x60) // ひらがな
        case 0x30A1, 0x30A3, 0x30A5, 0x30A7, 0x30A9, 0x30C3, 0x30E3, 0x30E5, 0x30E7, 0x30EE: value + 1 // ァ〜ォ、ッ、ャ〜ョ、ヮ
        case 0x30F5: 0x30AB // ヵ
        case 0x30F6: 0x30B1 // ヶ
        default: value
        }
    }
}

/// ノートの1行。
struct SearchLine: Sendable {
    let text: String
    let folded: FoldedText
    /// 漢字を読みに直したもの。漢字が無ければ nil
    let reading: FoldedText?

    static func lines(title: String, body: String, reader: SearchReading.Reader) -> [SearchLine] {
        let texts = [title] + body.split(separator: "\n").map(String.init)
        // 行ごとに読みを付けると遅いので、まとめて付けてから行に分ける
        let readings = reader(texts.joined(separator: "\n"))
        var next = readings.startIndex
        var offset = 0
        return texts.map { text in
            let end = offset + text.utf16.count
            var words: [SearchReading.Word] = []
            while next < readings.endIndex, readings[next].range.upperBound <= end {
                let word = readings[next]
                words.append(.init(range: word.range.lowerBound - offset ..< word.range.upperBound - offset, kana: word.kana))
                next += 1
            }
            offset = end + 1
            return SearchLine(text: text, words: words)
        }
    }

    init(text: String, words: [SearchReading.Word]) {
        self.text = text
        folded = FoldedText(text)
        reading = words.isEmpty ? nil : SearchReading.folded(text, words: words)
    }

    /// 打ったとおりか、表記をそろえると見つかる所。
    func find(_ term: SearchTerm) -> (tier: Int, hits: [Range<Int>])? {
        let written = folded.occurrences(of: term.scalars)
        if !written.isEmpty {
            let isExact = text.range(of: term.text, options: [.caseInsensitive, .widthInsensitive]) != nil
            return (isExact ? SearchTier.exact : SearchTier.folded, written.map(folded.source))
        }
        guard let kana = term.kana else { return nil }
        let line = reading ?? folded
        let read = line.occurrences(of: kana).map(line.source)
        if read.isEmpty { return nil }
        guard term.hasKanji else { return (SearchTier.folded, read) }
        // 漢字で打ったとき：かなで書いてあれば同じ言葉、別の漢字なら読みが同じだけの言葉
        let sameWord = read.filter { range in
            let start = String.Index(utf16Offset: range.lowerBound, in: text)
            let end = String.Index(utf16Offset: range.upperBound, in: text)
            return !SearchReading.hasKanji(text[start..<end])
        }
        return sameWord.isEmpty ? (SearchTier.near, read) : (SearchTier.folded, sameWord)
    }

    /// 打ち間違いを補うと見つかる所。
    func findNear(_ term: SearchTerm) -> (tier: Int, hits: [Range<Int>])? {
        guard term.maxErrors > 0 else { return nil }
        let candidates = [folded, term.hasKanji ? nil : reading].compactMap { $0 }.compactMap { line in
            line.nearest(to: term.scalars, maxErrors: term.maxErrors).map { (errors: $0.errors, hit: line.source($0.range)) }
        }
        return candidates.min { $0.errors < $1.errors }.map { (SearchTier.near + $0.errors, [$0.hit]) }
    }
}

/// 探す語の1つ。
struct SearchTerm: Sendable {
    let text: String
    let scalars: [UInt32]
    let hasKanji: Bool
    /// 読みで探すときの文字。短い読みは関係の無い言葉に当たるので、探さない
    let kana: [UInt32]?
    /// 補う打ち間違いの数。短い言葉ほど、1文字違うと別の言葉になる
    let maxErrors: Int

    init?(_ text: String, reader: SearchReading.Reader) {
        let folded = FoldedText(text).scalars
        guard !folded.isEmpty else { return nil }
        self.text = text
        scalars = folded
        hasKanji = SearchReading.hasKanji(text)
        let isKana = folded.allSatisfy { (0x30A1 ... 0x30FA).contains($0) }
        if hasKanji {
            let read = SearchReading.folded(text, words: reader(text)).scalars
            kana = read.count >= 3 && read.allSatisfy { (0x30A1 ... 0x30FA).contains($0) } ? read : nil
        } else {
            kana = isKana && folded.count >= 2 ? folded : nil
        }
        if folded.allSatisfy({ (0x30 ... 0x39).contains($0) }) {
            maxErrors = 0 // 数字は、1つ違うと別のもの
        } else {
            let shortest = hasKanji ? 3 : isKana ? 4 : 5
            maxErrors = folded.count >= 8 ? 2 : folded.count >= shortest ? 1 : 0
        }
    }

    /// いちばんよく合う行と、その中の場所。
    func find(in lines: [SearchLine]) -> (tier: Int, hits: [Int: [Range<Int>]])? {
        best(in: lines) { $0.find(self) } ?? best(in: lines) { $0.findNear(self) }
    }

    private func best(
        in lines: [SearchLine], _ find: (SearchLine) -> (tier: Int, hits: [Range<Int>])?
    ) -> (tier: Int, hits: [Int: [Range<Int>]])? {
        var best: (tier: Int, hits: [Int: [Range<Int>]])?
        for (index, line) in lines.enumerated() {
            guard let found = find(line), found.tier <= best?.tier ?? .max else { continue }
            if found.tier == best?.tier {
                best?.hits[index] = found.hits
            } else {
                best = (found.tier, [index: found.hits])
            }
        }
        return best
    }
}

/// 漢字の読み。
enum SearchReading {
    /// 漢字を含む言葉の場所（UTF-16）と読み。
    struct Word: Equatable, Sendable {
        let range: Range<Int>
        let kana: String
    }

    /// 文字列の中の、漢字を含む言葉の読みを前から順に返す。
    typealias Reader = @Sendable (String) -> [Word]

    static func hasKanji(_ text: some StringProtocol) -> Bool {
        text.unicodeScalars.contains { (0x3400 ... 0x9FFF).contains($0.value) || $0.value == 0x3005 }
    }

    static func folded(_ text: String, words: [Word]) -> FoldedText {
        var result = FoldedText()
        var next = words.startIndex
        var offset = 0
        for character in text {
            let end = offset + character.utf16.count
            while next < words.endIndex, words[next].range.upperBound <= offset { next += 1 }
            if next < words.endIndex, words[next].range.contains(offset) {
                if words[next].range.lowerBound == offset {
                    for kana in words[next].kana { result.append(kana, range: words[next].range) }
                }
            } else {
                result.append(character, range: offset..<end)
            }
            offset = end
        }
        return result
    }

    /// iPhoneに入っている日本語の辞書で読みを付ける。人名や地名は間違えることがある。
    @Sendable static func system(_ text: String) -> [Word] {
        #if canImport(Darwin)
        guard hasKanji(text) else { return [] }
        let source = text as NSString
        let tokenizer = CFStringTokenizerCreate(
            nil, source, CFRange(location: 0, length: source.length), kCFStringTokenizerUnitWord,
            Locale(identifier: "ja_JP") as CFLocale
        )
        var words: [Word] = []
        while !CFStringTokenizerAdvanceToNextToken(tokenizer).isEmpty {
            let range = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            guard hasKanji(source.substring(with: NSRange(location: range.location, length: range.length))),
                  let latin = CFStringTokenizerCopyCurrentTokenAttribute(tokenizer, kCFStringTokenizerAttributeLatinTranscription) as? String,
                  let kana = latin.applyingTransform(.latinToHiragana, reverse: false) else { continue }
            words.append(Word(range: range.location ..< range.location + range.length, kana: kana))
        }
        return words
        #else
        return []
        #endif
    }
}

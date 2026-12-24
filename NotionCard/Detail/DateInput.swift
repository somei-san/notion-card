import Foundation
import NotionKit

/// 打っている途中の `@`（docs/editing.md 2.5）。位置は文字数（Character）で数える。
struct DateQuery: Equatable {
    /// `@` の位置
    var start: Int
    /// カーソルの位置
    var end: Int
    /// `@` の後ろの文字
    var name: String
}

/// `@` → 日付の判定と候補。画面に依らないのでテストできる。
enum DateInput {
    struct Candidate: Equatable, Identifiable {
        /// 「今日」「12月31日」
        var title: String
        /// 「12/24（木）」
        var detail: String
        var date: DateMention
        var id: String { date.start }
    }

    /// カーソルの直前が `@` を打っている途中なら、その範囲。
    /// `a@b` のように英数字の直後の `@` はメールアドレスなどとみて対象にしない。日本語の直後はよい（「提出は@」）。
    static func query(in text: String, cursor: Int) -> DateQuery? {
        let characters = Array(text)
        guard cursor > 0, cursor <= characters.count else { return nil }
        var index = cursor - 1
        while index >= 0, characters[index] != "@", characters[index] != "＠" {
            if characters[index].isWhitespace || DateMention(token: characters[index]) != nil { return nil }
            index -= 1
        }
        guard index >= 0 else { return nil }
        if index > 0, let previous = characters[index - 1].unicodeScalars.first, previous.isASCII,
           characters[index - 1].isLetter || characters[index - 1].isNumber {
            return nil
        }
        return DateQuery(start: index, end: cursor, name: String(characters[(index + 1)..<cursor]))
    }

    /// 候補。何も打っていなければ今日と明日。打った文字に合うものが無ければ空。
    static func candidates(_ name: String, now: Date = Date(), calendar: Calendar = .current) -> [Candidate] {
        let key = normalized(name)
        if key.isEmpty { return [0, 1].compactMap { relative($0, now, calendar) } }
        let words: [(offset: Int, names: [String])] = [
            (0, ["今日", "きょう", "today"]),
            (1, ["明日", "あした", "あす", "tomorrow"]),
            (2, ["明後日", "あさって"]),
            (-1, ["昨日", "きのう", "yesterday"]),
        ]
        let matched = words.filter { word in word.names.contains { $0.hasPrefix(key) } }
        if !matched.isEmpty { return matched.compactMap { relative($0.offset, now, calendar) } }
        return dates(key, now: now, calendar: calendar).map { candidate($0, now, calendar) }
    }

    /// 全角の数字・記号を半角に、英字を小文字にそろえる。
    private static func normalized(_ name: String) -> String {
        String(String.UnicodeScalarView(name.unicodeScalars.map { scalar in
            (0xFF01 ... 0xFF5E).contains(scalar.value) ? (Unicode.Scalar(scalar.value - 0xFEE0) ?? scalar) : scalar
        })).lowercased()
    }

    /// `12/31`、`12-31`、`12月31日`、`2026/12/31`、`2026年12月31日`。
    /// 年が無ければこれから来る日を先に、今年のもう過ぎた日を次に出す。
    private static func dates(_ key: String, now: Date, calendar: Calendar) -> [Date] {
        let body = key.hasSuffix("日") ? String(key.dropLast()) : key
        let parts = body.split(omittingEmptySubsequences: false) { "/-年月".contains($0) }.map { Int($0) }
        guard !parts.contains(nil) else { return [] }
        let numbers = parts.compactMap { $0 }
        if numbers.count == 3, numbers[0] >= 1000 {
            return [day(numbers[0], numbers[1], numbers[2], calendar)].compactMap { $0 }
        }
        guard numbers.count == 2 else { return [] }
        let year = calendar.component(.year, from: now)
        let thisYear = day(year, numbers[0], numbers[1], calendar)
        if let thisYear, thisYear >= calendar.startOfDay(for: now) { return [thisYear] }
        return [day(year + 1, numbers[0], numbers[1], calendar), thisYear].compactMap { $0 }
    }

    /// 2月30日のような無い日は nil。
    private static func day(_ year: Int, _ month: Int, _ day: Int, _ calendar: Calendar) -> Date? {
        let components = DateComponents(year: year, month: month, day: day)
        guard let date = calendar.date(from: components),
              calendar.dateComponents([.year, .month, .day], from: date) == components
        else { return nil }
        return date
    }

    private static func relative(_ offset: Int, _ now: Date, _ calendar: Calendar) -> Candidate? {
        guard let date = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now)) else { return nil }
        var result = candidate(date, now, calendar)
        if offset == 2 { result.title = "明後日" }
        return result
    }

    private static func candidate(_ date: Date, _ now: Date, _ calendar: Calendar) -> Candidate {
        let mention = DateLabel.mention(on: date, calendar: calendar)
        let c = calendar.dateComponents([.month, .day, .weekday], from: date)
        let weekday = Array("日月火水木金土")[((c.weekday ?? 1) - 1) % 7]
        return Candidate(
            title: DateLabel.text(mention, now: now, calendar: calendar),
            detail: "\(c.month ?? 0)/\(c.day ?? 0)（\(weekday)）",
            date: mention
        )
    }
}

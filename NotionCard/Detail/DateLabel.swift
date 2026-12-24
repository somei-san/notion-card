import Foundation
import NotionKit

/// `@` で入れた日付の見せ方と、日の変え方（issue #51、docs/spec.md 4.6、docs/editing.md 2.5）。画面に依らないのでテストできる。
enum DateLabel {
    /// 端末のカレンダーで見た、日と時刻。
    struct Moment: Equatable {
        var year: Int
        var month: Int
        var day: Int
        var hour: Int?
        var minute: Int?

        /// その日の0時。日数を数えるのに使う。
        func midnight(_ calendar: Calendar) -> Date? {
            calendar.date(from: DateComponents(year: year, month: month, day: day))
        }

        var isoDay: String { String(format: "%04d-%02d-%02d", year, month, day) }
    }

    // MARK: - 読む

    /// Notionの日付の文字を読む。日付だけならその日、時刻があれば端末の時差での日と時刻。
    static func moment(_ value: String, timeZone: String?, calendar: Calendar = .current) -> Moment? {
        let day = value.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard day.count == 3 else { return nil }
        guard let t = value.firstIndex(of: "T") else {
            return Moment(year: day[0], month: day[1], day: day[2])
        }
        let rest = value[value.index(after: t)...]
        let clockEnd = rest.firstIndex { "Z+-".contains($0) } ?? rest.endIndex
        let clock = rest[..<clockEnd].split(separator: ":")
        guard clock.count >= 2, let hour = Int(clock[0]), let minute = Int(clock[1]) else { return nil }

        var source = Calendar(identifier: .gregorian)
        let offset = rest[clockEnd...]
        if let seconds = offsetSeconds(offset) {
            source.timeZone = TimeZone(secondsFromGMT: seconds) ?? calendar.timeZone
        } else {
            source.timeZone = timeZone.flatMap(TimeZone.init(identifier:)) ?? calendar.timeZone
        }
        let components = DateComponents(year: day[0], month: day[1], day: day[2], hour: hour, minute: minute)
        guard let date = source.date(from: components) else { return nil }
        let local = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        guard let y = local.year, let m = local.month, let d = local.day else { return nil }
        return Moment(year: y, month: m, day: d, hour: local.hour, minute: local.minute)
    }

    private static func offsetSeconds(_ text: Substring) -> Int? {
        guard let sign = text.first else { return nil }
        if sign == "Z" { return 0 }
        let digits = text.dropFirst().filter(\.isNumber)
        guard digits.count == 4, let value = Int(digits) else { return nil }
        return (sign == "-" ? -1 : 1) * (value / 100 * 3600 + value % 100 * 60)
    }

    // MARK: - 見せる

    /// 「今日」「6月21日」「2025年6月21日」「明日 9:00」「6月21日〜23日」。`@` は付けない。
    static func text(_ date: DateMention, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let start = moment(date.start, timeZone: date.timeZone, calendar: calendar) else { return date.notionPlainText }
        guard let end = date.end.flatMap({ moment($0, timeZone: date.timeZone, calendar: calendar) }) else {
            return withTime(dayText(start, now: now, calendar: calendar), start)
        }
        // 期間は「今日〜6月23日」のように混ざると読みにくいので、日付の文字にそろえる
        let from = withTime(monthDay(start, now: now, calendar: calendar), start)
        let sameMonth = start.year == end.year && start.month == end.month
        if sameMonth && start.day == end.day {
            return clock(end).map { "\(from)〜\($0)" } ?? from
        }
        let to = sameMonth ? "\(end.day)日" : monthDay(end, now: now, calendar: calendar, unlessYear: start.year)
        return "\(from)〜\(withTime(to, end))"
    }

    /// 「今日」「明日」「昨日」、ほかは「6月21日」。
    static func dayText(_ moment: Moment, now: Date, calendar: Calendar) -> String {
        if let date = moment.midnight(calendar) {
            switch calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: date).day {
            case 0: return "今日"
            case 1: return "明日"
            case -1: return "昨日"
            default: break
            }
        }
        return monthDay(moment, now: now, calendar: calendar)
    }

    /// 今年なら「6月21日」、それ以外は「2025年6月21日」。
    private static func monthDay(_ moment: Moment, now: Date, calendar: Calendar, unlessYear: Int? = nil) -> String {
        let text = "\(moment.month)月\(moment.day)日"
        return moment.year == (unlessYear ?? calendar.component(.year, from: now)) ? text : "\(moment.year)年\(text)"
    }

    private static func clock(_ moment: Moment) -> String? {
        guard let hour = moment.hour, let minute = moment.minute else { return nil }
        return String(format: "%d:%02d", hour, minute)
    }

    private static func withTime(_ day: String, _ moment: Moment) -> String {
        clock(moment).map { "\(day) \($0)" } ?? day
    }

    /// 文字列の中の日付を「@6月21日」にした文字列（読み上げやカードの高さの見積もりに使う）。
    static func display(_ text: String, now: Date = Date(), calendar: Calendar = .current) -> String {
        DateMention.segments(of: text).map { segment in
            switch segment {
            case let .text(text): text
            case let .date(date): "@" + Self.text(date, now: now, calendar: calendar)
            }
        }.joined()
    }

    // MARK: - 変える

    static func mention(on date: Date, calendar: Calendar = .current) -> DateMention {
        DateMention(start: day(of: date, calendar).isoDay)
    }

    private static func day(of date: Date, _ calendar: Calendar) -> Moment {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return Moment(year: c.year ?? 0, month: c.month ?? 0, day: c.day ?? 0)
    }

    /// 日を変える。時刻はそのまま。終わりの日があれば、同じ日数だけずらす。
    static func moving(_ date: DateMention, to newDay: Date, calendar: Calendar = .current) -> DateMention {
        guard let old = moment(date.start, timeZone: date.timeZone, calendar: calendar)?.midnight(calendar),
              let days = calendar.dateComponents([.day], from: old, to: calendar.startOfDay(for: newDay)).day
        else { return mention(on: newDay, calendar: calendar) }
        var result = date
        result.start = shifted(date.start, days: days)
        result.end = date.end.map { shifted($0, days: days) }
        return result
    }

    /// 先頭の `2026-12-25` だけを進める。時刻と時差の文字は変えない。
    private static func shifted(_ value: String, days: Int) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? calendar.timeZone
        guard let start = moment(String(value.prefix(10)), timeZone: nil, calendar: calendar)?.midnight(calendar),
              let moved = calendar.date(byAdding: .day, value: days, to: start)
        else { return value }
        return day(of: moved, calendar).isoDay + value.dropFirst(10)
    }

    /// 時刻を付ける・変える。終わりの日があれば、そちらにも時刻を付ける（片方だけにはしない）。
    static func settingTime(_ date: DateMention, hour: Int, minute: Int, calendar: Calendar = .current) -> DateMention {
        guard var start = moment(date.start, timeZone: date.timeZone, calendar: calendar) else { return date }
        start.hour = hour
        start.minute = minute
        var end = date.end.flatMap { moment($0, timeZone: date.timeZone, calendar: calendar) }
        if end?.hour == nil {
            end?.hour = hour
            end?.minute = minute
        }
        return DateMention(start: iso(start, calendar), end: end.map { iso($0, calendar) })
    }

    static func removingTime(_ date: DateMention, calendar: Calendar = .current) -> DateMention {
        guard let start = moment(date.start, timeZone: date.timeZone, calendar: calendar) else { return date }
        let end = date.end.flatMap { moment($0, timeZone: date.timeZone, calendar: calendar) }
        return DateMention(start: start.isoDay, end: end?.isoDay)
    }

    /// `2026-12-25T09:00:00+09:00`
    private static func iso(_ moment: Moment, _ calendar: Calendar) -> String {
        let components = DateComponents(
            year: moment.year, month: moment.month, day: moment.day, hour: moment.hour, minute: moment.minute
        )
        let seconds = calendar.date(from: components).map { calendar.timeZone.secondsFromGMT(for: $0) } ?? 0
        let offset = abs(seconds) / 60
        let sign = seconds < 0 ? "-" : "+"
        return moment.isoDay
            + String(format: "T%02d:%02d:00", moment.hour ?? 0, moment.minute ?? 0)
            + sign + String(format: "%02d:%02d", offset / 60, offset % 60)
    }
}

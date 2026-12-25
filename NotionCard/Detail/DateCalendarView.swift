import NotionKit
import SwiftUI

/// 日付を押したときに、キーボードの場所に出すカレンダー（docs/editing.md 2.5）。
/// 日を押すとすぐ変わり、開いたままにする。
struct DateCalendarView: View {
    let date: DateMention
    /// キーボードが閉じているときに開いた：つまみを出し、下へスワイプで閉じる
    var showsGrabber = false
    var bottomInset: CGFloat = 0
    var onChange: (DateMention) -> Void
    var onClear: () -> Void
    var onClose: () -> Void

    /// 見せている月の1日
    @State private var month: Date
    private let calendar = Calendar.current

    private static let rowHeight: CGFloat = 38

    static func height(showsGrabber: Bool) -> CGFloat {
        (showsGrabber ? 14 : 0) + 48 + 24 + rowHeight * 6 + 52
    }

    init(
        date: DateMention, showsGrabber: Bool = false, bottomInset: CGFloat = 0,
        onChange: @escaping (DateMention) -> Void, onClear: @escaping () -> Void, onClose: @escaping () -> Void
    ) {
        self.date = date
        self.showsGrabber = showsGrabber
        self.bottomInset = bottomInset
        self.onChange = onChange
        self.onClear = onClear
        self.onClose = onClose
        let day = DateLabel.moment(date.start, timeZone: date.timeZone)?.midnight(.current) ?? Date()
        let first = Calendar.current.dateInterval(of: .month, for: day)?.start ?? day
        _month = State(initialValue: first)
    }

    private var moment: DateLabel.Moment? {
        DateLabel.moment(date.start, timeZone: date.timeZone)
    }

    var body: some View {
        VStack(spacing: 0) {
            if showsGrabber {
                Capsule().fill(Palette.line).frame(width: 38, height: 5)
                    .frame(maxWidth: .infinity).frame(height: 14)
                    .accessibilityHidden(true)
            }
            header.frame(height: 48)
            weekdays.frame(height: 24)
            days
            footer.frame(height: 52)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, bottomInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Palette.page)
        .foregroundStyle(Palette.text)
        .contentShape(Rectangle())
        .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { value in
            if showsGrabber, value.translation.height > 60, value.translation.height > abs(value.translation.width) { onClose() }
        })
    }

    private var header: some View {
        HStack(spacing: 0) {
            Text(verbatim: "\(calendar.component(.year, from: month))年\(calendar.component(.month, from: month))月")
                .font(.system(size: 16, weight: .bold))
                .padding(.leading, 8)
            Spacer()
            monthButton("chevron.left", "前の月", by: -1)
            monthButton("chevron.right", "次の月", by: 1)
        }
    }

    private func monthButton(_ symbol: String, _ label: String, by offset: Int) -> some View {
        Button {
            if let moved = calendar.date(byAdding: .month, value: offset, to: month) { month = moved }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .medium))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var weekdays: some View {
        let names = Array("日月火水木金土")
        return HStack(spacing: 0) {
            ForEach(0 ..< 7, id: \.self) { index in
                Text(String(names[(index + calendar.firstWeekday - 1) % 7]))
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.faint)
                    .frame(maxWidth: .infinity)
            }
        }
        .accessibilityHidden(true)
    }

    /// 6週ぶんの場所をいつも取る（月を変えても高さが動かないように）。
    private var days: some View {
        let lead = (calendar.component(.weekday, from: month) - calendar.firstWeekday + 7) % 7
        let count = calendar.range(of: .day, in: .month, for: month)?.count ?? 30
        let selected = moment?.midnight(calendar)
        return VStack(spacing: 0) {
            ForEach(0 ..< 6, id: \.self) { week in
                HStack(spacing: 0) {
                    ForEach(0 ..< 7, id: \.self) { weekday in
                        let number = week * 7 + weekday - lead + 1
                        if number >= 1, number <= count,
                           let day = calendar.date(byAdding: .day, value: number - 1, to: month) {
                            dayButton(day, number: number, isSelected: day == selected)
                        } else {
                            Color.clear.frame(maxWidth: .infinity)
                        }
                    }
                }
                .frame(height: Self.rowHeight)
            }
        }
    }

    private func dayButton(_ day: Date, number: Int, isSelected: Bool) -> some View {
        let isToday = calendar.isDateInToday(day)
        return Button {
            onChange(DateLabel.moving(date, to: day))
        } label: {
            Text(verbatim: "\(number)")
                .font(.system(size: 16, weight: isToday ? .bold : .regular))
                .underline(isToday && !isSelected)
                .monospacedDigit()
                .foregroundStyle(isSelected ? Palette.onAccent : Palette.text)
                .frame(width: 36, height: 36)
                .background(isSelected ? Palette.infoAccent : .clear, in: Circle())
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(calendar.component(.month, from: day))月\(number)日" + (isToday ? "、今日" : ""))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Button(role: .destructive, action: onClear) {
                Text("クリア")
                    .font(.system(size: 15))
                    .foregroundStyle(.red)
                    .fixedSize()
                    .padding(.horizontal, 8)
                    .frame(height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityHint("この日付を文章から消します")
            Spacer()
            if let hour = moment?.hour, let minute = moment?.minute {
                timePicker("時", selection: hour, values: Array(0 ..< 24)) { setTime(hour: $0, minute: minute) }
                Text(":")
                timePicker("分", selection: minute, values: Self.minutes(including: minute)) { setTime(hour: hour, minute: $0) }
            }
            Toggle("時刻も入れる", isOn: Binding(
                get: { moment?.hour != nil },
                set: { $0 ? setTime(hour: 9, minute: 0) : onChange(DateLabel.removingTime(date)) }
            ))
            .font(.system(size: 15))
            .fixedSize()
        }
        // iOSがキーボードの場所のボタンに足す丸い下地を付けない。付くと幅が足りず「クリア」がつぶれる。Menu にも効くよう両方指定する
        .menuStyle(.button)
        .buttonStyle(.plain)
        .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 0.5) }
    }

    /// 5分きざみ。Notionで付けた半端な分も選べるように足す。
    static func minutes(including minute: Int) -> [Int] {
        Set(stride(from: 0, to: 60, by: 5)).union([minute]).sorted()
    }

    private func timePicker(_ label: String, selection: Int, values: [Int], onPick: @escaping (Int) -> Void) -> some View {
        Menu {
            Picker(label, selection: Binding(get: { selection }, set: onPick)) {
                ForEach(values, id: \.self) { Text(verbatim: String(format: "%02d", $0)).tag($0) }
            }
        } label: {
            Text(verbatim: String(format: "%02d", selection))
                .font(.system(size: 16, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(Palette.text)
                .frame(width: 40, height: 34)
                .background(Palette.codeBackground, in: RoundedRectangle(cornerRadius: 8))
        }
        .accessibilityLabel("\(selection)\(label)")
    }

    private func setTime(hour: Int, minute: Int) {
        onChange(DateLabel.settingTime(date, hour: hour, minute: minute))
    }
}

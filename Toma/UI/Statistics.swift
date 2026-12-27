import Charts
import SwiftUI

private enum Period: CaseIterable {
    case week, month, year

    var title: String {
        switch self {
        case .week: tr("周", "Week")
        case .month: tr("月", "Month")
        case .year: tr("年", "Year")
        }
    }

    var unit: Calendar.Component {
        switch self {
        case .week: .weekOfYear
        case .month: .month
        case .year: .year
        }
    }
}

private typealias Bucket = FocusSeries.Bucket

struct Statistics: View {
    @Environment(\.tomaType) private var type
    @Environment(\.tomaMotion) private var motion
    let entries: [Entry]
    let live: Session
    @State private var period: Period = .week
    @State private var offset = 0
    @State private var selected: Int?
    @State private var referenceDate = Date.now
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var compact: Bool { sizeClass == .compact }
    #else
    private let compact = false
    #endif
    private var calendar: Calendar {
        var c = Calendar.current
        c.firstWeekday = 2
        return c
    }
    private var interval: DateInterval {
        let date = calendar.date(byAdding: period.unit, value: offset, to: referenceDate) ?? referenceDate
        return calendar.dateInterval(of: period.unit, for: date) ?? DateInterval(start: date, duration: 0)
    }
    private func elapsedDays(in selectedBucket: Bucket?, interval: DateInterval) -> Int {
        let component: Calendar.Component = period == .year ? .month : .day
        let range = selectedBucket.flatMap { calendar.dateInterval(of: component, for: $0.date) } ?? interval
        let tomorrow = calendar.dateInterval(of: .day, for: .now)?.end ?? .now
        return max(1, calendar.dateComponents([.day], from: range.start, to: min(tomorrow, range.end)).day ?? 1)
    }
    private func rangeTitle(_ values: [Bucket]) -> String {
        let first = values.first?.date ?? .now
        let locale = AppLanguage.current.locale
        switch period {
        case .year: return first.formatted(.dateTime.locale(locale).year())
        case .month: return first.formatted(.dateTime.locale(locale).year().month())
        case .week:
            let last = values.last?.date ?? first
            if !calendar.isDate(first, equalTo: last, toGranularity: .year) {
                let format = Date.FormatStyle.dateTime.locale(locale).year().month().day()
                return first.formatted(format) + " – " + last.formatted(format)
            }
            let format = Date.FormatStyle.dateTime.locale(locale).month().day()
            return first.formatted(format) + " – " + last.formatted(format)
        }
    }
    private func tick(_ date: Date) -> String {
        switch period {
        case .week: return date.formatted(.dateTime.weekday(.narrow).locale(AppLanguage.current.locale))
        case .month: return String(calendar.component(.day, from: date))
        case .year: return String(calendar.component(.month, from: date))
        }
    }
    private func chart(_ bins: [Bucket]) -> some View {
        let days = bins.map(\.id).filter {
            period != .month || $0 == 0 || $0 == bins.count - 1 || (($0 + 1) % 5 == 0 && $0 < bins.count - 3)
        }
        let dateFormat: Date.FormatStyle = period == .year ? .dateTime.month() : .dateTime.month().day()
        return Chart(bins) { point in
            BarMark(
                x: .value(tr("日期", "Date"), String(point.id)),
                y: .value(tr("专注分钟", "Focus minutes"), Double(point.seconds) / 60),
                width: .ratio(0.62)
            )
            .foregroundStyle(Color.tomato.opacity(selected == nil || selected == point.id ? 1 : 0.28))
            .cornerRadius(period == .week ? 7 : 3)
            .accessibilityLabel(point.date.formatted(dateFormat.locale(AppLanguage.current.locale)))
            .accessibilityValue(duration(point.seconds))
        }
        .chartYAxis {
            #if os(macOS)
            AxisMarks(position: .trailing) {
                AxisGridLine()
                AxisValueLabel().font(type.caption).foregroundStyle(type.secondary)
            }
            #else
            AxisMarks(position: .trailing)
            #endif
        }
        .chartXAxis {
            AxisMarks(values: days.map(String.init)) { value in
                if let key = value.as(String.self), let i = Int(key), bins.indices.contains(i) {
                    AxisValueLabel { Text(tick(bins[i].date)) }
                        #if os(macOS)
                        .font(type.caption).foregroundStyle(type.secondary)
                        #endif
                }
            }
        }
        .chartXSelection(
            value: Binding<String?>(
                get: { selected.map(String.init) },
                set: { key in
                    guard let key, let index = Int(key), bins.indices.contains(index), bins[index].totals.sessions > 0 else {
                        selected = nil
                        return
                    }
                    selected = index
                })
        )
        .frame(height: compact ? 168 : 200)
    }

    private func metric(_ label: String, icon: String, value: String) -> some View {
        HStack(spacing: 8) {
            Label(label, systemImage: icon).foregroundStyle(type.secondary)
            Spacer(minLength: 0)
            Text(value).font(type.headline.monospacedDigit()).multilineTextAlignment(.trailing)
                .contentTransition(motion.reduced ? .identity : .opacity)
        }
        .accessibilityElement(children: .combine)
    }

    var body: some View {
        let unit: Calendar.Component = period == .year ? .month : .day
        let range = interval
        let saved = FocusSeries(entries: entries, interval: range, unit: unit, calendar: calendar)
        let includeLive = !live.idle && !entries.contains(where: { $0.id == live.id })
        TimelineView(.periodic(from: .now, by: includeLive && live.phase == .running ? 1 : 60)) { _ in
            let now = Date.now
            report(saved, interval: range, includeLive: includeLive, at: now)
                .onChange(of: calendar.startOfDay(for: now), initial: true) {
                    guard !calendar.isDate(now, inSameDayAs: referenceDate) else { return }
                    referenceDate = now
                    selected = nil
                }
        }
        .navigationTitle(Page.stats.title)
    }

    // Switch units and return to the current period in one update, so the
    // chart never animates through, for example, last week's offset in years.
    private var periodSelection: Binding<Period> {
        Binding(get: { period }, set: { next in
            guard next != period else { return }
            period = next
            offset = 0
            selected = nil
        })
    }

    private func report(_ saved: FocusSeries, interval: DateInterval, includeLive: Bool, at date: Date) -> some View {
        var series = saved
        if includeLive { series.include(live, at: date) }
        let bins = series.buckets
        let focus = bins.first { $0.id == selected }
        let totals = focus?.totals ?? series.totals
        let total = totals.seconds
        let days = elapsedDays(in: focus, interval: interval)
        let singleDay = focus != nil && period != .year
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Picker(tr("统计周期", "Period"), selection: periodSelection) {
                    ForEach(Period.allCases, id: \.self) { Text($0.title) }
                }
                .labelsHidden().pickerStyle(.segmented)
                HStack {
                    Button(tr("上一个周期", "Previous Period"), systemImage: "chevron.left") {
                        offset -= 1
                        selected = nil
                    }
                    Spacer()
                    Text(rangeTitle(bins)).font(type.headline).multilineTextAlignment(.center)
                        .contentTransition(motion.reduced ? .identity : .opacity)
                        .animation(motion.quick, value: interval)
                    Spacer()
                    Button(tr("下一个周期", "Next Period"), systemImage: "chevron.right") {
                        offset += 1
                        selected = nil
                    }
                    .disabled(offset == 0)
                }
                .buttonStyle(.glass).labelStyle(.iconOnly)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(tr("有效专注", "Focus time")).font(type.subheadline.weight(.medium)).foregroundStyle(type.secondary)
                        if let focus {
                            Text(
                                focus.date,
                                format: period == .year ? .dateTime.month() : .dateTime.month().day())
                            Button(tr("清除所选日期", "Clear Selection"), systemImage: "xmark.circle.fill") { selected = nil }
                                .labelStyle(.iconOnly).buttonStyle(.plain)
                        }
                    }
                    Text(duration(total))
                        .font(.system(size: 42, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.58)
                        .contentTransition(motion.reduced ? .identity : .numericText(value: Double(total)))
                        .animation(motion.standard, value: interval)
                }
                VStack(alignment: .leading, spacing: 16) {
                    if totals.sessions == 0 {
                        ContentUnavailableView(tr("该时段暂无专注记录", "No focus time in this period"), systemImage: "chart.bar")
                            .frame(maxWidth: .infinity, minHeight: 200)
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(tr("分钟", "Minutes")).font(type.caption).foregroundStyle(type.secondary)
                            chart(bins)
                        }
                        Divider()
                        metric(tr("完整番茄", "Completed Pomodoros"), icon: "timer", value: tr("\(totals.completed) 个", "\(totals.completed)"))
                        metric(tr("事项数量", "Sessions"), icon: "list.bullet", value: tr("\(totals.sessions) 个", "\(totals.sessions)"))
                        metric(singleDay ? tr("每个事项平均专注", "Average per session") : tr("日均专注", "Daily average"), icon: "clock",
                               value: duration(total / (singleDay ? totals.sessions : days)))
                    }
                }
                // Bucket IDs stay stable by position. Only the displayed range
                // drives interpolation, so scrubbing and live seconds stay exact.
                .animation(motion.standard, value: interval)
            }
            .padding(24).frame(maxWidth: 780)
            .frame(maxWidth: .infinity)
        }
    }
}

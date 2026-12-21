import Charts
import SwiftUI

private enum Period: String, CaseIterable {
    case week = "周"
    case month = "月"
    case year = "年"
    var unit: Calendar.Component {
        switch self {
        case .week: .weekOfYear
        case .month: .month
        case .year: .year
        }
    }
}

private struct Bucket: Identifiable {
    let id: Int
    let date: Date
    var totals = FocusTotals()
    var seconds: Int { totals.seconds }
}

struct Statistics: View {
    let entries: [Entry]
    let live: Session
    @State private var period: Period = .week
    @State private var offset = 0
    @State private var selected: Int?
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
        let date = calendar.date(byAdding: period.unit, value: offset, to: .now) ?? .now
        return calendar.dateInterval(of: period.unit, for: date) ?? DateInterval(start: date, duration: 0)
    }
    private var buckets: [Bucket] {
        let cal = calendar
        let increment: Calendar.Component = period == .year ? .month : .day
        let range = interval
        let first = range.start
        let next = range.end
        let n = cal.dateComponents([increment], from: first, to: next).value(for: increment) ?? 0
        var bins = (0..<n).map { i in
            let date = cal.date(byAdding: increment, value: i, to: first) ?? first
            return Bucket(id: i, date: date)
        }
        for entry in entries where entry.date >= first && entry.date < next {
            let i = cal.dateComponents([increment], from: first, to: entry.date).value(for: increment) ?? 0
            if bins.indices.contains(i) { bins[i].totals = bins[i].totals + entry.totals }
        }
        return bins
    }
    private func elapsedDays(in selectedBucket: Bucket?) -> Int {
        let component: Calendar.Component = period == .year ? .month : .day
        let range = selectedBucket.flatMap { calendar.dateInterval(of: component, for: $0.date) } ?? interval
        let tomorrow = calendar.dateInterval(of: .day, for: .now)?.end ?? .now
        return max(1, calendar.dateComponents([.day], from: range.start, to: min(tomorrow, range.end)).day ?? 1)
    }
    private func rangeTitle(_ values: [Bucket]) -> String {
        let first = values.first?.date ?? .now
        switch period {
        case .year: return first.formatted(.dateTime.year())
        case .month: return first.formatted(.dateTime.year().month())
        case .week:
            let last = values.last?.date ?? first
            if !calendar.isDate(first, equalTo: last, toGranularity: .year) {
                return first.formatted(.dateTime.year().month().day()) + " – " + last.formatted(.dateTime.year().month().day())
            }
            return first.formatted(.dateTime.month().day()) + " – " + last.formatted(.dateTime.month().day())
        }
    }
    private func tick(_ date: Date) -> String {
        switch period {
        case .week: return date.formatted(.dateTime.weekday(.narrow))
        case .month: return String(calendar.component(.day, from: date))
        case .year: return String(calendar.component(.month, from: date))
        }
    }
    private func chart(_ bins: [Bucket]) -> some View {
        let days = bins.map(\.id).filter {
            period != .month || $0 == 0 || $0 == bins.count - 1 || (($0 + 1) % 5 == 0 && $0 < bins.count - 3)
        }
        return Chart(bins) { point in
            BarMark(
                x: .value("日期", String(point.id)), y: .value("专注分钟", Double(point.seconds) / 60), width: .ratio(0.62)
            )
            .foregroundStyle(Color.tomato.opacity(selected == nil || selected == point.id ? 1 : 0.28))
            .cornerRadius(period == .week ? 7 : 3)
            .accessibilityLabel(
                point.date.formatted(period == .year ? .dateTime.month() : .dateTime.month().day())
            )
            .accessibilityValue(duration(point.seconds))
        }
        .chartYAxis { AxisMarks(position: .trailing) }
        .chartXAxis {
            AxisMarks(values: days.map(String.init)) { value in
                if let key = value.as(String.self), let i = Int(key), bins.indices.contains(i) {
                    AxisValueLabel { Text(tick(bins[i].date)) }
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
            Label(label, systemImage: icon).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Text(value).font(.headline.monospacedDigit()).multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }

    var body: some View {
        // Group history once. Each tick changes at most one day (or month).
        let saved = buckets
        let unit: Calendar.Component = period == .year ? .month : .day
        let index = live.idle || entries.contains(where: { $0.id == live.id }) ? nil :
            saved.firstIndex { calendar.isDate($0.date, equalTo: live.origin, toGranularity: unit) }
        TimelineView(.periodic(from: .now, by: index != nil && live.phase == .running ? 1 : 60)) { _ in
            report(saved, liveIndex: index, at: .now)
        }
        .onChange(of: period) {
            offset = 0
            selected = nil
        }
        .navigationTitle("统计")
    }

    private func report(_ saved: [Bucket], liveIndex: Int?, at date: Date) -> some View {
        var bins = saved
        if let i = liveIndex { bins[i].totals = bins[i].totals + live.focusTotals(at: date) }
        let focus = bins.first { $0.id == selected }
        let totals = focus?.totals ?? bins.reduce(FocusTotals()) { $0 + $1.totals }
        let total = totals.seconds
        let days = elapsedDays(in: focus)
        let singleDay = focus != nil && period != .year
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Picker("统计周期", selection: $period) {
                    ForEach(Period.allCases, id: \.self) { Text($0.rawValue) }
                }
                .labelsHidden().pickerStyle(.segmented)
                HStack {
                    Button("上一个周期", systemImage: "chevron.left") {
                        offset -= 1
                        selected = nil
                    }
                    Spacer()
                    Text(rangeTitle(bins)).font(.headline).multilineTextAlignment(.center)
                    Spacer()
                    Button("下一个周期", systemImage: "chevron.right") {
                        offset += 1
                        selected = nil
                    }
                    .disabled(offset == 0)
                }
                .buttonStyle(.glass).labelStyle(.iconOnly)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("有效专注").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                        if let focus {
                            Text(
                                focus.date,
                                format: period == .year ? .dateTime.month() : .dateTime.month().day())
                            Button("清除所选日期", systemImage: "xmark.circle.fill") { selected = nil }
                                .labelStyle(.iconOnly).buttonStyle(.plain)
                        }
                    }
                    Text(duration(total))
                        .font(.system(size: 42, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.58)
                }
                if totals.sessions == 0 {
                    ContentUnavailableView("该时段暂无专注记录", systemImage: "chart.bar")
                        .frame(maxWidth: .infinity, minHeight: 200)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("分钟").font(.caption).foregroundStyle(.secondary)
                        chart(bins)
                    }
                    Divider()
                    metric("完整番茄", icon: "timer", value: "\(totals.completed) 个")
                    metric("Session 数量", icon: "list.bullet", value: "\(totals.sessions) 次")
                    metric(singleDay ? "平均每次专注" : "日均专注", icon: "clock",
                           value: duration(total / (singleDay ? totals.sessions : days)))
                }
            }
            .padding(24).frame(maxWidth: 780)
            .frame(maxWidth: .infinity)
        }
    }
}

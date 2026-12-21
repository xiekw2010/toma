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
    let entries: [Entry]
    var seconds: Int { entries.reduce(0) { $0 + $1.seconds } }
}

struct Statistics: View {
    let entries: [Entry]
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
        let grouped = Dictionary(grouping: entries.filter { $0.date >= first && $0.date < next }) { entry in
            cal.dateComponents([increment], from: first, to: entry.date).value(for: increment) ?? 0
        }
        return (0..<n).map { i in
            let date = cal.date(byAdding: increment, value: i, to: first) ?? first
            return Bucket(id: i, date: date, entries: grouped[i] ?? [])
        }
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
                    guard let key, let index = Int(key), bins.indices.contains(index), !bins[index].entries.isEmpty else {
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
        let bins = buckets
        let focus = bins.first { $0.id == selected }
        let list = focus?.entries ?? bins.flatMap(\.entries)
        let total = list.reduce(0) { $0 + $1.seconds }
        let days = elapsedDays(in: focus)
        let singleDay = focus != nil && period != .year
        ScrollView {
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
                        .lineLimit(1).minimumScaleFactor(0.58)
                }
                if list.isEmpty {
                    ContentUnavailableView("该时段暂无专注记录", systemImage: "chart.bar")
                        .frame(maxWidth: .infinity, minHeight: 200)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("分钟").font(.caption).foregroundStyle(.secondary)
                        chart(bins)
                    }
                    Divider()
                    metric("完整番茄", icon: "timer", value: "\(list.reduce(0) { $0 + $1.completed }) 个")
                    metric("Session 数量", icon: "list.bullet", value: "\(list.count) 次")
                    metric(singleDay ? "平均每次专注" : "日均专注", icon: "clock",
                           value: duration(total / (singleDay ? list.count : days)))
                }
            }
            .padding(24).frame(maxWidth: 780)
            .frame(maxWidth: .infinity)
        }
        .onChange(of: period) {
            offset = 0
            selected = nil
        }
        .navigationTitle("统计")
    }
}

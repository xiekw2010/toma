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
                x: .value("日期", point.id), y: .value("专注分钟", Double(point.seconds) / 60), width: .ratio(0.62)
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
            AxisMarks(values: days) { value in
                if let i = value.as(Int.self), bins.indices.contains(i) {
                    AxisValueLabel { Text(tick(bins[i].date)) }
                }
            }
        }
        .chartXSelection(
            value: Binding(
                get: { selected },
                set: { index in
                    guard let index, bins.indices.contains(index), !bins[index].entries.isEmpty else {
                        selected = nil
                        return
                    }
                    selected = index
                })
        )
        .frame(height: 220)
    }
    var body: some View {
        let bins = buckets
        let focus = bins.first { $0.id == selected }
        let list = focus?.entries ?? bins.flatMap(\.entries)
        let total = list.reduce(0) { $0 + $1.seconds }
        let days = elapsedDays(in: focus)
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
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
                    Text(rangeTitle(bins)).font(.headline)
                    Spacer()
                    Button("下一个周期", systemImage: "chevron.right") {
                        offset += 1
                        selected = nil
                    }
                    .disabled(offset == 0)
                }
                .buttonStyle(.glass).labelStyle(.iconOnly)
                VStack(alignment: .leading, spacing: 7) {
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
                VStack(alignment: .leading, spacing: 12) {
                    Text("分钟").font(.caption).foregroundStyle(.secondary)
                    chart(bins)
                }
                Divider()
                LabeledContent {
                    Text("\(list.reduce(0) { $0+$1.completed }) 个").font(.headline)
                } label: {
                    Label("完整番茄", systemImage: "timer")
                }
                LabeledContent {
                    Text("\(list.count) 次").font(.headline)
                } label: {
                    Label("Session 数量", systemImage: "list.bullet")
                }
                LabeledContent {
                    Text(duration(total / (days > 1 ? days : max(list.count, 1)))).font(.headline)
                } label: {
                    Label(days > 1 ? "日均专注" : "平均每次专注", systemImage: "clock")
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

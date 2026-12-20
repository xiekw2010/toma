import SwiftUI

extension IntervalKind {
    fileprivate var color: Color {
        switch self {
        case .work: .tomato
        case .rest: .tea
        case .pause: .secondary
        case .discarded: .secondary.opacity(0.45)
        }
    }
}

private struct TimeStrip: View {
    let spans: [Span]
    var body: some View {
        let total = max(1, spans.sum())
        GeometryReader { proxy in
            HStack(spacing: 0) {
                ForEach(spans) { span in
                    Rectangle()
                        .fill(span.kind.color)
                        .frame(width: proxy.size.width * span.seconds / total)
                }
            }
            .clipShape(.capsule)
        }
        .accessibilityHidden(true)
    }
}

struct History: View {
    @Binding var model: Model
    @State private var day: Date = .now
    @Environment(\.calendar) private var calendar

    private var week: [Date] {
        let monday = -((calendar.component(.weekday, from: day) + 5) % 7)
        let start = calendar.startOfDay(for: day)
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: monday + $0, to: start) }
    }

    private var dayPicker: some View {
        VStack(spacing: 18) {
            HStack {
                DatePicker("日期", selection: $day, in: ...Date.now, displayedComponents: .date)
                    .labelsHidden().datePickerStyle(.compact)
                Spacer()
                Button("上一周", systemImage: "chevron.left") { advance(-7) }
                    .labelStyle(.iconOnly)
                Button("今天") { day = .now }
                Button("下一周", systemImage: "chevron.right") { advance(7) }
                    .labelStyle(.iconOnly)
                    .disabled(week.contains(where: calendar.isDateInToday))
            }
            .buttonStyle(.borderless)
            HStack(spacing: 0) {
                ForEach(week, id: \.self) { date in
                    let selected = calendar.isDate(date, inSameDayAs: day)
                    Button {
                        day = date
                    } label: {
                        VStack(spacing: 5) {
                            Text(date, format: .dateTime.weekday(.narrow)).font(.caption)
                            Text(date, format: .dateTime.day())
                                .font(.headline)
                                .frame(width: 33, height: 33)
                                .foregroundStyle(selected ? Color.white : Color.primary)
                                .background(selected ? Color.tomato : .clear, in: .circle)
                        }
                        .frame(maxWidth: .infinity).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .disabled(date > .now)
                    .accessibilityLabel(date.formatted(.dateTime.month().day().weekday()))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .padding(.vertical, 10)
    }

    var body: some View {
        let entries = model.entries.filter { calendar.isDate($0.date, inSameDayAs: day) }
            .sorted { $0.date < $1.date }
        List {
            Section { dayPicker }
            Section {
                if entries.isEmpty {
                    ContentUnavailableView {
                        Label("当天没有专注记录", systemImage: "timer")
                    } description: {
                        Text("结束 Session 后，记录会显示在这里。")
                    } actions: {
                        Button(model.live.idle ? "去专注" : "回到计时器") { model.tab = .focus }
                            .buttonStyle(.glass)
                    }
                }
                ForEach(entries) { entry in
                    NavigationLink {
                        EntryDetails(entry: entry)
                    } label: {
                        EntrySummary(entry: entry)
                            .accessibilityIdentifier("historyEntry")
                    }
                }
            } header: {
                HStack {
                    Text("\(entries.count) 个 Session").accessibilityIdentifier("sessionCount")
                    Spacer()
                    Text("有效专注 \(duration(entries.reduce(0) { $0 + $1.seconds }))")
                }
            }
        }
        .navigationTitle("时间轴")
    }

    private func advance(_ days: Int) {
        day = min(.now, calendar.date(byAdding: .day, value: days, to: day) ?? day)
    }
}

private struct EntrySummary: View {
    let entry: Entry

    var body: some View {
        let minutes = Date.FormatStyle.dateTime.hour(.twoDigits(amPM: .omitted)).minute()
        let time = entry.end.timeIntervalSince(entry.date) < 60 ? minutes.second() : minutes
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.date, format: time)
                Text(entry.end, format: time).foregroundStyle(.secondary)
            }
            .font(.caption.monospacedDigit())
            .fixedSize()
            Capsule().fill(Color.tomato.opacity(0.77)).frame(width: 4, height: 39)
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: entry.name).font(.headline).lineLimit(1)
                TimeStrip(spans: entry.spans).frame(height: 5)
            }
            VStack(alignment: .trailing, spacing: 5) {
                Text(duration(entry.seconds)).font(.subheadline.weight(.semibold))
                Text("\(entry.completed) 个完整番茄").foregroundStyle(.secondary).font(.caption)
            }
            .lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
}

private struct Segment: Identifiable {
    let span: Span
    let start: Date
    let end: Date
    var id: UUID { span.id }

    var label: String {
        switch span.kind {
        case .work:
            return span.round.map { "第 \($0) 轮专注" } ?? "专注"
        case .pause:
            return span.goal == nil ? "等待继续" : "暂停"
        case .rest:
            guard let goal = span.goal else { return "休息" }
            return goal >= 900 ? "长休息" : "短休息"
        case .discarded:
            return "放弃本轮"
        }
    }

    var timeRange: String {
        let clock = Date.FormatStyle.dateTime.hour(.twoDigits(amPM: .omitted)).minute().second()
        let style = Calendar.current.isDate(start, inSameDayAs: end) ? clock : clock.month().day()
        return start.formatted(style) + " – " + end.formatted(style)
    }
}

private struct EntryDetails: View {
    let entry: Entry

    private var segments: [Segment] {
        var cursor = entry.date
        return entry.spans.map { span in
            let start = cursor
            cursor = cursor.addingTimeInterval(span.seconds)
            return Segment(span: span, start: start, end: cursor)
        }
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Text("有效专注").font(.subheadline).foregroundStyle(.secondary)
                    Text(duration(entry.seconds))
                        .font(.system(size: 36, weight: .bold, design: .rounded))
                        .lineLimit(1).minimumScaleFactor(0.58)
                        .foregroundStyle(Color.tomato)
                    Text("完整番茄 \(entry.completed) 个").foregroundStyle(.secondary)
                    TimeStrip(spans: entry.spans).frame(height: 9).padding(.top, 6)
                }.padding(.vertical)
            } header: {
                Text(entry.date, format: .dateTime.year().month().day())
            } footer: {
                Text("总经过时间 \(duration(Int(entry.spans.sum())))")
            }
            Section("时间明细") {
                ForEach(segments) { segment in
                    let span = segment.span
                    HStack {
                        Circle().fill(span.kind.color).frame(width: 9, height: 9)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(segment.label)
                            Text(segment.timeRange).monospacedDigit().font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        VStack(alignment: .trailing, spacing: 4) {
                            Text(span.seconds < 1 ? "不足 1 秒" : duration(Int(span.seconds))).monospacedDigit()
                            if span.kind == .rest, let goal = span.goal, span.seconds - goal >= 1 {
                                Text("超出 \(duration(Int(span.seconds - goal)))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .navigationTitle(entry.name)
    }
}

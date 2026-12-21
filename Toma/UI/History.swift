import SwiftUI

/// Keep the short labels independent of localized date suffixes and 12-hour preferences.
enum TimelineFormat {
    static func day(_ date: Date, in calendar: Calendar) -> String {
        String(calendar.component(.day, from: date))
    }

    static func clock(_ date: Date, in calendar: Calendar, seconds: Bool = false) -> String {
        let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
        let hhmm = String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
        return seconds ? hhmm + String(format: ":%02d", parts.second ?? 0) : hhmm
    }

    static func endLabel(for entry: Entry, in calendar: Calendar) -> String {
        let days = calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: entry.date), to: calendar.startOfDay(for: entry.end)
        ).day ?? 0
        let prefix = days == 1 ? "次日 " : days > 1 ? "+\(days) 天 " : ""
        return prefix + clock(entry.end, in: calendar, seconds: entry.end.timeIntervalSince(entry.date) < 60)
    }
}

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

private struct WeekButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.medium))
            .foregroundStyle(enabled ? Color.primary : Color.secondary.opacity(0.55))
            #if os(iOS)
            .frame(minWidth: 44, minHeight: 44)
            #else
            .frame(minWidth: 32, minHeight: 28)
            #endif
            .contentShape(.rect)
            .opacity(configuration.isPressed ? 0.55 : 1)
    }
}

struct History: View {
    @Binding var model: Model
    @State private var pendingDeletion: Entry?
    @State private var day: Date = .now
    @Environment(\.calendar) private var calendar
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var weekSelection

    private var week: [Date] {
        let monday = -((calendar.component(.weekday, from: day) + 5) % 7)
        let start = calendar.startOfDay(for: day)
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: monday + $0, to: start) }
    }

    private var weekNavigation: some View {
        HStack(spacing: 0) {
            Button("上一周", systemImage: "chevron.left") { advance(-7) }
                .labelStyle(.iconOnly)
            Button("今天") { day = .now }
            Button("下一周", systemImage: "chevron.right") { advance(7) }
                .labelStyle(.iconOnly)
                .disabled(week.contains(where: calendar.isDateInToday))
        }
        .buttonStyle(WeekButtonStyle())
        .fixedSize()
    }

    private var datePicker: some View {
        DatePicker("日期", selection: $day, in: ...Date.now, displayedComponents: .date)
            .labelsHidden().datePickerStyle(.compact)
    }

    private var dayPicker: some View {
        VStack(spacing: 16) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    datePicker.fixedSize()
                    Spacer(minLength: 0)
                    weekNavigation
                }
                VStack(spacing: 4) {
                    datePicker
                    weekNavigation
                }
            }
            HStack(spacing: 0) {
                ForEach(week, id: \.self) { date in
                    let selected = calendar.isDate(date, inSameDayAs: day)
                    Button { day = date } label: {
                        VStack(spacing: 4) {
                            Text(date, format: .dateTime.weekday(.narrow))
                                .font(.caption)
                                .foregroundStyle(.primary)
                            Text(verbatim: TimelineFormat.day(date, in: calendar))
                                .font(.headline.monospacedDigit())
                                .foregroundStyle(selected ? Color.white : Color.primary)
                                .frame(maxWidth: 36, minHeight: 36)
                                .background {
                                    if selected {
                                        Circle().fill(Color.tomatoInk)
                                            .matchedGeometryEffect(id: week.first ?? date, in: weekSelection)
                                    }
                                }
                        }
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                        .frame(maxWidth: .infinity)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .disabled(date > .now)
                    .accessibilityLabel(date.formatted(.dateTime.month().day().weekday()))
                    .accessibilityIdentifier("timelineWeekday-\(calendar.component(.weekday, from: date))")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .animation(reduceMotion ? nil : .smooth(duration: 0.20), value: calendar.component(.weekday, from: day))
        }
        .padding(.vertical, 8)
    }

    var body: some View {
        let entries = model.entries.filter { calendar.isDate($0.date, inSameDayAs: day) }
            .sorted { $0.date < $1.date }
        List {
            Section { dayPicker.listRowSeparator(.hidden) }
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
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 16)
                    .listRowSeparator(.hidden)
                }
                ForEach(entries) { entry in
                    NavigationLink {
                        EntryDetails(entry: entry)
                    } label: {
                        EntrySummary(entry: entry, feedback: model.feedback[entry.id])
                            .accessibilityIdentifier("historyEntry")
                    }
                    .contextMenu {
                        Button("删除 Session…", systemImage: "trash", role: .destructive) {
                            pendingDeletion = entry
                        }
                    }
                    #if os(iOS)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        // A destructive swipe role would hide the row before confirmation.
                        Button("删除", systemImage: "trash") { pendingDeletion = entry }
                            .tint(.red)
                    }
                    #endif
                }
            } header: {
                if !entries.isEmpty {
                    let count = Text("\(entries.count) 个 Session").accessibilityIdentifier("sessionCount")
                    let total = Text("有效专注 \(duration(entries.reduce(0) { $0 + $1.seconds }))")
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            count.fixedSize()
                            Spacer(minLength: 0)
                            total.fixedSize()
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            count
                            total
                        }
                    }
                    .textCase(nil)
                }
            }
        }
        .navigationTitle("时间轴")
        .modifier(ConfirmDeletion(selection: $pendingDeletion))
    }

    private func advance(_ days: Int) {
        day = min(.now, calendar.date(byAdding: .day, value: days, to: day) ?? day)
    }
}

private struct ConfirmDeletion: ViewModifier {
    @Binding var selection: Entry?
    @EnvironmentObject private var store: Store
    @State private var failure: String?

    func body(content: Content) -> some View {
        let presented = Binding(get: { selection != nil }, set: { if !$0 { selection = nil } })
        content
            .alert("删除这个 Session？", isPresented: presented, presenting: selection) { entry in
                Button("删除", role: .destructive) {
                    do {
                        try store.deleteEntry(entry)
                    } catch StoreError.entryChanged {
                        failure = "这条记录已更新。请核对时间轴中的最新记录后再删除。"
                    } catch {
                        failure = "记录已保留，请检查本机存储后重试。"
                    }
                }
                Button("取消", role: .cancel) {}
            } message: { entry in
                let time = entry.date.formatted(date: .abbreviated, time: .shortened)
                let scope = store.model.cloud ? "删除会同步到其他设备，且无法撤销。" : "此操作无法撤销。"
                Text("「\(entry.name)」· \(time)\n所有轮次和反馈都将删除，统计也会更新。\(scope)")
            }
            .alert("未能删除 Session", isPresented: Binding(
                get: { failure != nil }, set: { if !$0 { failure = nil } }
            )) {
                Button("好", role: .cancel) {}
            } message: {
                Text(failure ?? "")
            }
    }
}

private struct EntrySummary: View {
    let entry: Entry
    let feedback: SessionFeedback?
    @Environment(\.calendar) private var calendar

    var body: some View {
        let start = TimelineFormat.clock(
            entry.date, in: calendar, seconds: entry.end.timeIntervalSince(entry.date) < 60)
        let end = TimelineFormat.endLabel(for: entry, in: calendar)
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    title.fixedSize()
                    Spacer(minLength: 0)
                    value.fixedSize()
                }
                VStack(alignment: .leading, spacing: 4) {
                    title
                    value
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    Text(verbatim: "\(start) – \(end)").fixedSize()
                    Spacer(minLength: 0)
                    count.fixedSize()
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: "\(start) – \(end)")
                    count
                }
            }
            .font(.subheadline.monospacedDigit())
            .foregroundStyle(.secondary)
            if let preview = feedback?.summaryPreview {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "quote.opening")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text(verbatim: preview)
                        .font(.callout)
                        .foregroundStyle(.primary.opacity(0.82))
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                        .truncationMode(.tail)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: 560, alignment: .leading)
            }
            TimeStrip(spans: entry.spans).frame(height: 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }

    private var title: some View {
        HStack(spacing: 5) {
            Text(verbatim: entry.name).font(.headline).lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            if let mood = feedback?.mood {
                MoodFace(mood: mood)
                    .frame(width: 28, height: 28)
                    .accessibilityElement()
                    .accessibilityLabel(mood.title)
            }
        }
    }

    private var value: some View {
        Text(duration(entry.seconds)).font(.body.monospacedDigit().weight(.semibold))
    }

    private var count: some View {
        Text("\(entry.completed) 个完整番茄")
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

    func timeRange(in calendar: Calendar) -> String {
        let crossesDay = !calendar.isDate(start, inSameDayAs: end)
        func label(_ date: Date) -> String {
            let prefix = crossesDay ? "\(calendar.component(.month, from: date))月\(TimelineFormat.day(date, in: calendar))日 " : ""
            return prefix + TimelineFormat.clock(date, in: calendar, seconds: true)
        }
        return label(start) + " – " + label(end)
    }
}

private struct EntryDetails: View {
    let entry: Entry
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var pendingDeletion: Entry?
    @Environment(\.calendar) private var calendar
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #else
    @State private var reviewing = false
    #endif

    private var reflection: some View {
        let feedback = store.model.feedback[entry.id]
        let note = feedback?.note ?? ""
        let hasNote = note.contains { !$0.isWhitespace }
        return Section("个人总结") {
            Button {
                #if os(macOS)
                openWindow.openFeedback(for: entry.id, in: store)
                #else
                reviewing = true
                #endif
            } label: {
                HStack(spacing: 8) {
                    if let mood = feedback?.mood {
                        MoodFace(mood: mood).frame(width: 40, height: 40)
                        Text(mood.title).font(.headline).accessibilityIdentifier("savedMood")
                    }
                    Spacer(minLength: 0)
                    Label(hasNote ? "编辑总结" : "添加总结", systemImage: "square.and.pencil")
                        .foregroundStyle(.tint)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("editFeedback")
            .accessibilityValue(feedback?.mood?.title ?? "未评价")
            if hasNote {
                Text(verbatim: note)
                    .lineLimit(nil)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("savedNote")
            }
        }
    }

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
            reflection
            Section("时间明细") {
                ForEach(segments) { segment in
                    let span = segment.span
                    HStack {
                        Circle().fill(span.kind.color).frame(width: 9, height: 9)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(segment.label)
                            Text(segment.timeRange(in: calendar)).monospacedDigit().font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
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
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("删除 Session", systemImage: "trash") { pendingDeletion = entry }
                    .accessibilityIdentifier("deleteSession")
                    .help("删除 Session")
            }
        }
        .modifier(ConfirmDeletion(selection: $pendingDeletion))
        #if os(iOS)
        .sheet(isPresented: $reviewing) { FeedbackEditor(entryID: entry.id) }
        #endif
        .onChange(of: store.model.entries.contains(entry)) { _, exists in
            if !exists { dismiss() }
        }
    }
}

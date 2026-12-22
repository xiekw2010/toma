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
        let prefix = days == 1 ? tr("次日 ", "Next day ") : days > 1 ? tr("+\(days) 天 ", "+\(days) days ") : ""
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
    @State private var selected: UUID?
    @EnvironmentObject private var commands: LibraryCommands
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
            Button(tr("上一周", "Previous Week"), systemImage: "chevron.left") { advance(-7) }
                .labelStyle(.iconOnly)
            Button(tr("今天", "Today")) { day = .now }
            Button(tr("下一周", "Next Week"), systemImage: "chevron.right") { advance(7) }
                .labelStyle(.iconOnly)
                .disabled(week.contains(where: calendar.isDateInToday))
        }
        .buttonStyle(WeekButtonStyle())
        .fixedSize()
    }

    private var datePicker: some View {
        DatePicker(tr("日期", "Date"), selection: $day, in: ...Date.now, displayedComponents: .date)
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
                    .accessibilityLabel(date.formatted(.dateTime.month().day().weekday().locale(AppLanguage.current.locale)))
                    .accessibilityIdentifier("timelineWeekday-\(calendar.component(.weekday, from: date))")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .animation(reduceMotion ? nil : .smooth(duration: 0.20), value: calendar.component(.weekday, from: day))
        }
        .padding(.vertical, 8)
    }

    var body: some View {
        #if os(macOS)
        // Swap the split view's detail in place on Mac. Pushing a second
        // AppKit-backed List over the date picker caused a layout loop.
        if let selected, model.library.contains(where: { $0.id == selected }) {
            SessionDetail(id: selected, model: $model, embedded: true, fromDay: day) {
                self.selected = nil
            }
        } else {
            timeline.onAppear { selected = nil }
        }
        #else
        timeline.navigationDestination(item: $selected) { id in
            SessionDetail(id: id, model: $model, fromDay: day)
        }
        #endif
    }

    @ViewBuilder private var timeline: some View {
        let entries = model.library.compactMap { item in
            DaySession(item: item, day: day, calendar: calendar)
        }.sorted { $0.latest.date > $1.latest.date }
        List {
            Section { dayPicker.listRowSeparator(.hidden) }
            Section {
                if entries.isEmpty {
                    ContentUnavailableView {
                        Label(tr("当天没有专注记录", "No Focus Entries for This Day"), systemImage: "timer")
                    } description: {
                        Text(tr("结束专注后，记录会显示在这里。", "Entries appear here when you finish focusing."))
                    } actions: {
                        Button(model.live.idle ? tr("去专注", "Go to Focus") : tr("回到计时器", "Back to Timer")) { model.tab = .focus }
                            .buttonStyle(.glass)
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 16)
                    .listRowSeparator(.hidden)
                }
                ForEach(entries) { entry in
                    HStack(spacing: 12) {
                        Button { selected = entry.id } label: {
                            EntrySummary(entry: entry, feedback: model.feedback[entry.latest.id])
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("historyEntry")
                        SessionPlayButton(item: entry.item, model: $model)
                    }
                    .contextMenu { SessionMenu(item: entry.item, model: $model) }
                    #if os(iOS)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        if !entry.item.isActive(in: model) {
                            Button(tr("删除", "Delete"), systemImage: "trash") { commands.prompt = .delete(entry.item) }
                                .tint(.red)
                        }
                    }
                    #endif
                }
            } header: {
                if !entries.isEmpty {
                    let n = entries.count
                    let count = Text(tr("\(n) 个事项", n == 1 ? "1 session" : "\(n) sessions"))
                        .accessibilityIdentifier("sessionCount")
                    let time = duration(entries.reduce(0) { $0 + $1.seconds })
                    let total = Text(tr("有效专注 \(time)", "Focus time \(time)"))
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
        .navigationTitle(Page.timeline.title)
    }

    private func advance(_ days: Int) {
        day = min(.now, calendar.date(byAdding: .day, value: days, to: day) ?? day)
    }
}

/// Only totals and time bars use the clipped pieces. A deletion or edit
/// always targets the full, unsliced record retained by SessionItem.
private struct DaySession: Identifiable {
    let item: SessionItem
    let visits: [Entry]
    let latest: Entry
    var id: UUID { item.id }
    var name: String { item.name }
    var seconds: Int { visits.reduce(0) { $0 + $1.seconds } }
    var completed: Int { visits.reduce(0) { $0 + $1.completed } }

    init?(item: SessionItem, day: Date, calendar: Calendar) {
        let parts = item.entries.compactMap { $0.portion(on: day, calendar: calendar) }
        guard let latest = parts.first else { return nil }
        self.item = item
        self.visits = parts
        self.latest = latest
    }
}

private struct EntrySummary: View {
    let entry: DaySession
    let feedback: SessionFeedback?
    @Environment(\.calendar) private var calendar

    var body: some View {
        let times = entry.visits.map { visit in
            let start = TimelineFormat.clock(
                visit.date, in: calendar, seconds: visit.end.timeIntervalSince(visit.date) < 60)
            return start + " – " + TimelineFormat.endLabel(for: visit, in: calendar)
        }.joined(separator: "  ·  ")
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
                    Text(verbatim: times).fixedSize()
                    Spacer(minLength: 0)
                    count.fixedSize()
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: times).lineLimit(2)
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
            HStack(spacing: 6) {
                ForEach(entry.visits) { visit in
                    TimeStrip(spans: visit.spans)
                }
            }.frame(height: 4)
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
        Text(completedPomodoros(entry.completed))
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
            return span.round.map { tr("第 \($0) 轮专注", "Focus round \($0)") } ?? tr("专注", "Focus")
        case .pause:
            return span.goal == nil ? tr("等待继续", "Waiting to resume") : tr("暂停", "Paused")
        case .rest:
            guard let goal = span.goal else { return tr("休息", "Break") }
            return goal >= 900 ? tr("长休息", "Long break") : tr("短休息", "Short break")
        case .discarded:
            return tr("放弃本轮", "Discarded round")
        }
    }

    func timeRange(in calendar: Calendar) -> String {
        let crossesDay = !calendar.isDate(start, inSameDayAs: end)
        func label(_ date: Date) -> String {
            let prefix = crossesDay
                ? date.formatted(.dateTime.month().day().locale(AppLanguage.current.locale)) + " " : ""
            return prefix + TimelineFormat.clock(date, in: calendar, seconds: true)
        }
        return label(start) + " – " + label(end)
    }
}

struct SessionDetail: View {
    let id: UUID
    @Binding var model: Model
    var embedded = false
    var fromDay: Date?
    var back: (() -> Void)? = nil
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var commands: LibraryCommands
    @Environment(\.calendar) private var calendar
    @Environment(\.dismiss) private var dismiss
    @State private var expanded: UUID?

    var body: some View {
        let item = model.library.first { $0.id == id }
        Group {
            if let item {
                #if os(macOS)
                GeometryReader { pane in
                    // Keep the list's native insets and give the whole detail column room.
                    visits(item)
                        .safeAreaPadding(.horizontal, pane.size.width < 600 ? 8 : 16)
                }
                #else
                visits(item)
                    .toolbar {
                        ToolbarItemGroup(placement: .primaryAction) { actions(item) }
                    }
                #endif
            } else {
                Color.clear
            }
        }
        .navigationTitle(tr("事项", "Session"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .onChange(of: item != nil, initial: true) {
            if !embedded && item == nil { dismiss() }
        }
    }

    @ViewBuilder
    private func actions(_ item: SessionItem) -> some View {
        if item.archived {
            Button(tr("恢复", "Restore"), systemImage: "arrow.up.bin") { store.setArchived(id, false) }
        } else {
            Button(item.pinned ? tr("取消置顶", "Unpin") : tr("置顶", "Pin"), systemImage: item.pinned ? "pin.fill" : "pin") {
                store.setPinned(id, !item.pinned)
            }
            .help(item.pinned ? tr("取消置顶", "Unpin") : tr("置顶", "Pin"))
            .accessibilityIdentifier("library-pin")
            .accessibilityValue(item.pinned ? tr("已置顶", "Pinned") : tr("未置顶", "Not pinned"))
        }
        if fromDay != nil && item.entries.count == 1 && !item.isActive(in: model) {
            Button(tr("删除事项", "Delete Session"), systemImage: "trash") { commands.prompt = .delete(item) }
                .accessibilityIdentifier("deleteSession")
                .help(tr("删除事项", "Delete Session"))
        }
        Menu(tr("更多操作", "More Actions"), systemImage: "ellipsis") {
            SessionMenu(item: item, model: $model)
        }
        .accessibilityIdentifier("library-more")
    }

    private func visits(_ item: SessionItem) -> some View {
        let groups = Dictionary(grouping: item.entries) { calendar.startOfDay(for: $0.date) }
        return ScrollViewReader { proxy in
            List {
                Section {
                    #if os(macOS)
                    HStack(spacing: 12) {
                        if let back {
                            Button(tr("返回", "Back"), systemImage: "chevron.backward", action: back)
                                .keyboardShortcut("[", modifiers: .command)
                        }
                        Spacer()
                        actions(item)
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    #endif
                    header(item)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    if item.archived {
                        Label(tr("已归档，继续专注时将自动恢复。", "Archived. Resume focus to restore this session."), systemImage: "archivebox")
                            .foregroundStyle(.secondary).font(.subheadline)
                    }
                }
                if item.entries.isEmpty {
                    Text(tr("本次专注结束后，记录会显示在这里。", "This entry will appear here when you finish focusing."))
                        .foregroundStyle(.secondary)
                }
                ForEach(groups.keys.sorted(by: >), id: \.self) { day in
                    let records = groups[day] ?? []
                    Section {
                        ForEach(records) { entry in
                            VisitRow(item: item, entry: entry, expanded: $expanded)
                                .id(entry.id)
                                .contextMenu {
                                    Button(tr("删除这次专注…", "Delete Focus Entry…"), systemImage: "trash", role: .destructive) {
                                        commands.prompt = .deleteVisit(item, entry)
                                    }
                                }
                                #if os(iOS)
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    Button(tr("删除这次专注", "Delete Focus Entry"), systemImage: "trash") {
                                        commands.prompt = .deleteVisit(item, entry)
                                    }.tint(.red)
                                }
                                #endif
                        }
                    } header: {
                        HStack {
                            if calendar.isDateInToday(day) {
                                Text(tr("今天", "Today")).font(.headline)
                            } else if calendar.isDateInYesterday(day) {
                                Text(tr("昨天", "Yesterday")).font(.headline)
                            }
                            Text(day, format: .dateTime.year().month().day())
                            Spacer()
                            // Visits remain whole here. Daily totals are split at midnight
                            // in the timeline, so don't label a whole overnight visit as one day.
                            Text(tr("\(records.count) 次专注", records.count == 1 ? "1 entry" : "\(records.count) entries"))
                        }
                        .textCase(nil)
                    }
                }
            }
            .accessibilityIdentifier("library-detail")
            .task(id: id) {
                guard let fromDay, let target = item.entries.first(where: {
                    $0.portion(on: fromDay, calendar: calendar) != nil
                }) else { return }
                expanded = target.id
                if target.id != item.entries.first?.id {
                    await Task.yield()
                    proxy.scrollTo(target.id, anchor: .top)
                }
            }
        }
    }

    private func metrics(_ item: SessionItem, current: FocusTotals) -> some View {
        let time = duration(item.seconds + current.seconds)
        let completed = item.completed + current.completed
        let focused = Text(tr("累计专注 \(time)", "Total focus \(time)"))
        let count = HStack(spacing: 5) {
            Image(decorative: "Tomato").resizable().scaledToFit().frame(width: 18, height: 18)
            Text(tr("完整番茄 \(completed) 个", completedPomodoros(completed)))
        }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                focused.fixedSize()
                Divider().frame(height: 14)
                count.fixedSize()
            }
            VStack(alignment: .leading, spacing: 5) {
                focused
                count
            }
        }
    }

    private func header(_ item: SessionItem) -> some View {
        let title = VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: item.name).font(.largeTitle.bold())
                .fixedSize(horizontal: false, vertical: true)
            Group {
                if item.isActive(in: model) {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        metrics(item, current: model.live.focusTotals(at: context.date))
                    }
                } else {
                    metrics(item, current: FocusTotals())
                }
            }
            .font(.subheadline.monospacedDigit())
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        let play = SessionPlayButton(item: item, model: $model, prominent: true)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 24) {
                title.fixedSize()
                Spacer()
                play.fixedSize()
            }
            VStack(alignment: .leading, spacing: 20) {
                title
                play
            }
        }.padding(.vertical, 12)
    }
}

private struct VisitRow: View {
    let item: SessionItem
    let entry: Entry
    @Binding var expanded: UUID?
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var commands: LibraryCommands
    @Environment(\.calendar) private var calendar
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #else
    @State private var reviewing = false
    #endif

    private var feedback: SessionFeedback { store.model.feedback[entry.id] ?? SessionFeedback() }
    private var isExpanded: Bool { expanded == entry.id }
    private var start: String {
        TimelineFormat.clock(entry.date, in: calendar, seconds: entry.end.timeIntervalSince(entry.date) < 60)
    }
    private var end: String { TimelineFormat.endLabel(for: entry, in: calendar) }
    private var goal: String {
        let goal = feedback.goal.trimmingCharacters(in: .whitespacesAndNewlines)
        return goal.isEmpty ? tr("专注记录", "Focus entry") : goal
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                    expanded = isExpanded ? nil : entry.id
                }
            } label: {
                HStack(alignment: .top, spacing: 9) {
                    if let mood = feedback.mood {
                        MoodFace(mood: mood).frame(width: 36, height: 36)
                            .accessibilityLabel(mood.title)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(verbatim: goal).font(.headline)
                                .lineLimit(isExpanded ? nil : 2)
                            Spacer(minLength: 2)
                            Text(duration(entry.seconds)).font(.subheadline.weight(.semibold))
                                .monospacedDigit().layoutPriority(1)
                        }
                        ViewThatFits(in: .horizontal) {
                            let range = Text(verbatim: "\(start) – \(end)").monospacedDigit()
                            let count = Text(completedPomodoros(entry.completed))
                            HStack(alignment: .firstTextBaseline) {
                                range.fixedSize()
                                Spacer(minLength: 2)
                                count.fixedSize()
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                range
                                count
                            }
                        }
                        .font(.subheadline).foregroundStyle(.secondary)
                        if !isExpanded, let preview = feedback.summaryPreview {
                            Text(verbatim: preview).font(.callout).foregroundStyle(.secondary)
                                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        }
                        TimeStrip(spans: entry.spans).frame(maxWidth: 164).frame(height: 4)
                            .padding(.top, 3)
                    }
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0)).padding(.top, 4)
                }
                .padding(.vertical, 4)
                .multilineTextAlignment(.leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("visitRow")
            .accessibilityHint(isExpanded ? tr("收起明细", "Hide details") : tr("展开明细", "Show details"))
            if isExpanded {
                reflection
                Divider()
                ForEach(segments) { segment in
                    segmentRow(segment)
                }
                HStack {
                    let time = duration(Int(entry.spans.sum()))
                    Text(tr("总经过时间 \(time)", "Elapsed time \(time)"))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(tr("删除这次专注", "Delete Focus Entry"), systemImage: "trash", role: .destructive) {
                        commands.prompt = .deleteVisit(item, entry)
                    }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).help(tr("删除这次专注", "Delete Focus Entry"))
                    .accessibilityIdentifier("deleteVisit")
                }
                .font(.subheadline)
            }
        }
        .padding(.vertical, 10)
        #if os(iOS)
        .sheet(isPresented: $reviewing) { FeedbackEditor(entryID: entry.id) }
        #endif
    }

    @ViewBuilder private var reflection: some View {
        let hasNote = feedback.summaryPreview != nil
        Button {
            #if os(macOS)
            openWindow.openFeedback(for: entry.id, in: store)
            #else
            reviewing = true
            #endif
        } label: {
            HStack {
                Text(tr("专注回顾", "Reflection")).font(.subheadline.weight(.medium))
                if let mood = feedback.mood {
                    Text(mood.title).font(.subheadline).foregroundStyle(.secondary)
                        .accessibilityIdentifier("savedMood")
                }
                Spacer()
                Label(hasNote ? tr("编辑总结", "Edit") : tr("添加总结", "Add"), systemImage: "square.and.pencil")
                    .font(.subheadline).foregroundStyle(.tint)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("editFeedback")
        .accessibilityValue(feedback.mood?.title ?? tr("未评价", "Unrated"))
        if hasNote {
            Text(verbatim: feedback.note)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .accessibilityIdentifier("savedNote")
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

    private func segmentRow(_ segment: Segment) -> some View {
        let span = segment.span
        return HStack {
            Circle().fill(span.kind.color).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 4) {
                Text(segment.label)
                Text(segment.timeRange(in: calendar)).monospacedDigit().font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 4) {
                Text(span.seconds < 1 ? tr("不足 1 秒", "Under 1s") : duration(Int(span.seconds))).monospacedDigit()
                if span.kind == .rest, let goal = span.goal, span.seconds - goal >= 1 {
                    let extra = duration(Int(span.seconds - goal))
                    Text(tr("超出 \(extra)", "\(extra) over"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }
}

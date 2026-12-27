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

private struct CalendarButtonStyle: ButtonStyle {
    @Environment(\.tomaType) private var type
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(type.body.weight(.medium))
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

private struct CalendarGrid: View {
    let days: [Date]
    let month: TimelineMonth?
    let day: Date
    let activeID: UUID
    let wide: Bool
    let select: (Date) -> Void
    let open: (Entry, Date) -> Void
    @Environment(\.calendar) private var calendar
    @Environment(\.tomaType) private var type
    @Environment(\.tomaMotion) private var motion
    @Environment(\.dynamicTypeSize) private var textSize
    @Namespace private var selection

    private var monthly: Bool { month != nil }
    private var showTitles: Bool { monthly && wide && textSize <= .xLarge }

    // The selected week has the same identity in both layouts. Other weeks
    // can fold away while its seven buttons, including the selection, move.
    private var weeks: [ArraySlice<Date>] {
        stride(from: 0, to: days.count, by: 7).map { days[$0..<min($0 + 7, days.count)] }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(days.prefix(7).indices, id: \.self) { index in
                    Text(days[index], format: .dateTime.weekday(showTitles ? .abbreviated : .narrow))
                        .font(type.caption.weight(.medium))
                        .foregroundStyle(type.secondary)
                        .padding(.leading, showTitles ? 7 : 0)
                        .frame(minWidth: 0, maxWidth: .infinity, alignment: showTitles ? .leading : .center)
                }
            }
            .padding(.bottom, monthly ? 8 : 4)
            ForEach(weeks, id: \.first) { week in
                VStack(spacing: 0) {
                    if monthly { Divider() }
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(week, id: \.self) { date in
                            cell(date, visits: month?.events[date] ?? [])
                                .frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
                        }
                    }
                }
                .transition(motion.reduced ? .identity : .asymmetric(
                    insertion: .opacity.animation(motion.standard?.delay(0.06)),
                    removal: .opacity.animation(motion.quick)))
            }
        }
        .buttonStyle(.plain)
        .animation(motion.quick, value: calendar.startOfDay(for: day))
    }

    private func cell(_ date: Date, visits: [Entry]) -> some View {
        let selected = calendar.isDate(day, inSameDayAs: date)
        let isToday = calendar.isDateInToday(date)
        let adjacent = monthly && !calendar.isDate(day, equalTo: date, toGranularity: .month)
        let name = date.formatted(.dateTime.year().month().day().weekday().locale(AppLanguage.current.locale))
        let limit = visits.count > 3 ? 2 : 3
        return VStack(alignment: .leading, spacing: 2) {
            Button { select(date) } label: {
                VStack(spacing: 2) {
                    Text(verbatim: TimelineFormat.day(date, in: calendar))
                        .font(type.headline.monospacedDigit())
                        .foregroundStyle(selected ? Color.white : isToday ? Color.tomatoInk : Color.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .frame(minWidth: monthly ? 30 : 36, minHeight: monthly ? 28 : 36)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: monthly ? 9 : 18).fill(Color.tomatoInk)
                                    .matchedGeometryEffect(id: "selectedDay", in: selection)
                            } else if isToday {
                                RoundedRectangle(cornerRadius: 9).strokeBorder(Color.tomatoInk)
                            }
                        }
                    if monthly && !showTitles {
                        HStack(spacing: 3) {
                            ForEach(visits.suffix(3)) { entry in
                                Circle().fill(marker(entry)).frame(width: 5, height: 5)
                            }
                        }
                        .frame(height: 5)
                    }
                }
                .frame(maxWidth: .infinity, alignment: showTitles ? .leading : .center)
                .frame(minHeight: showTitles ? 32 : 44)
                .contentShape(.rect)
            }
            .accessibilityLabel(name)
            .accessibilityValue(monthly ? tr("\(visits.count) 次专注", visits.count == 1 ? "1 entry" : "\(visits.count) entries") : "")
            .accessibilityIdentifier(monthly
                ? (isToday ? "calendarToday" : "calendarDay-\(Int(date.timeIntervalSince1970))")
                : "timelineWeekday-\(calendar.component(.weekday, from: date))")
            .accessibilityAddTraits(selected ? .isSelected : [])
            if showTitles {
                ForEach(visits.prefix(limit)) { entry in
                    let clock = TimelineFormat.clock(entry.date, in: calendar)
                    let detail = entry.id == activeID && isToday ? tr("进行中", "In progress") : duration(entry.seconds)
                    Button { open(entry, date) } label: {
                        HStack(spacing: 4) {
                            Circle().fill(marker(entry)).frame(width: 6, height: 6)
                            Text(verbatim: clock).monospacedDigit().foregroundStyle(type.secondary).fixedSize()
                            Text(verbatim: entry.name).fontWeight(entry.id == activeID ? .semibold : .regular)
                                .lineLimit(1).truncationMode(.tail)
                        }
                        .font(type.caption)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                    }
                    .help("\(clock)  \(entry.name) · \(detail)")
                    .accessibilityValue(detail)
                    .accessibilityIdentifier("calendarVisit")
                }
                if visits.count > limit {
                    let extra = visits.count - limit
                    Menu(tr("另有 \(extra) 次", "+\(extra) more")) {
                        ForEach(visits.dropFirst(limit)) { entry in
                            let time = TimelineFormat.clock(entry.date, in: calendar)
                            Button("\(time)  \(entry.name)") { open(entry, date) }
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .font(type.caption.weight(.medium)).foregroundStyle(type.secondary)
                }
            }
        }
        .padding(.horizontal, showTitles ? 4 : 0)
        .padding(.vertical, showTitles ? 4 : 1)
        .frame(maxWidth: .infinity, minHeight: showTitles ? max(100, type.minimum * 3.8 + 48) : 46,
               alignment: .topLeading)
        .opacity(adjacent ? 0.45 : 1)
        .disabled(date > .now)
    }

    private func marker(_ entry: Entry) -> Color {
        entry.id == activeID ? .tea : .tomato
    }
}

struct History: View {
    private enum CalendarMode { case month, week }
    @Environment(\.tomaType) private var type
    @Binding var model: Model
    @State private var selected: UUID?
    @State private var selectedVisit: UUID?
    @State private var mode = CalendarMode.month
    @EnvironmentObject private var commands: LibraryCommands
    @State private var day: Date = .now
    @Environment(\.calendar) private var calendar
    @Environment(\.tomaMotion) private var motion
    @State private var calendarPage = 0
    @State private var advancing = true
    #if os(iOS)
    @Namespace private var entrySource
    #endif

    private var week: [Date] {
        let start = calendar.dateInterval(of: .weekOfYear, for: day)?.start ?? calendar.startOfDay(for: day)
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    private var navigation: some View {
        let monthly = mode == .month
        return HStack(spacing: 0) {
            Button(tr("今天", "Today")) { selectDay(.now) }
                .disabled(calendar.isDateInToday(day))
                .padding(.trailing, 5)
            Button(monthly ? tr("上个月", "Previous Month") : tr("上一周", "Previous Week"),
                   systemImage: "chevron.left") { advance(-1) }
                .labelStyle(.iconOnly)
                .accessibilityIdentifier("timelinePrevious")
            Button(monthly ? tr("下个月", "Next Month") : tr("下一周", "Next Week"),
                   systemImage: "chevron.right") { advance(1) }
                .labelStyle(.iconOnly)
                .disabled(monthly ? calendar.isDate(day, equalTo: .now, toGranularity: .month)
                                  : week.contains(where: calendar.isDateInToday))
                .accessibilityIdentifier("timelineNext")
        }
        .buttonStyle(CalendarButtonStyle())
        .fixedSize()
    }

    @ViewBuilder private var dateLabel: some View {
        if mode == .month {
            Text(day, format: .dateTime.year().month(.wide)).font(type.title3.bold())
                .contentTransition(motion.reduced ? .identity : .opacity)
                .animation(motion.quick, value: calendar.dateInterval(of: .month, for: day)?.start)
                .accessibilityIdentifier("timelineMonth")
                .transition(.identity)
        } else {
            DatePicker(tr("日期", "Date"), selection: Binding(get: { day }, set: selectDay),
                       in: ...Date.now, displayedComponents: .date)
                .labelsHidden().datePickerStyle(.compact)
                .transition(.identity)
        }
    }

    private var modePicker: some View {
        Picker(tr("日历视图", "Calendar view"), selection: $mode.animation(motion.standard)) {
            Text(tr("周", "Week")).tag(CalendarMode.week)
            Text(tr("月", "Month")).tag(CalendarMode.month)
        }
        .labelsHidden().pickerStyle(.segmented)
        .frame(width: 144)
        .accessibilityIdentifier("calendarMode")
    }

    private var calendarHeader: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                navigation
                dateLabel.fixedSize()
                Spacer(minLength: 0)
                modePicker
            }
            VStack(spacing: 4) {
                HStack {
                    dateLabel
                    Spacer()
                    modePicker
                }
                navigation
            }
        }
    }

    private func dayPicker(month: TimelineMonth?, wide: Bool) -> some View {
        // Paging replaces only the grid. Changing scope keeps the same grid
        // and selected week so the month and week never overlap as two pages.
        ZStack(alignment: .top) {
            CalendarGrid(days: month?.days ?? week, month: month, day: day,
                         activeID: model.live.id, wide: wide, select: selectDay) { entry, date in
                day = date
                selectedVisit = entry.id
                selected = entry.sessionID
            }
            .id(calendarPage)
            .transition(motion.reduced ? .identity : .push(from: advancing ? .trailing : .leading))
        }
        .clipped()
    }

    var body: some View {
        #if os(macOS)
        // Swap the split view's detail in place on Mac. Pushing a second
        // AppKit-backed List over the date picker caused a layout loop.
        DetailSwap(selection: selected, forward: selected != nil) {
            if let selected, model.library.contains(where: { $0.id == selected }) {
                SessionDetail(id: selected, model: $model, embedded: true, fromDay: day, fromVisit: selectedVisit) {
                    self.selected = nil
                }
            } else {
                timeline.onAppear { selected = nil }
            }
        }
        #else
        timeline.navigationDestination(item: $selected) { id in
            let detail = SessionDetail(id: id, model: $model, fromDay: day, fromVisit: selectedVisit)
            if selectedVisit == nil && !motion.reduced {
                detail.navigationTransition(.zoom(sourceID: id, in: entrySource))
            } else {
                detail
            }
        }
        #endif
    }

    private var timeline: some View {
        VStack(spacing: 0) {
            // Keep the picker outside the ticking List. Rebuilding its cell
            // can interrupt taps on iOS and cause recursive AX queries on Mac.
            calendarHeader
                .padding(.horizontal, 20)
                #if os(macOS)
                .padding(.vertical, 12)
                #else
                .padding(.top, 8)
                .background(Color(uiColor: .systemGroupedBackground))
                #endif
            timelineContent
                #if os(iOS)
                .contentMargins(.top, 8, for: .scrollContent)
                #endif
        }
        .navigationTitle(Page.timeline.title)
    }

    private var timelineContent: some View {
        let report = TimelineDay(model: model, day: day, calendar: calendar)
        let month = mode == .month ? TimelineMonth(model: model, day: day, calendar: calendar, now: .now) : nil
        return GeometryReader { pane in
            let wide = pane.size.width >= max(720, type.minimum * 54)
            TimelineView(.periodic(from: .now, by: model.live.idle ? 60 : 1)) { context in
                timelineList(report.rows(at: context.date), month: month, wide: wide)
                    .onChange(of: calendar.startOfDay(for: context.date)) { previous, today in
                        if calendar.isDate(day, inSameDayAs: previous) { day = today }
                    }
            }
        }
    }

    private func timelineList(_ entries: [DaySession], month: TimelineMonth?, wide: Bool) -> some View {
        List {
            Section {
                dayPicker(month: month, wide: wide)
                    .padding(.vertical, 8)
                    .listRowSeparator(.hidden)
            }
            Section {
                if entries.isEmpty {
                    ContentUnavailableView {
                        Label(tr("当天没有专注记录", "No Focus Entries for This Day"), systemImage: "timer")
                    } description: {
                        Text(tr("开始专注后，记录会显示在这里。", "Entries appear here when you start focusing."))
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
                        Button { selectedVisit = nil; selected = entry.id } label: {
                            EntrySummary(entry: entry, feedback: model.feedback[entry.latest.id])
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("historyEntry")
                        #if os(iOS)
                        .matchedTransitionSource(id: entry.id, in: entrySource)
                        #endif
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
                    #if os(macOS)
                    .font(type.subheadline.weight(.medium))
                    .foregroundStyle(type.secondary)
                    #endif
                }
            }
        }
    }

    private func selectDay(_ date: Date) {
        let period: Calendar.Component = mode == .month ? .month : .weekOfYear
        let paging = !calendar.isDate(day, equalTo: date, toGranularity: period)
        withAnimation(paging ? motion.standard : motion.quick) {
            if paging {
                advancing = date > day
                calendarPage += 1
            }
            day = date
        }
    }

    private func advance(_ step: Int) {
        let unit: Calendar.Component = mode == .month ? .month : .weekOfYear
        selectDay(min(.now, calendar.date(byAdding: unit, value: step, to: day) ?? day))
    }
}

private struct EntrySummary: View {
    @Environment(\.tomaType) private var type
    let entry: DaySession
    let feedback: SessionFeedback?
    @Environment(\.calendar) private var calendar

    var body: some View {
        let times = entry.visits.map { visit in
            let start = TimelineFormat.clock(
                visit.date, in: calendar, seconds: visit.end.timeIntervalSince(visit.date) < 60)
            let active = visit.id == entry.item.activeID && calendar.isDateInToday(visit.date)
            return start + " – " + (active ? tr("现在", "Now") : TimelineFormat.endLabel(for: visit, in: calendar))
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
            .font(type.subheadline.monospacedDigit())
            .foregroundStyle(type.secondary)
            if let preview = feedback?.summaryPreview {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "quote.opening")
                        .font(type.caption)
                        .foregroundStyle(type.secondary)
                        .accessibilityHidden(true)
                    Text(verbatim: preview)
                        .font(type.callout)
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
            Text(verbatim: entry.name).font(type.headline).lineLimit(2)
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
        Text(duration(entry.seconds)).font(type.body.monospacedDigit().weight(.semibold))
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
    @Environment(\.tomaType) private var type
    @Environment(\.tomaMotion) private var motion
    let id: UUID
    @Binding var model: Model
    var embedded = false
    var fromDay: Date?
    var fromVisit: UUID?
    var back: (() -> Void)? = nil
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var commands: LibraryCommands
    @Environment(\.calendar) private var calendar
    @Environment(\.dismiss) private var dismiss
    @State private var expanded: Set<UUID> = []

    var body: some View {
        let item = model.library.first { $0.id == id }
        Group {
            if let item {
                #if os(macOS)
                GeometryReader { pane in
                    // Keep labels and right-aligned durations within reading distance.
                    let inset = pane.size.width < 600 ? 8 : max(16, (pane.size.width - 864) / 2)
                    visits(item)
                        .safeAreaPadding(.horizontal, inset)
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
            .contentTransition(motion.reduced ? .identity : .symbolEffect(.replace))
            .animation(motion.quick, value: item.pinned)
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
        let current = item.currentVisit(model.live)
        let groups = item.visitDays(current: current, calendar: calendar)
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
                    header(item, current: current)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    if item.archived {
                        Label(tr("已归档，继续专注时将自动恢复。", "Archived. Resume focus to restore this session."), systemImage: "archivebox")
                            .foregroundStyle(type.secondary).font(type.subheadline)
                    }
                }
                ForEach(groups) { group in
                    let day = group.id
                    Section {
                        if let live = group.current {
                            TimelineView(.periodic(from: live.anchor, by: 1)) { context in
                                if let entry = live.reportingEntry(at: context.date, includingEmpty: true) {
                                    VisitRow(item: item, entry: entry, expanded: $expanded,
                                             status: live.status(context.date))
                                }
                            }
                            .id(live.id)
                        }
                        ForEach(group.entries) { entry in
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
                                Text(tr("今天", "Today")).font(type.headline)
                            } else if calendar.isDateInYesterday(day) {
                                Text(tr("昨天", "Yesterday")).font(type.headline)
                            }
                            Text(day, format: .dateTime.year().month().day())
                            Spacer()
                            // Visits remain whole here. Daily totals are split at midnight
                            // in the timeline, so don't label a whole overnight visit as one day.
                            Text(tr("\(group.count) 次专注", group.count == 1 ? "1 entry" : "\(group.count) entries"))
                        }
                        .textCase(nil)
                        #if os(macOS)
                        .font(type.subheadline.weight(.medium))
                        .foregroundStyle(type.secondary)
                        #endif
                    }
                }
            }
            .accessibilityIdentifier("library-detail")
            .task(id: id) {
                expanded.removeAll()
                guard let fromDay else { return }
                let active = current?.reportingEntry(at: .now, includingEmpty: true)
                let picked = item.entries.first { $0.id == fromVisit }
                let target = picked ?? active?.portion(on: fromDay, calendar: calendar) ?? item.entries.first {
                    $0.portion(on: fromDay, calendar: calendar) != nil
                }
                guard let target else { return }
                // Deep links should lay out the target at its final height before scrolling.
                var initial = Transaction()
                initial.disablesAnimations = true
                withTransaction(initial) { _ = expanded.insert(target.id) }
                if target.id != (current?.id ?? item.entries.first?.id) {
                    await Task.yield()
                    guard !Task.isCancelled, expanded.contains(target.id) else { return }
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

    private func header(_ item: SessionItem, current: Session?) -> some View {
        let title = VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: item.name).font(type.largeTitle.bold())
                .fixedSize(horizontal: false, vertical: true)
            Group {
                if let current {
                    TimelineView(.periodic(from: current.anchor, by: 1)) { context in
                        metrics(item, current: current.focusTotals(at: context.date))
                    }
                } else {
                    metrics(item, current: FocusTotals())
                }
            }
            .font(type.subheadline.monospacedDigit())
            .foregroundStyle(type.secondary)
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

/// Reveal the full-size text from its leading edge as the cell grows. A
/// transform of the text itself would distort the glyphs on long entries.
private struct VisitReveal: Transition {
    func body(content: Content, phase: TransitionPhase) -> some View {
        content.mask(alignment: .top) {
            Rectangle().scaleEffect(x: 1, y: phase.isIdentity ? 1 : 0, anchor: .top)
        }
    }
}

private struct VisitRow: View {
    @Environment(\.tomaType) private var type
    let item: SessionItem
    let entry: Entry
    @Binding var expanded: Set<UUID>
    var status: String? = nil
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var commands: LibraryCommands
    @Environment(\.calendar) private var calendar
    @Environment(\.tomaMotion) private var motion
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #else
    @State private var reviewing = false
    #endif

    private var feedback: SessionFeedback { store.model.feedback[entry.id] ?? SessionFeedback() }
    private var isExpanded: Bool { expanded.contains(entry.id) }
    private var start: String {
        TimelineFormat.clock(entry.date, in: calendar, seconds: entry.end.timeIntervalSince(entry.date) < 60)
    }
    private var end: String {
        status == nil ? TimelineFormat.endLabel(for: entry, in: calendar) : tr("现在", "Now")
    }
    private var goal: String {
        let goal = feedback.goal.trimmingCharacters(in: .whitespacesAndNewlines)
        return goal.isEmpty ? tr("专注记录", "Focus entry") : goal
    }

    private func toggleDetails() {
        // Let the list move following rows with the disclosure, without
        // scrolling the tapped header or collapsing an earlier entry.
        var change = Transaction(animation: motion.standard)
        change.scrollContentOffsetAdjustmentBehavior = .disabled
        withTransaction(change) {
            if isExpanded { expanded.remove(entry.id) }
            else { expanded.insert(entry.id) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: toggleDetails) {
                HStack(alignment: .top, spacing: 9) {
                    if let mood = feedback.mood {
                        MoodFace(mood: mood).frame(width: 36, height: 36)
                            .accessibilityLabel(mood.title)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(verbatim: status ?? goal).font(type.headline)
                                .foregroundStyle(status == nil ? Color.primary : Color.accentColor)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 2)
                            Text(duration(entry.seconds)).font(type.row.weight(.semibold))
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
                        .font(type.subheadline).foregroundStyle(type.secondary)
                        TimeStrip(spans: entry.spans).frame(maxWidth: 164).frame(height: 4)
                            .padding(.top, 3)
                    }
                    Image(systemName: "chevron.right")
                        .font(type.caption.weight(.medium)).foregroundStyle(type.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0)).padding(.top, 4)
                }
                .padding(.vertical, 4)
                .multilineTextAlignment(.leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(status == nil ? "visitRow" : "liveVisitRow")
            .accessibilityHint(isExpanded ? tr("收起明细", "Hide details") : tr("展开明细", "Show details"))
            if isExpanded {
                details
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(VisitReveal())
            } else if let preview = feedback.summaryPreview {
                // Exchange the preview and details below the stable disclosure button.
                Button(action: toggleDetails) {
                    Text(verbatim: preview).font(type.callout).foregroundStyle(type.secondary)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                        .padding(.leading, feedback.mood == nil ? 0 : 45)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint(tr("展开明细", "Show details"))
                .transition(motion.reduced ? .identity : .opacity)
            }
        }
        .padding(.vertical, 10)
        #if os(iOS)
        .sheet(isPresented: $reviewing) { FeedbackEditor(entryID: entry.id) }
        #endif
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            if status == nil { reflection }
            Divider()
            ForEach(segments) { segment in
                segmentRow(segment)
            }
            HStack {
                let time = duration(Int(entry.spans.sum()))
                Text(tr("总经过时间 \(time)", "Elapsed time \(time)"))
                    .foregroundStyle(type.secondary)
                Spacer()
                if status == nil {
                    Button(tr("删除这次专注", "Delete Focus Entry"), systemImage: "trash", role: .destructive) {
                        commands.prompt = .deleteVisit(item, entry)
                    }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).help(tr("删除这次专注", "Delete Focus Entry"))
                    .accessibilityIdentifier("deleteVisit")
                }
            }
            .font(type.subheadline)
        }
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
                Text(tr("专注回顾", "Reflection")).font(type.subheadline.weight(.medium))
                if let mood = feedback.mood {
                    Text(mood.title).font(type.subheadline).foregroundStyle(type.secondary)
                        .accessibilityIdentifier("savedMood")
                }
                Spacer()
                Label(hasNote ? tr("编辑总结", "Edit") : tr("添加总结", "Add"), systemImage: "square.and.pencil")
                    .font(type.subheadline).foregroundStyle(.tint)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("editFeedback")
        .accessibilityValue(feedback.mood?.title ?? tr("未评价", "Unrated"))
        if hasNote {
            Text(verbatim: feedback.note)
                .fixedSize(horizontal: false, vertical: true)
                #if os(macOS)
                .frame(maxWidth: 600, alignment: .leading)
                .lineSpacing(3)
                #endif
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
        return HStack(spacing: 8) {
            Circle().fill(span.kind.color).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 4) {
                Text(segment.label)
                Text(segment.timeRange(in: calendar)).monospacedDigit().font(type.caption).foregroundStyle(type.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 4) {
                Text(span.seconds < 1 ? tr("不足 1 秒", "Under 1s") : duration(Int(span.seconds))).monospacedDigit()
                    #if os(macOS)
                    .fontWeight(.medium)
                    #endif
                if span.kind == .rest, let goal = span.goal, span.seconds - goal >= 1 {
                    let extra = duration(Int(span.seconds - goal))
                    Text(tr("超出 \(extra)", "\(extra) over"))
                        .font(type.caption).foregroundStyle(type.secondary)
                }
            }
            .layoutPriority(1)
        }
        .font(type.row)
        .accessibilityElement(children: .combine)
    }
}

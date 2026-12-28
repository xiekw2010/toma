import SwiftUI

/// A window owns its selection. Only the library and the timer are shared.
enum LibraryRoute: Hashable {
    case page(Page), item(UUID), archive, search
}

/// One confirmation surface per window, shared by the sidebar, timeline and
/// detail. Retain the snapshot the user saw instead of acting on a new timer.
@MainActor
final class LibraryCommands: ObservableObject {
    struct DurationEdit: Identifiable {
        let id: UUID
        let name: String
        let minutes: Int
    }

    enum Prompt {
        case switchTo(SessionItem, UUID)
        case archive(SessionItem, UUID)
        case rename(SessionItem)
        case delete(SessionItem)
        case deleteVisit(SessionItem, Entry)

        var title: String {
            switch self {
            case .switchTo(let item, _): tr("切换到「\(item.name)」？", "Switch to “\(item.name)”?")
            case .archive: tr("结束当前专注并归档？", "End focus and archive this session?")
            case .rename: tr("重命名事项", "Rename Session")
            case .delete(let item): tr("删除「\(item.name)」？", "Delete “\(item.name)”?")
            case .deleteVisit: tr("删除这次专注？", "Delete this focus entry?")
            }
        }

        func message(_ model: Model) -> String {
            let warning = model.cloud
                ? tr("删除会同步到其他设备，且无法撤销。", "This deletion syncs to your other devices and can’t be undone.")
                : tr("此操作无法撤销。", "This can’t be undone.")
            switch self {
            case .switchTo:
                return tr("「\(model.live.name)」的有效专注会自动保存。没有有效专注时不新增记录。",
                          "Your focus time on “\(model.live.name)” will be saved automatically. No entry is added without focus time.")
            case .archive:
                return tr("有效专注会自动保存。没有任何有效记录的事项不会保留。",
                          "Your focus time will be saved automatically. Sessions without any focus time won’t be kept.")
            case .rename:
                return tr("所有日期中的名称会一同更新。", "This changes the name across all dates.")
            case .delete(let item):
                let count = item.entries.count
                let entries = count == 1 ? "the focus entry and its reflection" : "all \(count) focus entries and their reflections"
                return tr("将删除所有日期的 \(count) 次专注和个人总结。\(warning)", "This deletes \(entries). \(warning)")
            case .deleteVisit(let item, let entry):
                let format = Date.FormatStyle(date: .abbreviated, time: .shortened, locale: AppLanguage.current.locale)
                let range = "\(entry.date.formatted(format)) – \(entry.end.formatted(format))"
                let last = item.entries.count == 1 && !item.isActive(in: model)
                    ? tr("这是最后一条记录，整个事项也会删除。", "This is the last entry, so the session will also be deleted. ") : ""
                return tr("「\(item.name)」\n\(range)\n本次的所有轮次和个人总结都会删除。\(last)\(warning)",
                          "“\(item.name)”\n\(range)\nAll rounds and the reflection for this entry will be deleted. \(last)\(warning)")
            }
        }
    }

    @Published var prompt: Prompt?
    @Published var durationEdit: DurationEdit?
    @Published var failure: String?
    @Published var newName = ""

    func play(_ item: SessionItem, model: Binding<Model>) {
        let current = model.wrappedValue.live
        if !current.idle && current.sessionID != item.id {
            prompt = .switchTo(item, current.id)
        } else {
            model.wrappedValue.resumeSession(item.id)
        }
    }

    func toggleArchive(_ item: SessionItem, in store: Store) {
        if item.isActive(in: store.model) && !item.archived {
            prompt = .archive(item, store.model.live.id)
        } else {
            store.setArchived(item.id, !item.archived)
        }
    }
}

struct LibraryDialogs: ViewModifier {
    @Binding var model: Model
    @EnvironmentObject private var store: Store
    @StateObject private var commands = LibraryCommands()

    func body(content: Content) -> some View {
        content
            .environmentObject(commands)
            .sheet(item: $commands.durationEdit) { edit in
                DurationPicker(minutes: edit.minutes, sessionName: edit.name) { minutes in
                    store.setFocusMinutes(minutes, for: edit.id)
                }
                .onChange(of: model.library.contains { $0.id == edit.id }, initial: true) { _, exists in
                    if !exists { commands.durationEdit = nil }
                }
                #if os(iOS)
                .preferredColorScheme(model.appearance.colorScheme)
                #endif
            }
            .alert(commands.prompt?.title ?? "", isPresented: Binding(
                get: { commands.prompt != nil }, set: { if !$0 { commands.prompt = nil } }
            ), presenting: commands.prompt) { prompt in
                switch prompt {
                case .switchTo(let item, let expected):
                    Button(tr("结束并切换", "End and Switch")) {
                        guard timerUnchanged(expected) else { return }
                        model.resumeSession(item.id)
                    }
                case .archive(let item, let expected):
                    Button(tr("结束并归档", "End and Archive")) {
                        guard timerUnchanged(expected) else { return }
                        store.setArchived(item.id, true)
                    }
                case .rename(let item):
                    TextField(tr("事项名称", "Session name"), text: $commands.newName)
                    Button(tr("保存", "Save")) {
                        store.renameSession(item.id, to: commands.newName.trimmingCharacters(in: .whitespacesAndNewlines))
                    }
                    .disabled(commands.newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                case .delete(let item):
                    Button(tr("删除", "Delete"), role: .destructive) { remove { try store.deleteSession(item) } }
                case .deleteVisit(let item, let entry):
                    Button(tr("删除", "Delete"), role: .destructive) {
                        guard let current = model.library.first(where: { $0.id == item.id }),
                              current == item else {
                            commands.failure = tr("记录已更新，请核对后再删除。", "This record changed. Review it before deleting.")
                            return
                        }
                        remove { try store.deleteEntry(entry) }
                    }
                }
                Button(tr("取消", "Cancel"), role: .cancel) {}
            } message: { prompt in
                Text(verbatim: prompt.message(model))
            }
            .alert(tr("操作未完成", "Couldn’t Complete Action"), isPresented: Binding(
                get: { commands.failure != nil }, set: { if !$0 { commands.failure = nil } }
            )) {
                Button(tr("好", "OK"), role: .cancel) {}
            } message: {
                Text(commands.failure ?? "")
            }
    }

    private func timerUnchanged(_ expected: UUID) -> Bool {
        guard model.live.id == expected else {
            commands.failure = tr("计时状态已更新，请重新选择。", "The timer changed. Please try again.")
            return false
        }
        return true
    }

    private func remove(_ action: () throws -> Void) {
        do {
            try action()
        } catch StoreError.entryChanged {
            commands.failure = tr("记录已更新，请核对后再删除。", "This record changed. Review it before deleting.")
        } catch {
            commands.failure = tr("记录已保留，请检查本机存储后重试。", "Nothing was deleted. Check your device storage and try again.")
        }
    }
}

extension SessionItem {
    func isActive(in model: Model) -> Bool { !model.live.idle && model.live.sessionID == id }
}

struct SessionPlayButton: View {
    @Environment(\.tomaType) private var type
    @Environment(\.tomaMotion) private var motion
    @Environment(\.colorScheme) private var scheme
    #if os(macOS)
    @State private var hovering = false
    #endif
    let item: SessionItem
    @Binding var model: Model
    var prominent = false
    @EnvironmentObject private var commands: LibraryCommands

    private var timerColor: Color {
        if model.live.resting { return scheme == .dark ? .mint : .tea }
        return scheme == .dark ? .tomato : .tomatoInk
    }

    var body: some View {
        let active = item.isActive(in: model)
        Group {
            if prominent {
                Button {
                    commands.play(item, model: $model)
                } label: {
                    Label(active ? tr("回到计时器", "Back to Timer") : tr("继续专注", "Resume Focus"), systemImage: active ? "timer" : "play.fill")
                        .font(type.headline)
                        .labelStyle(.titleAndIcon)
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(minWidth: 96)
                        #if os(iOS)
                        .frame(maxWidth: UIDevice.current.userInterfaceIdiom == .phone ? .infinity : nil)
                        #endif
                }
                .buttonStyle(.glassProminent).buttonBorderShape(.capsule).controlSize(.large)
            } else {
                Button {
                    commands.play(item, model: $model)
                } label: {
                    if active {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            Text(verbatim: model.displayedSession.timer(context.date))
                                .font(type.subheadline.monospacedDigit().weight(.medium))
                                .lineLimit(1)
                                .transaction { $0.animation = nil }
                        }
                        .foregroundStyle(timerColor)
                        .animation(motion.standard, value: model.live.resting)
                    } else {
                        Image(systemName: "play.fill")
                            .font(type.caption.bold()).foregroundStyle(.tint)
                            #if os(iOS)
                            .frame(width: 34, height: 34)
                            #else
                            .frame(width: 24, height: 24)
                            #endif
                            #if os(macOS)
                            .background(Color.tomato.opacity(hovering ? 0.21 : 0.12), in: .circle)
                            .scaleEffect(hovering && !motion.reduced ? 1.06 : 1)
                            .animation(motion.quick, value: hovering)
                            .onHover { hovering = $0 }
                            #else
                            .background(Color.tomato.opacity(0.12), in: .circle)
                            #endif
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(active ? tr("回到计时器", "Back to Timer") : tr("继续专注 · \(item.name)", "Resume focus on \(item.name)"))
                .help(active ? tr("回到计时器", "Back to Timer") : tr("继续专注", "Resume Focus"))
            }
        }
        .accessibilityIdentifier(prominent ? "library-continue" : "library-play")
    }
}

struct SessionDurationButton: View {
    let id: UUID
    let name: String
    let minutes: Int
    @EnvironmentObject private var commands: LibraryCommands

    var body: some View {
        Button(tr("专注时长 · \(minutes) 分钟", "Focus Duration · \(minutes) min"), systemImage: "clock") {
            commands.durationEdit = .init(id: id, name: name, minutes: minutes)
        }
        .accessibilityIdentifier("library-focus-duration")
    }
}

struct SessionMenu: View {
    let item: SessionItem
    @Binding var model: Model
    @EnvironmentObject private var commands: LibraryCommands
    @EnvironmentObject private var store: Store

    var body: some View {
        Button(item.isActive(in: model) ? tr("回到计时器", "Back to Timer") : tr("继续专注", "Resume Focus"), systemImage: "play.fill") {
            commands.play(item, model: $model)
        }
        SessionDurationButton(id: item.id, name: item.name, minutes: model.focusMinutes(for: item))
        Divider()
        if !item.archived {
            Button(item.pinned ? tr("取消置顶", "Unpin") : tr("置顶", "Pin"), systemImage: item.pinned ? "pin.slash" : "pin") {
                store.setPinned(item.id, !item.pinned)
            }
        }
        Button(tr("重命名", "Rename"), systemImage: "pencil") {
            commands.newName = item.name
            commands.prompt = .rename(item)
        }
        Button(item.archived ? tr("恢复", "Restore") : tr("归档", "Archive"), systemImage: item.archived ? "arrow.up.bin" : "archivebox") {
            commands.toggleArchive(item, in: store)
        }
        Divider()
        Button(tr("删除事项…", "Delete Session…"), systemImage: "trash", role: .destructive) {
            commands.prompt = .delete(item)
        }
        .disabled(item.isActive(in: model))
    }
}

#if os(iOS)
private struct PhoneLibraryRow: View {
    let item: SessionItem
    @Binding var model: Model
    let subtitle: String
    let open: () -> Void
    @EnvironmentObject private var commands: LibraryCommands
    @Environment(\.visibleLibraryTimer) private var visibleTimer
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        Group {
            if let current = item.currentVisit(model.live) {
                TimelineView(.periodic(from: .now, by: 1)) { tick in
                    content(current.focusTotals(at: tick.date), timer: model.displayedSession.timer(tick.date))
                }
                .onScrollVisibilityChange { visible in
                    if visible { visibleTimer.wrappedValue = current.id }
                    else if visibleTimer.wrappedValue == current.id { visibleTimer.wrappedValue = nil }
                }
                .onDisappear {
                    if visibleTimer.wrappedValue == current.id { visibleTimer.wrappedValue = nil }
                }
                .id(current.id)
            } else {
                content(FocusTotals(), timer: nil)
            }
        }
        .padding(.vertical, item.pinned ? 16 : 12)
        .padding(.horizontal, 16)
        .background(Color(uiColor: .secondarySystemGroupedBackground),
                    in: .rect(cornerRadius: item.pinned ? 23 : 0))
        .padding(.vertical, item.pinned ? 4 : 0)
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
        .listRowSeparator(item.pinned ? .hidden : .automatic)
    }

    private func content(_ live: FocusTotals, timer: String?) -> some View {
        let count = item.completed + live.completed
        let layout = size.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 10))
        return VStack(alignment: .leading, spacing: 12) {
            layout {
                Button(action: open) {
                    VStack(alignment: .leading, spacing: 5) {
                        title(count)
                        Text(verbatim: timer == nil ? subtitle : liveSubtitle(item.seconds + live.seconds))
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(size.isAccessibilitySize ? nil : 2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .multilineTextAlignment(.leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("library-row")
                playButton(timer)
            }
            if item.pinned, let latest = item.entries.first,
               let note = model.feedback[latest.id]?.summaryPreview {
                Divider()
                Button(action: open) {
                    Label {
                        Text(verbatim: note).lineLimit(size.isAccessibilitySize ? 3 : 1)
                    } icon: {
                        Image(systemName: "quote.opening").imageScale(.small)
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func title(_ count: Int) -> some View {
        let name = Text(verbatim: item.name)
            .font(item.pinned ? .title3.weight(.semibold) : .body.weight(.semibold))
        let tomatoes = CompletedTomatoes(count: count, limit: 5, size: item.pinned ? 20 : 17)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 7) {
                name.lineLimit(1)
                if count > 0 { tomatoes }
            }.fixedSize()
            VStack(alignment: .leading, spacing: 3) {
                name.lineLimit(2).truncationMode(.middle)
                if count > 0 { tomatoes }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.name), \(completedPomodoros(count))")
    }

    private func liveSubtitle(_ seconds: Int) -> String {
        let state: String
        switch model.live.phase {
        case .paused: state = tr("已暂停", "Paused")
        case .resting: state = tr("休息中", "On break")
        case .retry: state = tr("待继续", "Ready")
        default: state = tr("专注中", "Focusing")
        }
        let time = duration(seconds)
        return tr("\(state) · 累计 \(time)", "\(state) · \(time) total")
    }

    private func playButton(_ timer: String?) -> some View {
        let minutes = model.focusMinutes(for: item)
        let value = timer ?? tr("\(minutes) 分钟", "\(minutes) min")
        let resting = timer != nil && model.live.resting
        let color: Color = resting ? .tea : .tomatoInk
        let symbol = resting ? "cup.and.saucer.fill" : (timer != nil ? "timer" : "play.fill")
        return Button { commands.play(item, model: $model) } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol).imageScale(.small)
                Text(verbatim: value).monospacedDigit().lineLimit(1)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(timer != nil ? Color.white : scheme == .dark ? Color.tomato : color)
            .padding(.horizontal, 13)
            .frame(minHeight: 36)
            .background(timer != nil ? color : Color.tomato.opacity(0.12), in: .capsule)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityIdentifier("library-play")
        .accessibilityLabel(timer != nil ? tr("回到计时器", "Back to Timer") : tr("继续专注 · \(item.name)", "Resume focus on \(item.name)"))
        .accessibilityValue(value)
    }
}
#endif

private struct LibraryRow: View {
    @Environment(\.tomaType) private var type
    @Environment(\.tomaMotion) private var motion
    let item: SessionItem
    @Binding var model: Model
    let sidebar: Bool
    let showSummary: Bool
    let open: (LibraryRoute) -> Void
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var commands: LibraryCommands
    #if os(macOS)
    @State private var hovering = false
    private var hidePlay: Bool { sidebar && !hovering && !item.isActive(in: model) }
    #endif

    private func subtitle(compact: Bool = false) -> String {
        let day = item.lastUsed
        let sameYear = Calendar.current.isDate(day, equalTo: .now, toGranularity: .year)
        let format: Date.FormatStyle = compact && sameYear ? .dateTime.month().day() : .dateTime.year().month().day()
        let when = Calendar.current.isDateInToday(day) ? tr("今天", "Today") :
            Calendar.current.isDateInYesterday(day) ? tr("昨天", "Yesterday") : day.formatted(format.locale(AppLanguage.current.locale))
        let time = duration(item.seconds)
        return tr("\(when) · 累计 \(time)", "\(when) · \(time) total")
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 7) {
                if item.archived || (item.pinned && (showSummary || sidebar)) {
                    Image(systemName: item.archived ? "archivebox" : "pin.fill")
                        .imageScale(.small)
                        .foregroundStyle(type.secondary)
                }
                Text(verbatim: item.name)
                    .fontWeight(sidebar ? .regular : .medium)
                    .lineLimit(sidebar ? 1 : 2)
                    .truncationMode(.middle)
            }
            if !sidebar {
                Group {
                    if item.isActive(in: model) {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            let seconds = item.seconds + model.live.focusTotals(at: context.date).seconds
                            let time = duration(seconds)
                            Text(tr("累计 \(time)", "\(time) total"))
                        }
                    } else {
                        Text(verbatim: subtitle())
                    }
                }
                .font(type.subheadline.monospacedDigit()).foregroundStyle(type.secondary)
                .lineLimit(2)
                if showSummary, let latest = item.entries.first, let note = model.feedback[latest.id]?.summaryPreview {
                    Text(verbatim: note).font(type.subheadline).lineLimit(2)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .multilineTextAlignment(.leading)
        .contentShape(.rect)
    }

    private var regularRow: some View {
        HStack(spacing: 8) {
            if sidebar {
                text
            } else {
                Button { open(.item(item.id)) } label: { text }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("library-row")
            }
            if item.archived && !showSummary {
                Button(tr("恢复", "Restore")) { commands.toggleArchive(item, in: store) }
                    .buttonStyle(.borderless)
            }
            SessionPlayButton(item: item, model: $model)
                #if os(macOS)
                .fixedSize()
                .layoutPriority(1)
                .opacity(hidePlay ? 0 : 1)
                .offset(x: hidePlay && !motion.reduced ? 5 : 0)
                .animation(motion.quick, value: hovering)
                #endif
        }
        .padding(.vertical, sidebar ? 1 : 6)
    }

    var body: some View {
        Group {
            #if os(iOS)
            if UIDevice.current.userInterfaceIdiom == .phone && !sidebar && !showSummary && !item.archived {
                PhoneLibraryRow(item: item, model: $model, subtitle: subtitle(compact: true)) { open(.item(item.id)) }
            } else {
                regularRow
            }
            #else
            regularRow
            #endif
        }
        .contentShape(.rect)
        #if os(macOS)
        .onHover { hovering = $0 }
        #endif
        .contextMenu { SessionMenu(item: item, model: $model) }
        #if os(iOS)
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            if !item.archived {
                Button(item.pinned ? tr("取消置顶", "Unpin") : tr("置顶", "Pin"), systemImage: item.pinned ? "pin.slash" : "pin") {
                    store.setPinned(item.id, !item.pinned)
                }.tint(.orange)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(item.archived ? tr("恢复", "Restore") : tr("归档", "Archive"), systemImage: item.archived ? "arrow.up.bin" : "archivebox") {
                commands.toggleArchive(item, in: store)
            }.tint(.blue)
        }
        #endif
    }
}

/// The two groups have independent, local disclosure and length preferences.
/// The visible prefix can be reordered without losing the rest of the pins.
struct LibraryGroups: View {
    @Environment(\.tomaType) private var type
    @Environment(\.tomaMotion) private var motion
    @Binding var model: Model
    let items: [SessionItem]
    var sidebar = false
    var open: (LibraryRoute) -> Void = { _ in }
    @EnvironmentObject private var store: Store
    @AppStorage("library.pin.expanded") private var pinsOpen = true
    @AppStorage("library.recent.expanded") private var recentsOpen = true
    @AppStorage("library.pin.all") private var allPins = false
    @AppStorage("library.recent.all") private var allRecents = false

    var body: some View {
        let visible = items.filter { !$0.archived }
        group(visible.filter(\.pinned), pins: true, expanded: $pinsOpen, all: $allPins)
        group(visible.filter { !$0.pinned }, pins: false, expanded: $recentsOpen, all: $allRecents)
    }

    @ViewBuilder private func group(_ source: [SessionItem], pins: Bool,
                                    expanded: Binding<Bool>, all: Binding<Bool>) -> some View {
        if !source.isEmpty {
            let title = pins ? tr("已置顶", "Pinned") : tr("最近", "Recent")
            if sidebar {
                Section(isExpanded: expanded) {
                    groupRows(source, pins: pins, all: all)
                } header: {
                    Text(title)
                        #if os(macOS)
                        .font(type.subheadline.weight(.semibold))
                        .foregroundStyle(type.secondary)
                        #endif
                }
            } else {
                Section {
                    if expanded.wrappedValue { groupRows(source, pins: pins, all: all) }
                } header: {
                    Button { withAnimation(motion.standard) { expanded.wrappedValue.toggle() } } label: {
                        HStack(spacing: 5) {
                            Text(title)
                            Image(systemName: "chevron.right").imageScale(.small)
                                .rotationEffect(.degrees(expanded.wrappedValue ? 90 : 0))
                        }
                        .contentShape(.rect)
                    }
                    .textCase(nil)
                    #if os(iOS)
                    .font(UIDevice.current.userInterfaceIdiom == .phone ? .title3.weight(.semibold) : nil)
                    .foregroundStyle(UIDevice.current.userInterfaceIdiom == .phone ? Color.primary : .secondary)
                    #endif
                    .buttonStyle(.plain)
                    .accessibilityValue(expanded.wrappedValue ? tr("已展开", "Expanded") : tr("已折叠", "Collapsed"))
                }
            }
        }
    }

    @ViewBuilder private func groupRows(_ source: [SessionItem], pins: Bool, all: Binding<Bool>) -> some View {
        let shown = all.wrappedValue ? source : Array(source.prefix(5))
        if pins {
            rows(shown).onMove { offsets, index in
                var ids = source.map(\.id)
                ids.move(fromOffsets: offsets, toOffset: index)
                store.reorderPinned(ids)
            }
        } else {
            rows(shown)
        }
        if source.count > 5 {
            Button(all.wrappedValue ? tr("显示更少", "Show less") : tr("显示更多", "Show more")) {
                withAnimation(motion.standard) { all.wrappedValue.toggle() }
            }
            .foregroundStyle(type.secondary)
            .font(type.subheadline)
            .buttonStyle(.plain)
            .accessibilityIdentifier(pins ? "togglePins" : "toggleRecents")
        }
    }

    private func rows(_ items: [SessionItem]) -> some DynamicViewContent {
        ForEach(items) { item in
            LibraryRow(item: item, model: $model, sidebar: sidebar, showSummary: false, open: open)
                .tag(LibraryRoute.item(item.id))
        }
    }
}

struct SessionBrowser: View {
    @Environment(\.tomaType) private var type
    @Environment(\.tomaMotion) private var motion
    @Binding var model: Model
    var archived = false
    var focusSearch = false
    @State private var route: LibraryRoute?
    @State private var query = ""
    @FocusState private var searching: Bool

    var body: some View {
        #if os(macOS)
        DetailSwap(selection: route, forward: route != nil) {
            if case .item(let id) = route, model.library.contains(where: { $0.id == id }) {
                SessionDetail(id: id, model: $model, embedded: true) { route = nil }
            } else {
                browser.onAppear { route = nil }
            }
        }
        #else
        browser.navigationDestination(item: $route) { route in
            switch route {
            case .item(let id): SessionDetail(id: id, model: $model)
            case .archive: SessionBrowser(model: $model, archived: true)
            default: EmptyView()
            }
        }
        #endif
    }

    @ViewBuilder private var browser: some View {
        let library = model.library
        let source = archived ? library.filter(\.archived) : library
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        List {
            #if os(iOS)
            if UIDevice.current.userInterfaceIdiom == .phone && !archived && text.isEmpty {
                Section {
                    PhoneToday(model: $model)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            }
            #endif
            if !text.isEmpty {
                let matches = source.filter { self.matches($0, text: text) }.sorted { $0.lastUsed > $1.lastUsed }
                if matches.isEmpty {
                    ContentUnavailableView {
                        Label(tr("没有搜索结果", "No Results"), systemImage: "magnifyingglass")
                    } description: {
                        Text(tr("没有找到与「\(text)」匹配的事项。", "No sessions match “\(text)”."))
                    }
                } else {
                    Section(tr("搜索结果", "Search Results")) {
                        rows(matches, summary: true)
                    }
                }
            } else if archived {
                if source.isEmpty {
                    ContentUnavailableView(tr("还没有已归档的事项", "No Archived Sessions"), systemImage: "archivebox")
                } else {
                    Section {
                        rows(source, summary: false)
                    } header: {
                        Text(tr("专注记录和个人总结仍保留在时间轴里。", "Your focus entries and reflections stay in the timeline."))
                            #if os(macOS)
                            .font(type.subheadline)
                            #endif
                    }
                }
            } else if !library.contains(where: { !$0.archived }) {
                ContentUnavailableView {
                    Label(tr("还没有事项", "No Sessions Yet"), systemImage: "timer")
                } actions: {
                    Button(tr("去专注", "Go to Focus")) { model.tab = .focus }.buttonStyle(.glass)
                }
            } else {
                LibraryGroups(model: $model, items: library) { route = $0 }
            }
        }
        .accessibilityIdentifier("library")
        .animation(motion.standard, value: model.organization)
        .navigationTitle(archived ? tr("已归档", "Archived") : Page.sessions.title)
        #if os(iOS)
        .toolbarTitleDisplayMode(!archived && UIDevice.current.userInterfaceIdiom == .phone ? .inlineLarge : .automatic)
        .listSectionSpacing(!archived && UIDevice.current.userInterfaceIdiom == .phone ? .custom(14) : .default)
        #endif
        .searchable(text: $query, prompt: Text(tr("搜索名称、目标或总结", "Name, goal or reflection")))
        .searchFocused($searching)
        .onAppear { if focusSearch { searching = true } }
        .toolbar {
            if !archived {
                #if os(iOS)
                if text.isEmpty && library.filter(\.pinned).count > 1 {
                    ToolbarItem(placement: .secondaryAction) { EditButton() }
                }
                #endif
                ToolbarItemGroup(placement: .primaryAction) {
                    #if os(iOS)
                    Button(tr("已归档", "Archived"), systemImage: "archivebox") { route = .archive }
                    #endif
                    Button(tr("新建专注", "New Session"), systemImage: "plus") { model.tab = .focus }
                        .disabled(!model.live.idle)
                }
            }
        }
    }

    private func rows(_ source: [SessionItem], summary: Bool) -> some View {
        ForEach(source) { item in
            LibraryRow(item: item, model: $model, sidebar: false, showSummary: summary) { route = $0 }
        }
    }

    private func matches(_ item: SessionItem, text: String) -> Bool {
        item.name.localizedStandardContains(text) || item.entries.contains { entry in
            guard let feedback = model.feedback[entry.id] else { return false }
            return feedback.goal.localizedStandardContains(text) || feedback.note.localizedStandardContains(text)
        }
    }
}

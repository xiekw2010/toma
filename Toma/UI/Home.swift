import SwiftUI

/// Apply motion to the control that changed, never to the shared timer model.
struct TomaMotion: Equatable {
    let reduced: Bool
    // Springs can change course on a second tap without restarting at zero velocity.
    var quick: Animation? { reduced ? nil : .smooth(duration: 0.20) }
    var standard: Animation? { reduced ? nil : .smooth(duration: 0.36) }
    var accent: Animation? { reduced ? nil : .spring(duration: 0.42, bounce: 0.12) }
    var reveal: AnyTransition {
        guard !reduced else { return .identity }
        return .asymmetric(insertion: .opacity.combined(with: .offset(y: 7)),
                           removal: .opacity.combined(with: .offset(y: -3)).animation(quick))
    }
}

extension EnvironmentValues {
    var tomaMotion: TomaMotion { TomaMotion(reduced: accessibilityReduceMotion) }
}

#if os(macOS)
/// Keep a single navigation stack and toolbar. Only the contents change.
/// Drilling into a record and going back travel in opposite directions.
struct DetailSwap<Key: Hashable, Content: View>: View {
    let selection: Key
    var forward: Bool? = nil
    @ViewBuilder let content: Content
    @Environment(\.tomaMotion) private var motion

    private var transition: AnyTransition {
        guard !motion.reduced else { return .identity }
        let shift: CGFloat = forward.map { $0 ? 22 : -22 } ?? 0
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(x: shift, y: forward == nil ? 9 : 0)),
            removal: .opacity.animation(motion.quick))
    }

    var body: some View {
        ZStack {
            content.id(selection).transition(transition)
        }
        .animation(motion.standard, value: selection)
    }
}
#endif

private struct SidebarHover: ViewModifier {
    #if os(macOS)
    @Environment(\.tomaMotion) private var motion
    @State private var hovering = false
    #endif

    func body(content: Content) -> some View {
        #if os(macOS)
        content
            .background {
                RoundedRectangle(cornerRadius: 10)
                    .fill(.primary.opacity(hovering ? 0.06 : 0))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 2)
                    .animation(motion.quick, value: hovering)
            }
            .onHover { hovering = $0 }
        #else
        content
        #endif
    }
}

extension Color {
    static let tomato = Color(red: 240 / 255, green: 80 / 255, blue: 56 / 255)
    static let tomatoInk = Color(red: 198 / 255, green: 54 / 255, blue: 36 / 255)
    static let tea = Color(red: 5 / 255, green: 133 / 255, blue: 109 / 255)
}

enum Page: String, CaseIterable, Identifiable {
    case focus = "专注"
    case sessions = "Session"
    case timeline = "时间轴"
    case stats = "统计"
    case settings = "设置"
    var id: Self { self }
    var title: String {
        switch self {
        case .focus: tr("专注", "Focus")
        case .sessions: tr("事项", "Sessions")
        case .timeline: tr("时间轴", "Timeline")
        case .stats: tr("统计", "Stats")
        case .settings: tr("设置", "Settings")
        }
    }
    var symbol: String {
        switch self {
        case .focus: "timer"
        case .sessions: "rectangle.stack"
        case .timeline: "calendar"
        case .stats: "chart.bar.fill"
        case .settings: "gearshape"
        }
    }
}

func completedPomodoros(_ count: Int) -> String {
    tr("\(count) 个完整番茄", count == 1 ? "1 Pomodoro" : "\(count) Pomodoros")
}

struct CompletedTomatoes: View {
    @Environment(\.tomaType) private var type
    let count: Int
    var limit = 8
    var size: CGFloat = 20
    var showOverflow = true
    @Environment(\.tomaMotion) private var motion

    var body: some View {
        let visible = min(limit, max(0, count))
        HStack(spacing: 2) {
            ForEach(0..<visible, id: \.self) { _ in
                Image(decorative: "Tomato")
                    .renderingMode(.original)
                    .resizable()
                    .scaledToFit()
                    .frame(minWidth: 0, maxWidth: size, maxHeight: size)
                    .transition(motion.reduced ? .identity : .asymmetric(insertion: .scale(scale: 0.66).combined(with: .opacity),
                                            removal: .identity))
            }
            if showOverflow && count > visible {
                Text(verbatim: "+\(count - visible)")
                    .font(type.subheadline.weight(.medium).monospacedDigit())
                    .dynamicTypeSize(...DynamicTypeSize.xLarge)
                    .foregroundStyle(type.secondary)
                    .lineLimit(1)
                    .padding(.leading, 2)
                    .layoutPriority(1)
                    .contentTransition(motion.reduced ? .identity : .numericText())
            }
        }
        .frame(height: visible > 0 ? max(size, type.minimum + 4) : 0)
        .animation(motion.accent, value: count)
        .accessibilityHidden(true)
    }
}

#if os(iOS)
extension EnvironmentValues {
    @Entry var visibleLibraryTimer: Binding<UUID?> = .constant(nil)
}

/// The clock updates independently of the mascot. Only animate an idle,
/// visible card, never a running timer or a background tab.
private struct TodayTomato: View {
    let count: Int
    let idle: Bool
    @Environment(\.scenePhase) private var scene
    @Environment(\.tomaMotion) private var motion
    @State private var play = 0
    @State private var breathing = false
    @State private var visible = false

    private var animated: Bool {
        #if DEBUG
        if isStaticUITest { return false }
        #endif
        return visible && idle && scene == .active && !motion.reduced
    }

    var body: some View {
        MoodFace(mood: idle && count > 1 ? .focused : .neutral, play: play)
            .scaledToFit()
            .scaleEffect(y: breathing ? 1.025 : 1, anchor: .bottom)
            .rotationEffect(.degrees(breathing ? -1 : 0), anchor: .bottom)
            .onScrollVisibilityChange { visible = $0 }
            .task(id: animated) {
                guard animated else { breathing = false; return }
                while !Task.isCancelled {
                    withAnimation(.easeInOut(duration: 3.6)) { breathing.toggle() }
                    do { try await Task.sleep(for: .seconds(3.8)) } catch { return }
                    if !breathing { play += 1 }
                }
            }
            .accessibilityHidden(true)
    }
}

struct PhoneToday: View {
    @Binding var model: Model
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.tomaMotion) private var motion
    private var dark: Bool { scheme == .dark }
    private var tint: Color {
        dark ? Color(red: 1, green: 0.71, blue: 0.62) : Color(red: 0.62, green: 0.25, blue: 0.17)
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: model.live.phase == .running ? 1 : 60)) { tick in
            let totals = model.todayTotals(at: tick.date)
            Button { model.tab = .stats } label: {
                HStack(spacing: 8) {
                    if !textSize.isAccessibilitySize {
                        TodayTomato(count: totals.completed, idle: model.live.idle && model.tab == .sessions)
                            .containerRelativeFrame(.horizontal) { width, _ in
                                min(134, max(86, (width - 40) * 0.33))
                            }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(tr("今日专注", "Focus today"))
                            .font(.subheadline.weight(.semibold))
                        elapsed(totals.seconds)
                        harvest(totals.completed)
                    }
                    .foregroundStyle(tint)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .layoutPriority(1)
                    Image(systemName: "chevron.right")
                        .font(.footnote.bold()).foregroundStyle(tint.opacity(0.78))
                }
                .multilineTextAlignment(.leading)
                .padding(.leading, textSize.isAccessibilitySize ? 18 : 4)
                .padding(.trailing, 16)
                .padding(.vertical, 6)
                .frame(minHeight: 128)
                .background {
                    let colors = dark
                        ? [Color(red: 0.38, green: 0.17, blue: 0.13), Color(red: 0.17, green: 0.12, blue: 0.14)]
                        : [Color(red: 1, green: 0.87, blue: 0.8), Color(red: 1, green: 0.97, blue: 0.96)]
                    LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing)
                    Canvas { context, size in
                        let scale = CGAffineTransform(scaleX: size.width / 400, y: size.height / 138)
                        var lines = Path()
                        for offset: CGFloat in [0, 12] {
                            lines.move(to: CGPoint(x: -6, y: 78 - offset))
                            lines.addQuadCurve(to: CGPoint(x: 132 - offset, y: -6),
                                               control: CGPoint(x: 30, y: 38 - offset))
                            lines.move(to: CGPoint(x: 308 - offset, y: 140))
                            lines.addCurve(to: CGPoint(x: 404, y: 90 - offset),
                                           control1: CGPoint(x: 358, y: 128),
                                           control2: CGPoint(x: 340, y: 102 - offset))
                        }
                        context.stroke(lines.applying(scale), with: .color(.white.opacity(dark ? 0.08 : 0.48)), lineWidth: 0.8)
                    }
                }
                .clipShape(.rect(cornerRadius: 26))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("library-today")
            .accessibilityLabel(tr("今日专注，查看统计", "Focus today, view stats"))
            .accessibilityValue("\(duration(totals.seconds)), \(completedPomodoros(totals.completed))")
        }
        .scrollTransition(.interactive, axis: .vertical) { [reduced = motion.reduced] view, phase in
            view.scaleEffect(!reduced && phase == .topLeading ? 0.94 : 1, anchor: .bottom)
                .opacity(!reduced && phase == .topLeading ? 0.2 : 1)
        }
    }

    private func elapsed(_ seconds: Int) -> some View {
        let text = duration(seconds)
        var styled = AttributedString(text)
        styled.font = .headline
        for range in text.ranges(of: #/[0-9]+/#) {
            if let digits = Range(range, in: styled) {
                styled[digits].font = .system(.largeTitle, design: .rounded, weight: .bold).monospacedDigit()
            }
        }
        return Text(styled).foregroundStyle(Color.primary)
            .lineLimit(textSize.isAccessibilitySize ? nil : 1).minimumScaleFactor(0.72)
    }

    @ViewBuilder private func harvest(_ count: Int) -> some View {
        if count == 0 {
            Text(tr("从第一颗番茄开始", "Start your first Pomodoro")).font(.subheadline)
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 7) {
                    CompletedTomatoes(count: count, limit: 5, showOverflow: false)
                    Text(tr("\(count) 个番茄", count == 1 ? "1 Pomodoro" : "\(count) Pomodoros"))
                }.fixedSize()
                Label {
                    Text(tr("\(count) 个番茄", count == 1 ? "1 Pomodoro" : "\(count) Pomodoros"))
                } icon: { CompletedTomatoes(count: 1) }
            }
            .font(.subheadline.weight(.medium))
        }
    }
}
#endif

private struct Today: View {
    @Environment(\.tomaType) private var type
    @Binding var model: Model
    var body: some View {
        TimelineView(.periodic(from: .now, by: model.live.phase == .running ? 1 : 60)) { _ in
            summary(model.todayTotals(at: .now))
        }
    }

    private func summary(_ totals: FocusTotals) -> some View {
        let time = duration(totals.seconds)
        return Button {
            model.tab = .stats
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(tr("今日专注", "Focus today"))
                        .lineLimit(1)
                        #if os(iOS)
                        .minimumScaleFactor(0.65)
                        #endif
                    Spacer()
                    Image(systemName: "chevron.right")
                }
                .font(type.subheadline).foregroundStyle(type.secondary)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                #if os(macOS)
                ViewThatFits(in: .horizontal) {
                    Text(time).fixedSize()
                    Text(verbatim: clockString(Double(totals.seconds)))
                }
                .font(.system(size: type.minimum + 7, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                #else
                Text(time)
                    .font(.system(size: 21, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.66)
                #endif
                CompletedTomatoes(count: totals.completed)
            }
            .padding(18)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .modifier(SidebarHover())
        .accessibilityLabel(tr("查看统计", "View stats"))
        .accessibilityValue(tr("今日专注 \(time)，完整番茄 \(totals.completed) 个",
                                "Focus today, \(time), \(completedPomodoros(totals.completed))"))
    }
}

private struct ReturnToTimer: View {
    @Environment(\.tomaType) private var type
    @Environment(\.tomaMotion) private var motion
    @Binding var model: Model
    private var symbol: String {
        switch model.live.phase {
        case .paused: "pause.circle.fill"
        case .resting: "cup.and.saucer.fill"
        case .retry: "arrow.clockwise"
        default: "timer"
        }
    }
    var body: some View {
        Button {
            model.tab = .focus
        } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .foregroundStyle(model.accent)
                    .contentTransition(motion.reduced ? .identity : .symbolEffect(.replace))
                    .animation(motion.quick, value: symbol)
                    .accessibilityLabel(model.live.status(.now))
                Text(verbatim: model.live.name).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 1)
                TimelineView(.periodic(from: .now, by: 1)) { view in
                    Text(verbatim: model.displayedSession.timer(view.date)).monospacedDigit().lineLimit(1)
                        #if os(macOS)
                        .fixedSize()
                        #else
                        .minimumScaleFactor(0.75)
                        #endif
                }
                .layoutPriority(1)
                Image(systemName: "chevron.right").imageScale(.small)
            }
            .font(type.subheadline.weight(.medium))
            .foregroundStyle(.primary)
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .modifier(SidebarHover())
        .accessibilityHint(tr("回到计时器", "Back to Timer"))
    }
}

struct Home: View {
    @Binding var model: Model
    @EnvironmentObject private var store: Store
    #if os(iOS)
    @State private var reflection: Entry?
    // Keep these above the adaptive navigation tree. Resizing or rotating an
    // iPad changes the navigation layout without replacing the window's state.
    @State private var controls = WindowControls()

    private var windowModel: Binding<Model> {
        Binding(
            get: { controls.project(model) },
            set: { edit, transaction in
                var local = controls
                let shared = local.accept(edit, over: model)
                if local != controls { $controls.transaction(transaction).wrappedValue = local }
                if let shared { $model.transaction(transaction).wrappedValue = shared }
            }
        )
    }
    #else
    @Environment(\.openWindow) private var openWindow
    #endif

    private func finishSession(_ id: UUID) {
        guard let entry = store.finishSession(id) else { return }
        #if os(iOS)
        reflection = entry
        #else
        openWindow.openFeedback(for: entry.id, in: store)
        #endif
    }

    var body: some View {
        #if os(iOS)
        HomeContent(model: windowModel, finishSession: finishSession)
            .preferredColorScheme(model.appearance.colorScheme)
            .onChange(of: model.live.id) { controls.draft = "" }
            .sheet(item: $reflection) { entry in
                FeedbackEditor(entryID: entry.id)
            }
        #else
        // The Mac's single window and its menu share navigation commands.
        HomeContent(model: $model, finishSession: finishSession)
        #endif
    }
}

private struct HomeContent: View {
    @Environment(\.tomaType) private var type
    @Binding var model: Model
    let finishSession: (UUID) -> Void
    @Environment(\.tomaMotion) private var motion
    @Environment(\.colorScheme) private var scheme
    @State private var notice: String?
    @State private var bannerID = UUID()
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var visibleTimerID: UUID?
    #else
    @EnvironmentObject private var store: Store
    #endif
    @State private var libraryRoute: LibraryRoute = .search
    private var compact: Bool {
        #if os(iOS)
        sizeClass == .compact || UIDevice.current.userInterfaceIdiom == .phone
        #else
        false
        #endif
    }
    @ViewBuilder private func pageContent(_ page: Page, withSidebar: Bool) -> some View {
        switch page {
        case .focus: Focus(model: $model, hasSidebar: withSidebar, finishSession: finishSession)
        case .sessions:
            if withSidebar {
                switch libraryRoute {
                case .item(let id):
                    SessionDetail(id: id, model: $model, embedded: true)
                case .archive: SessionBrowser(model: $model, archived: true)
                default: SessionBrowser(model: $model, focusSearch: true)
                }
            } else {
                SessionBrowser(model: $model)
                    #if os(iOS)
                    .environment(\.visibleLibraryTimer, $visibleTimerID)
                    #endif
            }
        case .timeline: History(model: $model)
        case .stats: Statistics(entries: model.entries, live: model.live)
        case .settings: Preferences(model: $model)
        }
    }
    private func screen(_ page: Page, withSidebar: Bool = false) -> some View {
        NavigationStack {
            #if os(macOS)
            DetailSwap(selection: selectedPage.wrappedValue) {
                pageContent(page, withSidebar: withSidebar)
            }
            #else
            // TabView already transitions the selected tab. Don't animate it twice.
            pageContent(page, withSidebar: withSidebar)
            #endif
        }
    }
    private func show(_ text: String) {
        withAnimation(motion.accent) { notice = text }
        bannerID = UUID()
    }
    private var tabs: some View {
        TabView(selection: $model.tab) {
            Tab(Page.focus.title, systemImage: Page.focus.symbol, value: Page.focus) { screen(.focus) }
            Tab(Page.sessions.title, systemImage: Page.sessions.symbol, value: Page.sessions) { screen(.sessions) }
            Tab(Page.timeline.title, systemImage: Page.timeline.symbol, value: Page.timeline) { screen(.timeline) }
            Tab(Page.stats.title, systemImage: Page.stats.symbol, value: Page.stats) { screen(.stats) }
            Tab(Page.settings.title, systemImage: Page.settings.symbol, value: Page.settings) { screen(.settings) }
        }
    }
    private var selectedPage: Binding<LibraryRoute?> {
        Binding(get: { model.tab == .sessions ? libraryRoute : .page(model.tab) }, set: { route in
            guard let route else { return }
            if case .page(let page) = route {
                model.tab = page
            } else {
                libraryRoute = route
                model.tab = .sessions
            }
        })
    }
    private var sidebar: some View {
        let items = model.library
        // Keep scrolling rows out of the fixed controls, even as the timer appears.
        return VStack(spacing: 0) {
            sidebarList(items)
                .clipped()
            Divider().padding(.horizontal, 15)
            sidebarFooter
                .fixedSize(horizontal: false, vertical: true)
        }
        .navigationTitle("🍅 Toma")
        .navigationSplitViewColumnWidth(min: 205, ideal: 250, max: 320)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(tr("搜索事项", "Search Sessions"), systemImage: "magnifyingglass") {
                    selectedPage.wrappedValue = .search
                }
                .keyboardShortcut("f", modifiers: .command)
                .accessibilityIdentifier("librarySearch")
            }
        }
        .onChange(of: items.map(\.id)) {
            if case .item(let id) = libraryRoute, !items.contains(where: { $0.id == id }) {
                libraryRoute = .search
                if model.tab == .sessions { model.tab = .focus }
            }
        }
    }

    private func sidebarList(_ items: [SessionItem]) -> some View {
        List(selection: selectedPage) {
            ForEach([Page.focus, .timeline, .stats]) { page in
                Label(page.title, systemImage: page.symbol).tag(LibraryRoute.page(page))
            }
            LibraryGroups(model: $model, items: items, sidebar: true)
            Section {
                Label(tr("已归档", "Archived"), systemImage: "archivebox")
                    .badge(items.filter(\.archived).count)
                    .tag(LibraryRoute.archive)
            }
        }
        .listStyle(.sidebar)
        .animation(motion.standard, value: model.organization)
        #if os(macOS)
        .font(type.body)
        #endif
    }

    private var sidebarFooter: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                if showTimer { ReturnToTimer(model: $model).transition(motion.reveal) }
            }
            .clipped()
            .animation(motion.standard, value: showTimer)
            Today(model: $model)
            Divider().padding(.horizontal, 15)
            Button {
                model.tab = .settings
            } label: {
                Label(Page.settings.title, systemImage: Page.settings.symbol)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 9).padding(.horizontal, 18)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .foregroundStyle(model.tab == .settings ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
            .modifier(SidebarHover())
            Button {
                model.tab = .settings
                model.showCloud = true
            } label: {
                Label(model.syncTitle, systemImage: model.syncIcon)
                    .font(type.subheadline).foregroundStyle(type.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18).padding(.vertical, 10)
            }.buttonStyle(.plain)
                .modifier(SidebarHover())
        }
    }

    private var showTimer: Bool {
        #if os(iOS)
        if model.tab == .sessions, visibleTimerID == model.live.id { return false }
        #endif
        return model.tab != .focus && !model.live.idle
    }
    @ViewBuilder private var phoneTabs: some View {
        #if os(iOS)
        if #available(iOS 26.1, *) {
            tabs.tabViewBottomAccessory(isEnabled: showTimer) { ReturnToTimer(model: $model) }
        } else {
            tabs.safeAreaInset(edge: .bottom) {
                if showTimer { ReturnToTimer(model: $model).glassEffect().padding(.horizontal) }
            }
        }
        #else
        tabs
        #endif
    }
    private func navigation(useTabs: Bool) -> some View {
        Group {
            if useTabs {
                phoneTabs
            } else {
                NavigationSplitView {
                    sidebar
                } detail: {
                    screen(model.tab, withSidebar: true)
                        #if os(iOS)
                        .id(selectedPage.wrappedValue)
                        #endif
                }
                .navigationSplitViewStyle(.balanced)
            }
        }
    }
    var body: some View {
        navigation(useTabs: compact)
        .modifier(LibraryDialogs(model: $model))
        .tint(scheme == .dark ? Color.tomato : .tomatoInk)
        .safeAreaInset(edge: .top, spacing: 0) {
            if let warning = model.storageWarning {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(type.subheadline.weight(.medium))
                    .padding(12)
                    .frame(maxWidth: .infinity)
                    .background(.orange.opacity(0.16))
            }
        }
        .overlay(alignment: .top) {
            if let notice {
                Text(notice)
                    .font(type.subheadline.weight(.medium))
                    .padding(.horizontal, 19).padding(.vertical, 12)
                    .glassEffect()
                    .padding(.top, 12)
                    .allowsHitTesting(false)
                    .transition(motion.reduced ? .identity : .opacity.combined(with: .offset(y: -8)))
            }
        }
        .task(id: bannerID) {
            guard notice != nil else { return }
            do {
                try await Task.sleep(for: .seconds(2.5))
                withAnimation(motion.quick) { notice = nil }
            } catch {}
        }
        .task(id: model.live.deadline) {
            guard let deadline = model.live.deadline, deadline > .now else { return }
            do {
                try await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow)))
                #if os(macOS)
                // Keep the in-app notice as a fallback when desktop alerts are unavailable.
                if await store.hasDesktopBanner(for: deadline) { return }
                #endif
                guard !Task.isCancelled, model.remind, model.live.deadline == deadline else { return }
                show(model.live.resting
                     ? tr("休息时间已到，准备好后点「继续专注」", "Break over. Resume focus when you’re ready.")
                     : tr("倒计时结束，专注仍在计时", "Countdown ended. Focus time is still being recorded."))
            } catch {}
        }
        .onChange(of: model.saved?.id) {
            if let entry = model.saved, !model.showFeedback, model.storageWarning == nil {
                let time = duration(entry.seconds)
                show(tr("已保存 · 有效专注 \(time)", "Saved · \(time) focused"))
            } else if model.live.idle {
                notice = nil
            }
        }
        #if os(macOS)
        .frame(minWidth: 760, minHeight: 580)
        #endif
    }
}

import SwiftUI

extension Color {
    static let tomato = Color(red: 240 / 255, green: 80 / 255, blue: 56 / 255)
    static let tomatoInk = Color(red: 198 / 255, green: 54 / 255, blue: 36 / 255)
    static let tea = Color(red: 5 / 255, green: 133 / 255, blue: 109 / 255)
}

enum Page: String, CaseIterable, Identifiable {
    case focus = "专注"
    case timeline = "时间轴"
    case stats = "统计"
    case settings = "设置"
    var id: Self { self }
    var symbol: String {
        switch self {
        case .focus: "timer"
        case .timeline: "calendar"
        case .stats: "chart.bar.fill"
        case .settings: "gearshape"
        }
    }
}

private struct Today: View {
    @Binding var model: Model
    var body: some View {
        let entries = model.today
        Button {
            model.tab = .stats
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("今日已记录")
                    Spacer()
                    Image(systemName: "chevron.right")
                }
                .font(.subheadline).foregroundStyle(.secondary)
                Text(duration(entries.reduce(0) { $0 + $1.seconds }))
                    .font(.system(size: 21, weight: .semibold, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.66)
                Text("完整番茄 \(entries.reduce(0) { $0+$1.completed }) 个")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            .padding(18)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("查看统计")
        .accessibilityValue(
            "\(duration(entries.reduce(0) { $0 + $1.seconds }))，完整番茄 \(entries.reduce(0) { $0 + $1.completed }) 个"
        )
    }
}

private struct ReturnToTimer: View {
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
                    .accessibilityLabel(model.live.status(.now))
                Text(verbatim: model.live.name).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 1)
                TimelineView(.periodic(from: .now, by: 1)) { view in
                    Text(verbatim: model.live.timer(view.date)).monospacedDigit().lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .layoutPriority(1)
                Image(systemName: "chevron.right").imageScale(.small)
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.primary)
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint("回到计时器")
    }
}

struct Home: View {
    @Binding var model: Model
    #if os(iOS)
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
    #endif

    var body: some View {
        #if os(iOS)
        HomeContent(model: windowModel)
            .onChange(of: model.live.id) { controls.draft = "" }
        #else
        // The Mac's single window and its menu share navigation commands.
        HomeContent(model: $model)
        #endif
    }
}

private struct HomeContent: View {
    @Binding var model: Model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @State private var notice: String?
    @State private var bannerID = UUID()
    #if os(iOS)
    @State private var portrait = true
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif
    private var compact: Bool {
        #if os(iOS)
        sizeClass == .compact
        #else
        false
        #endif
    }
    @ViewBuilder private func screen(_ page: Page, withSidebar: Bool = false) -> some View {
        NavigationStack {
            switch page {
            case .focus: Focus(model: $model, hasSidebar: withSidebar)
            case .timeline: History(model: $model)
            case .stats: Statistics(entries: model.entries)
            case .settings: Preferences(model: $model)
            }
        }
    }
    private func show(_ text: String) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { notice = text }
        bannerID = UUID()
    }
    private var tabs: some View {
        TabView(selection: $model.tab) {
            Tab("专注", systemImage: Page.focus.symbol, value: Page.focus) { screen(.focus) }
            Tab("时间轴", systemImage: Page.timeline.symbol, value: Page.timeline) { screen(.timeline) }
            Tab("统计", systemImage: Page.stats.symbol, value: Page.stats) { screen(.stats) }
            Tab("设置", systemImage: Page.settings.symbol, value: Page.settings) { screen(.settings) }
        }
    }
    private var selectedPage: Binding<Page?> {
        Binding(get: { model.tab }, set: { if let p = $0 { model.tab = p } })
    }
    private var showTimer: Bool { model.tab != .focus && !model.live.idle }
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
                    List(selection: selectedPage) {
                        ForEach(Page.allCases) { page in
                            Label(page.rawValue, systemImage: page.symbol).tag(page)
                        }
                    }
                    .listStyle(.sidebar)
                    .navigationTitle("🍅 Toma")
                    .navigationSplitViewColumnWidth(min: 195, ideal: 226, max: 300)
                    .safeAreaInset(edge: .bottom) {
                        VStack(spacing: 0) {
                            if showTimer { ReturnToTimer(model: $model) }
                            Today(model: $model)
                            Divider().padding(.horizontal, 15)
                            Button {
                                model.tab = .settings
                                model.showCloud = true
                            } label: {
                                Label(model.syncTitle, systemImage: model.syncIcon)
                                    .font(.subheadline).foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(18)
                            }.buttonStyle(.plain)
                        }
                    }
                } detail: {
                    screen(model.tab, withSidebar: true).id(model.tab)
                }
                .navigationSplitViewStyle(.balanced)
            }
        }
    }
    var body: some View {
        Group {
            #if os(iOS)
            // Observe the whole window separately. The software keyboard reduces
            // the safe height; it must not rebuild navigation mid-keystroke.
            ZStack {
                Color.clear
                    .onGeometryChange(for: Bool.self) { proxy in
                        proxy.size.width < proxy.size.height
                    } action: { portrait = $0 }
                    .ignoresSafeArea(.keyboard)
                navigation(useTabs: compact || portrait)
            }
            #else
            navigation(useTabs: false)
            #endif
        }
        .tint(scheme == .dark ? Color.tomato : .tomatoInk)
        .safeAreaInset(edge: .top, spacing: 0) {
            if let warning = model.storageWarning {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline.weight(.medium))
                    .padding(12)
                    .frame(maxWidth: .infinity)
                    .background(.orange.opacity(0.16))
            }
        }
        .overlay(alignment: .top) {
            if let notice {
                Text(notice)
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 19).padding(.vertical, 12)
                    .glassEffect()
                    .padding(.top, 12)
                    .allowsHitTesting(false)
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .offset(y: -8)))
            }
        }
        .task(id: bannerID) {
            guard notice != nil else { return }
            do {
                try await Task.sleep(for: .seconds(2.5))
                withAnimation(reduceMotion ? nil : .easeIn(duration: 0.14)) { notice = nil }
            } catch {}
        }
        .task(id: model.live.deadline) {
            guard let deadline = model.live.deadline, deadline > .now else { return }
            do {
                try await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow)))
                guard model.remind && model.live.deadline == deadline else { return }
                show(model.live.resting ? "休息时间已到，准备好后点「继续 Session」" : "已达目标，专注仍在计时")
            } catch {}
        }
        .onChange(of: model.saved?.id) {
            if let entry = model.saved, model.storageWarning == nil {
                show("已保存 · 有效专注 \(duration(entry.seconds))")
            }
        }
        #if os(macOS)
        .frame(minWidth: 760, minHeight: 580)
        #endif
    }
}

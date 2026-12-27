import SwiftUI
import WatchKit

private extension Color {
    static let tomato = Color(red: 1, green: 0.33, blue: 0.24)
    static let focusButton = Color(red: 0.83, green: 0.19, blue: 0.12)
    static let rest = Color(red: 0.21, green: 0.85, blue: 0.68)
    static let restButton = Color(red: 0.02, green: 0.46, blue: 0.37)
}

struct WatchHome: View {
    @ObservedObject var link: WatchLink
    @Environment(\.scenePhase) private var phase
    @Environment(\.isLuminanceReduced) private var dimmed
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var draft = ""
    @State private var creating = false
    @AppStorage("watchPinsExpanded") private var showPinned = true
    @AppStorage("watchRecentsExpanded") private var showRecent = true
    @State private var ending: UUID?
    @State private var lastAlert: Date?
    @State private var connecting = true

    private var motion: Animation? {
        guard phase == .active, !dimmed, !reduceMotion else { return nil }
        return .smooth(duration: 0.16)
    }

    var body: some View {
        GeometryReader { bounds in
            ZStack {
                if let state = link.snapshot, state.phase != .idle {
                    active(state)
                } else if let state = link.snapshot, link.connected {
                    if let rows = state.shortcuts, !rows.isEmpty {
                        shortcuts(state, rows: rows + link.additional)
                    } else {
                        newFocus(state)
                    }
                } else {
                    disconnected
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .topLeading) {
                // Keep the status beside the system clock so the dial gets
                // the full height of the safe area, even on a 40 mm display.
                HStack(spacing: 3) {
                    if heading == "Toma" {
                        Image("Tomato").resizable().scaledToFit()
                            .frame(width: 15, height: 15).accessibilityHidden(true)
                    }
                    Text(heading).contentTransition(.opacity)
                }
                .font(.system(.footnote, weight: .semibold))
                .lineLimit(1).minimumScaleFactor(0.65)
                .foregroundStyle(headingColor)
                .frame(maxWidth: bounds.size.width * 0.46, alignment: .leading)
                .padding(.leading, bounds.size.width * 0.085)
                .frame(height: bounds.safeAreaInsets.top, alignment: .bottom)
                .offset(y: -bounds.safeAreaInsets.top - bounds.size.width * 0.09 - 1)
            }
            // Wait for the phone's confirmed phase, independent of retries,
            // incoming snapshot revisions and the watch's own clock.
            .animation(motion, value: link.snapshot?.phase)
        }
        .onChange(of: link.snapshot?.revision) {
            ending = nil
            if link.snapshot?.phase != .idle {
                creating = false
                draft = ""
            }
        }
        .sheet(isPresented: $creating) {
            Group {
                if let state = link.snapshot, state.phase == .idle, link.connected {
                    newFocus(state)
                } else if !link.connected {
                    disconnected
                }
            }
            .alert("Toma", isPresented: issuePresented(inSheet: true)) {
                Button(tr("好", "OK")) { link.issue = nil }
            } message: { Text(link.issue ?? "") }
        }
        .confirmationDialog(tr("结束这次专注？", "End this session?"), isPresented: Binding(
            get: { ending != nil }, set: { if !$0 { ending = nil } }
        ), titleVisibility: .visible, presenting: ending) { revision in
            Button(tr("结束专注", "End Session")) {
                link.send(.finish, revision: revision)
            }
            Button(tr("取消", "Cancel"), role: .cancel) {}
        }
        .alert("Toma", isPresented: issuePresented(inSheet: false)) {
            Button(tr("好", "OK")) { link.issue = nil }
        } message: { Text(link.issue ?? "") }
    }

    private func issuePresented(inSheet: Bool) -> Binding<Bool> {
        Binding(get: { creating == inSheet && link.issue != nil },
                set: { if !$0 { link.issue = nil } })
    }

    private var heading: String {
        guard let state = link.snapshot, link.connected else { return "Toma" }
        switch state.phase {
        case .idle: return "Toma"
        case .paused: return tr("已暂停", "Paused")
        case .retry: return tr("等待继续", "Ready")
        case .running: return tr("专注中", "Focusing")
        case .resting: return state.goal == 900 ? tr("长休息", "Long Break") : tr("短休息", "Short Break")
        }
    }

    private var headingColor: Color {
        guard link.connected, let state = link.snapshot else { return .secondary }
        switch state.phase {
        case .running: return .tomato
        case .resting: return .rest
        default: return .secondary
        }
    }

    private var disconnected: some View {
        VStack(spacing: 7) {
            Image(systemName: "iphone").font(.title2).foregroundStyle(.secondary)
            if connecting || link.busy {
                ProgressView(tr("正在连接", "Connecting")).controlSize(.small).frame(height: 58)
            } else {
                Text(tr("请在配对的 iPhone 上打开 Toma", "Open Toma on your paired iPhone."))
                    .font(.footnote).multilineTextAlignment(.center)
                    .padding(.horizontal, 10)
                retry
            }
        }
        .task {
            // Activation and the first reply can arrive a few seconds apart.
            // Avoid flashing recovery instructions during a normal launch.
            connecting = true
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            connecting = false
        }
    }

    private var retry: some View {
        Button(tr("重新连接", "Reconnect"), systemImage: "arrow.clockwise") { link.refresh() }
            .buttonStyle(.glass).controlSize(.small)
            .accessibilityIdentifier("watch.retry")
    }

    private func shortcuts(_ state: WatchSnapshot, rows: [WatchShortcut]) -> some View {
        ScrollView {
            LazyVStack(spacing: 4) {
                Button(tr("新建专注", "New Session"), systemImage: "plus") { creating = true }
                    .buttonStyle(.glass)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .tint(.tomato)
                    .accessibilityIdentifier("watch.new")
                shortcutGroup(tr("已置顶", "Pinned"), rows: rows.filter(\.pinned), showing: $showPinned, revision: state.revision)
                shortcutGroup(tr("最近", "Recent"), rows: rows.filter { !$0.pinned }, showing: $showRecent, revision: state.revision)
            }
            .animation(motion, value: showPinned)
            .animation(motion, value: showRecent)
            .animation(motion, value: link.additional.count)
            .disabled(link.busy)
            .padding(.horizontal, 3)
        }
    }

    @ViewBuilder
    private func shortcutGroup(_ title: String, rows: [WatchShortcut], showing: Binding<Bool>,
                               revision: UUID) -> some View {
        if let last = rows.last {
            Button {
                showing.wrappedValue.toggle()
            } label: {
                HStack {
                    Text(title)
                    Image(systemName: "chevron.right")
                        .imageScale(.small)
                        .rotationEffect(.degrees(showing.wrappedValue ? 90 : 0))
                        .accessibilityHidden(true)
                }
                .font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                .padding(.leading, 12).padding(.top, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if showing.wrappedValue {
                ForEach(rows) { item in
                    Button {
                        link.send(.continueSession(item.id), revision: revision)
                    } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(verbatim: item.name).lineLimit(1).truncationMode(.middle)
                                if let date = item.lastUsed {
                                    Text(date, format: .dateTime.month(.defaultDigits).day().hour().minute())
                                        .font(.caption2).foregroundStyle(.secondary)
                                        .lineLimit(1).minimumScaleFactor(0.7)
                                }
                            }
                            .privacySensitive()
                            .opacity(dimmed ? 0 : 1)
                            Spacer(minLength: 2)
                            Image(systemName: "play.fill")
                                .font(.caption2).foregroundStyle(Color.tomato)
                                .accessibilityHidden(true)
                        }
                    }
                    .buttonStyle(.glass)
                    .accessibilityHint(tr("继续专注", "Resume Focus"))
                    .accessibilityIdentifier("watch.continue")
                }
                if last.hasMore {
                    Button(tr("显示更多", "Show More")) { link.send(.more(after: last.id), revision: revision) }
                        .font(.footnote).controlSize(.small)
                }
                if rows.count > WatchShortcut.pageSize {
                    Button(tr("显示更少", "Show Less")) { link.showLess(pinned: last.pinned) }
                        .font(.footnote).controlSize(.small)
                }
            }
        }
    }

    private func newFocus(_ state: WatchSnapshot) -> some View {
        let title = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(spacing: 6) {
            HStack(spacing: 5) {
                Image("Tomato").resizable().scaledToFit()
                    .frame(width: 28, height: 28).accessibilityHidden(true)
                Text(clockString(state.goal))
                    .font(.system(size: 34, weight: .semibold, design: .rounded))
                    .monospacedDigit().minimumScaleFactor(0.6).lineLimit(1)
                    .accessibilityLabel(tr("专注时长 \(state.minutes) 分钟", "Focus time, \(state.minutes) minutes"))
            }
            .frame(maxHeight: .infinity)
            TextField(tr("事项名称", "Session name"), text: $draft)
                .privacySensitive()
                .accessibilityIdentifier("watch.name")
            Button(tr("开始专注", "Start Focus"), systemImage: "play.fill") {
                link.send(.start(title), revision: state.revision)
            }
            .buttonStyle(.glassProminent).tint(.focusButton)
            .lineLimit(1).minimumScaleFactor(0.8)
            .disabled(title.isEmpty || link.busy)
            .accessibilityIdentifier("watch.start")
        }
        .padding(.horizontal, 4)
    }

    private func active(_ state: WatchSnapshot) -> some View {
        let tick = state.deadline == nil || dimmed ? 60.0 : 1.0
        return VStack(spacing: 3) {
            Text(verbatim: state.name)
                .privacySensitive()
                .opacity(dimmed ? 0 : 1)
                .font(.system(.subheadline, weight: .medium))
                .lineLimit(1).truncationMode(.tail)
                .padding(.horizontal, 8)
            TimelineView(.periodic(from: .now, by: tick)) { context in
                WatchDial(state: state, date: context.date, coarse: dimmed || context.cadence > .seconds)
            }
            .transaction { $0.animation = nil }
            if link.connected {
                controls(state)
                    .disabled(link.busy)
            } else if link.busy {
                ProgressView().frame(height: 44)
            } else {
                retry
            }
        }
        .task(id: phase == .active && link.connected && state.reminderEnabled ? state.deadline : nil) {
            guard phase == .active, link.connected, state.reminderEnabled, let deadline = state.deadline,
                  deadline > .now, lastAlert != deadline else { return }
            do { try await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow))) }
            catch { return }
            guard !Task.isCancelled, phase == .active, link.snapshot?.deadline == deadline,
                  deadline.timeIntervalSinceNow >= -3 else { return }
            lastAlert = deadline
            WKInterfaceDevice.current().play(.notification)
        }
    }

    private func controls(_ state: WatchSnapshot) -> some View {
        HStack(spacing: 5) {
            if state.phase == .running || state.phase == .paused {
                let paused = state.phase == .paused
                Button(paused ? tr("继续", "Resume") : tr("暂停", "Pause"), systemImage: paused ? "play.fill" : "pause.fill") {
                    link.send(paused ? .resume : .pause, revision: state.revision)
                }
                .buttonStyle(.glassProminent).tint(.focusButton)
                .accessibilityIdentifier(paused ? "watch.resume" : "watch.pause")
                Button(tr("休息", "Take a Break"), systemImage: "cup.and.saucer.fill") {
                    link.send(.takeBreak, revision: state.revision)
                }
                .buttonStyle(.glass).foregroundStyle(Color.rest)
                .accessibilityIdentifier("watch.rest")
            } else {
                let resume = state.phase == .resting
                Button(resume ? tr("继续专注", "Resume") : tr("重新开始", "Restart"), systemImage: "play.fill") {
                    link.send(.proceed, revision: state.revision)
                }
                .labelStyle(.titleAndIcon)
                .lineLimit(1).minimumScaleFactor(0.72)
                .accessibilityLabel(resume ? tr("继续专注", "Resume Focus") : tr("重新开始本轮", "Restart Round"))
                .buttonStyle(.glassProminent)
                .tint(state.phase == .resting ? Color.restButton : .focusButton)
                .accessibilityIdentifier("watch.proceed")
            }
            Button(tr("结束", "End"), systemImage: "stop.fill") { ending = state.revision }
                .buttonStyle(.glass)
                .frame(maxWidth: 49)
                .accessibilityIdentifier("watch.finish")
        }
        .labelStyle(.iconOnly)
        .controlSize(.regular)
        .padding(.horizontal, 10)
    }
}

/// Use a wide, open arc to keep the numerals readable on the smallest watches.
private struct WatchDial: View {
    let state: WatchSnapshot
    let date: Date
    let coarse: Bool

    private var clock: String {
        guard coarse, state.deadline != nil else { return state.timer(at: date) }
        let minutes = (state.goal - state.elapsed(at: date)) / 60
        let display = minutes > 0 ? "\(Int(ceil(minutes)))" : "+\(Int(-minutes))"
        return tr("\(display) 分", "\(display) min")
    }

    var body: some View {
        let color: Color = state.phase == .resting ? .rest : state.phase == .paused ? .gray : .tomato
        let fraction = state.elapsed(at: date) / state.goal
        let progress = min(1, max(0, fraction))
        GeometryReader { geo in
            let h = geo.size.height
            let w = geo.size.width
            VStack(spacing: 0) {
                Text(verbatim: clock)
                    .font(.system(size: min(w * 0.32, h * 0.59), weight: .semibold, design: .rounded))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.47)
                    .padding(.horizontal, 9)
                    .accessibilityLabel(fraction >= 1 ? tr("超出时间", "Overtime") : tr("剩余时间", "Time left"))
                    .accessibilityValue(clock)
                    .accessibilityAddTraits(.updatesFrequently)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                HStack(spacing: 5) {
                    Text(tr("第 \(state.round) 轮", "Round \(state.round)"))
                    Image("Tomato").resizable().scaledToFit().frame(width: 15, height: 15)
                        .accessibilityHidden(true)
                    let count = state.tomatoes(at: date)
                    Text("\(count)").monospacedDigit()
                        .accessibilityLabel(tr("\(count) 个完整番茄", count == 1 ? "1 Pomodoro" : "\(count) Pomodoros"))
                }
                .foregroundStyle(.secondary)
                .font(.system(size: min(14, max(11, h * 0.16)), weight: .medium))
                .lineLimit(1).minimumScaleFactor(0.8)
                .padding(.bottom, 4)
            }
            .padding(.horizontal, 7).padding(.top, h * 0.16)
            .background {
                Canvas { context, size in
                    let count = 36
                    for index in 0...count {
                        let t = CGFloat(index) / CGFloat(count)
                        let a = (t - 0.5) * .pi * 0.84
                        let major = index.isMultiple(of: 3)
                        let length: CGFloat = major ? 7 : 4
                        let point = CGPoint(x: size.width / 2 + (size.width / 2 - 3) * sin(a),
                                            y: 2 + size.height * 0.36 * (1 - cos(a)))
                        var path = Path()
                        path.move(to: point)
                        path.addLine(to: CGPoint(x: point.x - length * sin(a), y: point.y + length * cos(a)))
                        let ink: Color = t < progress || progress >= 1 ? color : .white.opacity(0.21)
                        context.stroke(path, with: .color(ink),
                                       style: StrokeStyle(lineWidth: major ? 2.8 : 1.8, lineCap: .round))
                    }
                }
                .accessibilityHidden(true)
            }
        }
    }
}

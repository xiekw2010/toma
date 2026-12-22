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
    @State private var draft = ""
    @State private var ending: UUID?
    @State private var lastAlert: Date?
    @State private var connecting = true

    var body: some View {
        GeometryReader { bounds in
            Group {
                if let state = link.snapshot, state.phase != .idle {
                    active(state)
                } else if let state = link.snapshot, link.connected {
                    ready(state)
                } else {
                    disconnected
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .topLeading) {
                // Keep the status beside the system clock so the dial gets
                // the full height of the safe area, even on a 40 mm display.
                Text(heading)
                    .font(.system(.footnote, weight: .semibold))
                    .lineLimit(1).minimumScaleFactor(0.65)
                    .foregroundStyle(headingColor)
                    .frame(maxWidth: bounds.size.width * 0.46, alignment: .leading)
                    .padding(.leading, bounds.size.width * 0.085)
                    .frame(height: bounds.safeAreaInsets.top, alignment: .bottom)
                    .offset(y: -bounds.safeAreaInsets.top - bounds.size.width * 0.09 - 1)
            }
        }
        .onChange(of: link.snapshot?.revision) {
            ending = nil
            if link.snapshot?.phase != .idle { draft = "" }
        }
        .confirmationDialog("结束这次专注？", isPresented: Binding(
            get: { ending != nil }, set: { if !$0 { ending = nil } }
        ), titleVisibility: .visible, presenting: ending) { revision in
            Button("结束 Session") {
                link.send(.finish, revision: revision)
            }
            Button("取消", role: .cancel) {}
        }
        .alert("Toma", isPresented: Binding(
            get: { link.issue != nil }, set: { if !$0 { link.issue = nil } }
        )) { Button("好") { link.issue = nil } } message: { Text(link.issue ?? "") }
    }

    private var heading: String {
        guard let state = link.snapshot, link.connected else { return "Toma" }
        switch state.phase {
        case .idle: return "Toma"
        case .paused: return "已暂停"
        case .retry: return "等待继续"
        case .running: return "专注中"
        case .resting: return state.goal == 900 ? "长休息" : "短休息"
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
                ProgressView("正在连接").controlSize(.small).frame(height: 58)
            } else {
                Text("请在配对的 iPhone 上打开 Toma")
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
        Button("重新连接", systemImage: "arrow.clockwise") { link.refresh() }
            .buttonStyle(.glass).controlSize(.small)
            .accessibilityIdentifier("watch.retry")
    }

    private func ready(_ state: WatchSnapshot) -> some View {
        let title = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(spacing: 6) {
            HStack(spacing: 5) {
                Image("Tomato").resizable().scaledToFit()
                    .frame(width: 28, height: 28).accessibilityHidden(true)
                Text(clockString(state.goal))
                    .font(.system(size: 34, weight: .semibold, design: .rounded))
                    .monospacedDigit().minimumScaleFactor(0.6).lineLimit(1)
                    .accessibilityLabel("专注时长 \(state.minutes) 分钟")
            }
            .frame(maxHeight: .infinity)
            TextField("专注名称", text: $draft)
                .privacySensitive()
                .accessibilityIdentifier("watch.name")
            Button("开始专注", systemImage: "play.fill") {
                link.send(.start(title), revision: state.revision)
            }
            .buttonStyle(.glassProminent).tint(.focusButton)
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
                Button(paused ? "继续" : "暂停", systemImage: paused ? "play.fill" : "pause.fill") {
                    link.send(paused ? .resume : .pause, revision: state.revision)
                }
                .buttonStyle(.glassProminent).tint(.focusButton)
                .accessibilityIdentifier(paused ? "watch.resume" : "watch.pause")
                Button("休息", systemImage: "cup.and.saucer.fill") {
                    link.send(.takeBreak, revision: state.revision)
                }
                .buttonStyle(.glass).foregroundStyle(Color.rest)
                .accessibilityIdentifier("watch.rest")
            } else {
                Button("继续", systemImage: "play.fill") {
                    link.send(.proceed, revision: state.revision)
                }
                .labelStyle(.titleAndIcon)
                .buttonStyle(.glassProminent)
                .tint(state.phase == .resting ? Color.restButton : .focusButton)
                .accessibilityIdentifier("watch.proceed")
            }
            Button("结束", systemImage: "stop.fill") { ending = state.revision }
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
        return minutes > 0 ? "\(Int(ceil(minutes))) 分" : "+\(Int(-minutes)) 分"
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
                    .accessibilityLabel(fraction >= 1 ? "超出时间" : "剩余时间")
                    .accessibilityValue(clock)
                    .accessibilityAddTraits(.updatesFrequently)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                HStack(spacing: 5) {
                    Text("第 \(state.round) 轮")
                    Image("Tomato").resizable().scaledToFit().frame(width: 15, height: 15)
                        .accessibilityHidden(true)
                    Text("\(state.tomatoes(at: date))").monospacedDigit()
                        .accessibilityLabel("完整番茄 \(state.tomatoes(at: date)) 个")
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

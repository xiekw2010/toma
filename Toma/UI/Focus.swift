import SwiftUI

// Dial marks remain fixed. Only the hand interpolates between seconds.
// System accessibility settings also control the cadence.
private struct Ticks: View, Equatable {
    let mark: Int
    let overtime: Bool
    let color: Color

    var body: some View {
        Canvas { context, size in
            let r = min(size.width, size.height) / 2
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let track = Path(
                ellipseIn: CGRect(
                    x: center.x - r * 0.78, y: center.y - r * 0.78,
                    width: r * 1.56, height: r * 1.56))
            context.stroke(track, with: .color(color.opacity(0.12)), lineWidth: 1)
            func point(_ part: Double, _ radius: CGFloat) -> CGPoint {
                let a = part * 2 * Double.pi
                return CGPoint(x: center.x + sin(a) * radius, y: center.y - cos(a) * radius)
            }
            for i in 0..<120 {
                let f = Double(i) / 120
                let major = i.isMultiple(of: 5)
                var p = Path()
                p.move(to: point(f, r * 0.946))
                p.addLine(to: point(f, r * (major ? 0.821 : 0.879)))
                let active = overtime ? i < mark : i >= mark
                let ink: Color = active ? color.opacity(major ? 1 : 0.73) : .secondary.opacity(0.2)
                context.stroke(
                    p, with: .color(ink),
                    style: StrokeStyle(lineWidth: r * (major ? 0.022 : 0.016), lineCap: .round))
            }
        }
        .accessibilityHidden(true)
    }
}

private struct Hand: View {
    let color: Color
    let side: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            Capsule().fill(color)
                .frame(width: side * 0.012, height: side * 0.1)
                .overlay(alignment: .top) {
                    Circle().fill(color)
                        .overlay(Circle().strokeBorder(.white, lineWidth: max(1.5, side * 0.007)))
                        .frame(width: side * 0.05, height: side * 0.05)
                }
                .padding(.top, side * 0.012)
            Spacer(minLength: 0)
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }
}

private struct Dial: View {
    @Environment(\.tomaType) private var type
    let session: Session
    let side: CGFloat
    let color: Color
    let remind: Bool
    private var animateHand: Bool {
        #if DEBUG
        if CommandLine.arguments.contains("-TomaUITest") { return false }
        #endif
        return !reduced
    }
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        let ink = session.phase == .paused ? Color.secondary : color
        ZStack {
            TimelineView(.animation(minimumInterval: animateHand ? 1.0 / 30 : 1, paused: !session.ticking)) {
                context in
                let fraction = session.elapsed(context.date) / session.goal
                let overtime = fraction >= 1
                // Redraw the scale only when a tick changes. The hand moves independently.
                let mark = Int(ceil(min(1, overtime ? fraction - 1 : fraction) * 120))
                ZStack {
                    Ticks(mark: mark, overtime: overtime, color: ink)
                        .equatable()
                    if !session.idle && session.phase != .retry {
                        Hand(color: ink, side: side)
                            .rotationEffect(.degrees(fraction * 360))
                    }
                }
            }
            VStack(spacing: side * 0.03) {
                if session.resting {
                    Image(systemName: "cup.and.saucer.fill")
                        .font(.system(size: side * 0.125)).foregroundStyle(color)
                        .accessibilityHidden(true)
                } else {
                    Image("Tomato").resizable().scaledToFit()
                        .frame(width: side * 0.165, height: side * 0.165)
                        .accessibilityHidden(true)
                }
                TimelineView(.animation(minimumInterval: 1, paused: !session.ticking)) { tick in
                    VStack(spacing: side * 0.03) {
                        Text(verbatim: session.timer(tick.date))
                            .font(.system(size: side * 0.212, weight: .semibold, design: .rounded))
                            .tracking(-side * 0.008).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.47)
                            .frame(width: side * 0.65, height: side * 0.24)
                            .transaction { $0.animation = nil }
                            .accessibilityLabel(session.elapsed(tick.date) >= session.goal
                                ? tr("超出时间", "Overtime") : tr("剩余时间", "Time remaining"))
                            .accessibilityValue(session.timer(tick.date))
                            .accessibilityAddTraits(.updatesFrequently)
                        roundLabel(at: tick.date)
                    }
                }
            }
        }
        .frame(width: side, height: side)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func roundLabel(at date: Date) -> some View {
        if session.resting {
            Text(tr("第 \(session.round) 轮后 · \(session.restMinutes) 分钟\(remind ? "提醒" : "")",
                    "After round \(session.round) · \(session.restMinutes) min\(remind ? " alert" : "")"))
                .font(.system(size: max(type.minimum, 11, side * 0.04), weight: .medium))
                #if os(macOS)
                .lineLimit(2).multilineTextAlignment(.center)
                #else
                .lineLimit(1).minimumScaleFactor(0.75)
                #endif
                .frame(maxWidth: side * 0.65)
                .foregroundStyle(.primary)
        } else {
            let progress = session.roundProgress(at: date)
            HStack(spacing: side * 0.016) {
                Text(tr("第 \(session.round) 轮", "Round \(session.round)"))
                    .font(.system(size: max(type.minimum, 11, side * 0.039), weight: .medium))
                    .foregroundStyle(type.secondary).padding(.trailing, 4)
                ForEach(0..<4) { i in
                    let active = i == progress.inCycle && progress.total == session.completed
                    Circle().fill(
                        i < progress.inCycle ? color : active ? Color.clear : .secondary.opacity(0.2)
                    )
                    .overlay { if active { Circle().stroke(color, lineWidth: 1.5) } }
                    .frame(width: side * 0.021, height: side * 0.021)
                }
            }
        }
    }
}

private struct DurationPicker: View {
    @Binding var model: Model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var minutes = 25

    private func step(_ delta: Int) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
            minutes = min(180, max(1, minutes + delta))
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                HStack(alignment: .lastTextBaseline, spacing: 8) {
                    Text("\(minutes)").font(.system(size: 54, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(reduceMotion ? .identity : .numericText(value: Double(minutes)))
                    Text(tr("分钟", "min")).foregroundStyle(.secondary)
                }
                HStack(spacing: 18) {
                    Button(tr("减少 5 分钟", "Subtract 5 Minutes"), systemImage: "minus") { step(-5) }
                        .disabled(minutes == 1)
                    Slider(
                        value: Binding(get: { Double(minutes) }, set: { minutes = Int($0) }), in: 1...180,
                        step: 1
                    )
                    .accessibilityLabel(tr("专注时长", "Focus Duration"))
                    .accessibilityValue(tr("\(minutes) 分钟", minutes == 1 ? "1 minute" : "\(minutes) minutes"))
                    Button(tr("增加 5 分钟", "Add 5 Minutes"), systemImage: "plus") { step(5) }
                        .disabled(minutes == 180)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.glass)
                .controlSize(.large)
            }
            .padding(28)
            .navigationTitle(tr("专注时长", "Focus Duration"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("取消", "Cancel"), role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("完成", "Done")) {
                        guard model.live.idle else {
                            dismiss()
                            return
                        }
                        model.adjust(minutes - model.currentGoal)
                        dismiss()
                    }
                }
            }
        }
        .onAppear { minutes = model.currentGoal }
        #if os(macOS)
        .frame(width: 400, height: 252)
        #else
        .presentationDetents([.height(288)])
        #endif
    }
}

private struct SessionActions: View {
    @Environment(\.tomaType) private var type
    @Binding var model: Model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @Environment(\.appearsActive) private var appearsActive
    let compact: Bool
    let start: () -> Void
    let finishSession: (UUID) -> Void
    private var live: Session { model.live }
    private var primaryTint: Color {
        live.resting || scheme == .dark ? model.accent : .tomatoInk
    }
    // The system removes the prominent glass tint in inactive windows.
    private var primaryLabel: Color { appearsActive ? .white : .primary }

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: compact ? 8 : 16) {
                if live.idle {
                    Button(action: start) {
                        Label(tr("开始专注", "Start Focus"), systemImage: "play.fill").frame(minWidth: 142)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(primaryTint)
                    .disabled(model.title.isEmpty)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("startFocus")
                } else if live.resting || live.phase == .retry {
                    Button {
                        model.continueSession()
                    } label: {
                        Label(
                            live.resting ? tr("继续专注", "Resume Focus") : tr("重新开始本轮", "Restart Round"),
                            systemImage: live.resting ? "play.fill" : "arrow.clockwise"
                        )
                        .frame(minWidth: compact ? 100 : 146)
                        .foregroundStyle(primaryLabel)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(primaryTint)
                    .accessibilityIdentifier("continueSession")
                    finish
                } else {
                    Button {
                        model.live.pauseOrResume()
                    } label: {
                        let paused = live.phase == .paused
                        Label {
                            Text(paused ? tr("继续", "Resume") : tr("暂停", "Pause"))
                        } icon: {
                            Image(systemName: paused ? "play.fill" : "pause.fill")
                                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                                .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: paused)
                                .frame(width: 16)
                        }
                        .frame(minWidth: compact ? 48 : 90)
                        .foregroundStyle(primaryLabel)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(primaryTint)
                    .accessibilityIdentifier("pauseResume")
                    #if os(macOS)
                    .keyboardShortcut(.space, modifiers: [])
                    #endif
                    Button {
                        model.live.takeBreak()
                    } label: {
                        Label {
                            Text(tr("休息", "Break")).foregroundStyle(Color.primary)
                        } icon: {
                            Image(systemName: "cup.and.saucer.fill")
                                .foregroundStyle(scheme == .dark ? Color.mint : .tea)
                        }
                    }
                    .buttonStyle(.glass)
                    .accessibilityLabel(tr("休息", "Take a Break"))
                    .accessibilityIdentifier("takeBreak")
                    finish
                }
            }
            .buttonBorderShape(.capsule)
            .controlSize(compact ? .large : .extraLarge)
            .font(.system(size: max(type.minimum, compact ? 15 : 17), weight: .semibold))
            .lineLimit(1)
            #if os(iOS)
            .minimumScaleFactor(0.77)
            #endif
            // Clear Home's accent so only the prominent action tints its glass.
            .tint(nil)
        }
    }
    private var finish: some View {
        let id = live.id
        return Button {
            finishSession(id)
        } label: {
            Label(tr("结束", "End"), systemImage: "stop.fill").foregroundStyle(Color.primary)
        }
        .buttonStyle(.glass)
        .accessibilityLabel(tr("结束专注", "End Session"))
        .accessibilityIdentifier("finishSession")
    }
}

struct Focus: View {
    @Environment(\.tomaType) private var type
    @Binding var model: Model
    let hasSidebar: Bool
    let finishSession: (UUID) -> Void
    @State private var editingDuration = false
    @State private var discardCandidate: Session?
    @State private var choosingMatch = false

    private var matches: [SessionItem] {
        guard !model.title.isEmpty else { return [] }
        return model.library.filter { $0.name.localizedCaseInsensitiveContains(model.title) }
            .sorted { $0.lastUsed > $1.lastUsed }
    }
    private var exactMatch: Bool {
        matches.contains { $0.name.localizedCaseInsensitiveCompare(model.title) == .orderedSame }
    }
    private var discardPrompt: Binding<Bool> {
        Binding(
            get: { discardCandidate != nil },
            set: { if !$0 { discardCandidate = nil } }
        )
    }
    @FocusState private var focused: Bool
    @Environment(\.colorScheme) private var scheme
    private var live: Session { model.live }
    @ViewBuilder private var status: some View {
        if live.idle {
            Button {
                editingDuration = true
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "clock")
                    Text(tr("专注时长 · \(model.minutes) 分钟", "Focus Duration · \(model.minutes) min"))
                    Image(systemName: "chevron.down").imageScale(.small)
                }
                .font(type.subheadline.weight(.medium))
            }
            .buttonStyle(.glass)
            .controlSize(.large)
            .accessibilityIdentifier("changeDuration")
        } else {
            TimelineView(.periodic(from: .now, by: 1)) { view in
                let color: Color = live.phase == .paused || live.phase == .retry ? .secondary : model.accent
                HStack(spacing: 7) {
                    switch live.phase {
                    case .paused: Image(systemName: "pause.fill")
                    case .resting: Image(systemName: "cup.and.saucer")
                    case .retry: Image(systemName: "arrow.clockwise")
                    default: Circle().fill(color).frame(width: 7, height: 7)
                    }
                    Text(live.status(view.date)).foregroundStyle(.primary)
                }
                .font(.system(size: max(type.minimum, 15), weight: .semibold))
                .foregroundStyle(.primary)
            }
        }
    }

    private func summary(at date: Date) -> String {
        let totals = live.focusTotals(at: date)
        let focus = clockString(Double(totals.seconds))
        if live.resting {
            let actual = live.elapsed(date)
            let time = clockString(actual)
            if actual >= live.goal {
                return tr("已休息 \(time)  ·  等待你继续", "Break \(time)  ·  Resume when ready")
            }
            return tr("已休息 \(time)  ·  到点后继续记录休息时间", "Break \(time)  ·  Timer keeps running past zero")
        }
        if live.phase == .retry {
            return totals.seconds < 1
                ? tr("可在当前事项中重新开始本轮", "Restart this round when you’re ready")
                : tr("已保留本次专注 \(focus)", "Kept \(focus) of focus time")
        }
        let count = totals.completed
        return tr("本次专注 \(focus)  ·  完整番茄 \(count) 个", "Focus time \(focus)  ·  \(completedPomodoros(count))")
    }

    var body: some View {
        GeometryReader { proxy in
            let tight = proxy.size.width < 490
            let small = proxy.size.height < 510
            let size = min(
                454, max(1, proxy.size.width - 34), max(190, proxy.size.height - (small ? 211 : 262)))
            ScrollView {
                VStack(spacing: small ? 8 : 16) {
                    status.frame(height: 40)
                    if live.idle {
                        Button {
                            editingDuration = true
                        } label: {
                            Dial(session: live, side: size, color: model.accent, remind: model.remind)
                        }
                        .buttonStyle(.plain).accessibilityHint(tr("调整专注时长", "Adjust the focus duration"))
                    } else {
                        Dial(session: live, side: size, color: model.accent, remind: model.remind)
                    }
                    if live.idle {
                        TextField(tr("这次想专注做什么？", "What will you focus on?"), text: $model.draft)
                            .onChange(of: model.draft) {
                                if model.draft.count > 60 { model.draft = String(model.draft.prefix(60)) }
                            }
                            .textFieldStyle(.plain)
                            .font(type.title3.weight(.medium))
                            .multilineTextAlignment(.center)
                            .focused($focused).submitLabel(.go)
                            .onSubmit(start).accessibilityLabel(tr("事项名称，必填", "Session name, required"))
                            .accessibilityIdentifier("focusName")
                            .padding(.horizontal, 18)
                            .frame(maxWidth: max(330, type.minimum * 23), minHeight: 48)
                            .background(.quaternary.opacity(0.55), in: .capsule)
                            .overlay {
                                Capsule().stroke(
                                    focused ? model.accent : .secondary.opacity(0.22),
                                    lineWidth: focused ? 1.6 : 0.6)
                            }
                            .padding(.horizontal, 18)
                        if let item = matches.first {
                            Button {
                                focused = false
                                choosingMatch = true
                            } label: {
                                HStack {
                                    Image(systemName: "arrow.up.right")
                                    Text(verbatim: item.name).lineLimit(1)
                                    Spacer()
                                    Text(tr("继续专注", "Resume Focus")).font(type.subheadline).fixedSize()
                                }.frame(maxWidth: 300)
                            }
                            .buttonStyle(.glass)
                            .accessibilityIdentifier("sessionSuggestions")
                        }
                    } else {
                        Text(verbatim: live.name)
                            .font(.system(size: tight ? 21 : 24, weight: .semibold))
                            .lineLimit(1).truncationMode(.middle)
                            .padding(.horizontal, 18)
                            .frame(height: 42)
                    }
                    SessionActions(model: $model, compact: tight, start: start, finishSession: finishSession)
                        .frame(minHeight: 50).padding(.horizontal, tight ? 6 : 12)
                    Group {
                        if !live.idle {
                            TimelineView(.periodic(from: .now, by: 1)) { context in
                                Text(summary(at: context.date)).monospacedDigit()
                            }
                        } else if !hasSidebar {
                            Button {
                                model.tab = .stats
                            } label: {
                                HStack {
                                    let time = duration(model.todayTotals(at: .now).seconds)
                                    Text(tr("今日专注  \(time)", "Focus today  \(time)"))
                                    Image(systemName: "chevron.right").imageScale(.small)
                                }
                            }.buttonStyle(.plain)
                        } else {
                            Color.clear.frame(height: 1)
                        }
                    }
                    .font(type.subheadline)
                    .foregroundStyle(type.secondary)
                    #if os(macOS)
                    .lineLimit(2).multilineTextAlignment(.center)
                    #else
                    .lineLimit(1).minimumScaleFactor(0.75)
                    #endif
                    .frame(minHeight: 20).padding(.horizontal, 12)
                }
                .padding(.vertical, small ? 10 : 20)
                .frame(maxWidth: .infinity, minHeight: max(0, proxy.size.height))
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            .background {
                if scheme == .light { Color(red: 1, green: 0.995, blue: 0.985).ignoresSafeArea() }
                RadialGradient(
                    colors: [model.accent.opacity(scheme == .light ? 0.052 : 0.095), .clear],
                    center: .center, startRadius: 10, endRadius: size * 0.84
                ).ignoresSafeArea()
            }
        }
        .navigationTitle(tr("专注", "Focus"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if live.inRound {
                    Menu {
                        Button(tr("减少 5 分钟", "Subtract 5 Minutes"), systemImage: "minus") {
                            model.adjust(-5)
                        }.disabled(live.target <= 5)
                        Button(tr("增加 5 分钟", "Add 5 Minutes"), systemImage: "plus") {
                            model.adjust(5)
                        }.disabled(live.target > 175)
                        Divider()
                        Button(tr("放弃本轮", "Discard Round"), systemImage: "trash", role: .destructive) {
                            discardCandidate = live
                        }
                    } label: {
                        Label(tr("本轮操作", "Round Options"), systemImage: "ellipsis")
                    }
                    .accessibilityIdentifier("roundOptions")
                }
            }
            #if os(iOS)
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button(tr("完成", "Done")) { focused = false }
            }
            #endif
        }
        .onChange(of: live.id) {
            // A Session may have started on another device while a sheet was open.
            editingDuration = false
            choosingMatch = false
        }
        .onChange(of: live) { discardCandidate = nil }
        .sheet(isPresented: $choosingMatch) {
            NavigationStack {
                List {
                    ForEach(matches) { item in
                        Button {
                            guard model.live.idle else { return }
                            choosingMatch = false
                            model.resumeSession(item.id)
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Label(item.name, systemImage: item.archived ? "archivebox" : "play.fill")
                                    .font(type.headline)
                                let date = item.lastUsed.formatted(
                                    Date.FormatStyle(date: .abbreviated, time: .shortened).locale(AppLanguage.current.locale))
                                let time = duration(item.seconds)
                                Text(tr("\(date) · 累计 \(time)", "\(date) · \(time) total"))
                                    .font(type.subheadline).foregroundStyle(.secondary)
                                if let note = item.entries.lazy.compactMap({ model.feedback[$0.id]?.summaryPreview }).first {
                                    Text(verbatim: note).lineLimit(2).foregroundStyle(.secondary)
                                }
                                if item.archived {
                                    Text(tr("将恢复并继续", "Resuming will unarchive this session.")).font(type.caption)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(.rect)
                        }.buttonStyle(.plain)
                    }
                    Button(tr("新建「\(model.title)」", "Create “\(model.title)”"), systemImage: "plus") {
                        choosingMatch = false
                        model.startSession()
                    }.accessibilityIdentifier("createSeparateSession")
                }
                .navigationTitle(tr("继续专注", "Resume Focus"))
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(tr("取消", "Cancel")) { choosingMatch = false }
                    }
                }
                #if os(macOS)
                .frame(width: 410, height: 360)
                #endif
            }
        }
        .sheet(isPresented: $editingDuration) {
            DurationPicker(model: $model)
                #if os(iOS)
                .preferredColorScheme(model.appearance.colorScheme)
                #endif
        }
        .confirmationDialog(
            tr("放弃第 \(live.round) 轮？", "Discard round \(live.round)?"), isPresented: discardPrompt,
            titleVisibility: .visible, presenting: discardCandidate
        ) { expected in
            Button(tr("放弃本轮", "Discard Round"), role: .destructive) {
                model.discardRound(ifUnchanged: expected)
            }
            Button(tr("取消", "Cancel"), role: .cancel) { discardCandidate = nil }
        } message: { _ in
            Text(tr("本轮时间将清零，当前事项和之前的番茄都会保留。",
                    "This resets the round. Your session and earlier pomodoros are kept."))
        }
    }
    private func start() {
        guard !model.title.isEmpty else {
            focused = true
            return
        }
        focused = false
        if exactMatch { choosingMatch = true } else { model.startSession() }
    }
}

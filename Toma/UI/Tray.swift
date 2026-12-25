import SwiftUI

#if os(macOS)
import AppKit

struct TrayLabel: View {
    let live: Session
    @State private var snapshot: NSImage?
    private static let idleIcon = image(for: Session(), date: .distantPast)

    static func title(for live: Session, date: Date) -> String {
        let name = String(live.name.prefix(14)) + (live.name.count > 14 ? "…" : "")
        let prefix: String
        switch live.phase {
        case .resting: prefix = tr("休息 · ", "Break · ")
        case .paused: prefix = tr("暂停 · ", "Paused · ")
        case .retry: prefix = tr("待继续 · ", "Ready · ")
        default: prefix = ""
        }
        return "\(prefix)\(name)  \(live.timer(date))"
    }

    static func progress(for live: Session, date: Date) -> Double {
        min(1, max(0, live.elapsed(date) / live.goal))
    }

    // MenuBarExtra places a separate image before the title. A single template
    // keeps the icon on the right and lets macOS tint the entire label.
    static func image(for live: Session, date: Date) -> NSImage {
        let phase = live.phase
        let title = live.idle ? "Toma" : title(for: live, date: date)
        let fraction = progress(for: live, date: date)
        let label = live.idle ? nil : NSAttributedString(string: title, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular),
            .foregroundColor: NSColor.black
        ])
        let offset = label.map { ceil($0.size().width) + 6 } ?? 0
        let size = NSSize(width: offset + 15, height: 20)
        let image = NSImage(size: size, flipped: false) { bounds in
            if let label {
                label.draw(at: NSPoint(x: 0, y: (bounds.height - label.size().height) / 2))
            }
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.saveGState()
            context.translateBy(x: offset, y: 0)
            drawIcon(in: context, phase: phase, fraction: fraction)
            context.restoreGState()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = title
        return image
    }

    // Local coordinates are 15 × 20 pt, with the origin at the lower left.
    private nonisolated static func drawIcon(in c: CGContext, phase: Session.Phase, fraction: CGFloat) {
        c.setStrokeColor(gray: 0, alpha: 1)
        c.setFillColor(gray: 0, alpha: 1)
        c.setLineWidth(1.4)
        c.setLineCap(.round)
        c.setLineJoin(.round)

        if phase == .resting {
            drawCup(in: c, fraction: fraction)
            return
        }

        // Two tapered leaves and a short, angled stem above the dimple.
        c.move(to: CGPoint(x: 7.5, y: 14.4))
        c.addQuadCurve(to: CGPoint(x: 2.4, y: 17.4), control: CGPoint(x: 3.9, y: 14.2))
        c.addQuadCurve(to: CGPoint(x: 7.5, y: 14.4), control: CGPoint(x: 6.3, y: 17.9))
        c.addQuadCurve(to: CGPoint(x: 13.1, y: 17), control: CGPoint(x: 9.3, y: 17.5))
        c.addQuadCurve(to: CGPoint(x: 7.5, y: 14.4), control: CGPoint(x: 11.5, y: 14.1))
        c.fillPath()
        c.move(to: CGPoint(x: 7.5, y: 13.1))
        c.addQuadCurve(to: CGPoint(x: 8.6, y: 18.1), control: CGPoint(x: 7, y: 16.6))
        c.strokePath()

        let fruit = CGMutablePath()
        fruit.move(to: CGPoint(x: 7.5, y: 13))
        fruit.addCurve(to: CGPoint(x: 0.9, y: 8.6), control1: CGPoint(x: 3.9, y: 14.4), control2: CGPoint(x: 0.9, y: 12.3))
        fruit.addCurve(to: CGPoint(x: 7.5, y: 2.6), control1: CGPoint(x: 0.9, y: 4.9), control2: CGPoint(x: 3.8, y: 2.6))
        fruit.addCurve(to: CGPoint(x: 14.1, y: 8.6), control1: CGPoint(x: 11.2, y: 2.6), control2: CGPoint(x: 14.1, y: 4.9))
        fruit.addCurve(to: CGPoint(x: 7.5, y: 13), control1: CGPoint(x: 14.1, y: 12.3), control2: CGPoint(x: 11.1, y: 14.4))
        fruit.closeSubpath()
        c.addPath(fruit)
        c.strokePath()

        let center = CGPoint(x: 7.5, y: 8)
        switch phase {
        case .idle, .retry:
            c.move(to: CGPoint(x: 7.5, y: 10.6))
            c.addLine(to: center)
            c.addLine(to: CGPoint(x: 9.8, y: 6.6))
            c.strokePath()
        case .paused:
            c.setLineWidth(1.8)
            for x in [6.0, 9.0] {
                c.move(to: CGPoint(x: x, y: 9.9))
                c.addLine(to: CGPoint(x: x, y: 6.1))
            }
            c.strokePath()
        case .running:
            c.addPath(fruit)
            if fraction >= 1 {
                c.fillPath()
            } else {
                c.clip()
                c.move(to: center)
                c.addArc(center: center, radius: 8, startAngle: .pi / 2,
                         endAngle: .pi / 2 - 2 * .pi * fraction, clockwise: true)
                c.fillPath()
            }
        case .resting: break
        }
    }

    private nonisolated static func drawCup(in c: CGContext, fraction: CGFloat) {
        c.move(to: CGPoint(x: 1, y: 3))
        c.addLine(to: CGPoint(x: 13, y: 3))
        c.move(to: CGPoint(x: 11.5, y: 12.1))
        c.addCurve(to: CGPoint(x: 10.8, y: 7.3), control1: CGPoint(x: 15.4, y: 12.6), control2: CGPoint(x: 15, y: 7.3))
        for x in [4.4, 7.9] {
            c.move(to: CGPoint(x: x, y: 14.9))
            c.addCurve(to: CGPoint(x: x, y: 17.8), control1: CGPoint(x: x - 1, y: 16.2), control2: CGPoint(x: x + 1, y: 16.6))
        }
        c.strokePath()

        let cup = CGMutablePath()
        cup.move(to: CGPoint(x: 1, y: 12.5))
        cup.addLine(to: CGPoint(x: 11.5, y: 12.5))
        cup.addLine(to: CGPoint(x: 11.5, y: 10))
        cup.addCurve(to: CGPoint(x: 1, y: 10), control1: CGPoint(x: 11.5, y: 3.7), control2: CGPoint(x: 1, y: 3.7))
        cup.closeSubpath()
        c.addPath(cup)
        c.strokePath()
        c.addPath(cup)
        c.clip()
        c.fill(CGRect(x: 1, y: 6, width: 10.5, height: 6 * fraction))
    }

    var body: some View {
        if live.idle {
            Image(nsImage: Self.idleIcon).accessibilityLabel("Toma")
        } else {
            // Only replace the template on a tick or session change. Rendering
            // it inside body can cause a status bar layout feedback loop.
            Image(nsImage: snapshot ?? Self.idleIcon)
                .accessibilityLabel(Text(verbatim: snapshot?.accessibilityDescription ?? "Toma"))
                .task(id: live) {
                    while !Task.isCancelled {
                        snapshot = Self.image(for: live, date: .now)
                        guard live.ticking else { return }
                        do { try await Task.sleep(for: .seconds(1)) } catch { return }
                    }
                }
                // Paused and waiting timers have no tick to refresh the title.
                .onChange(of: AppLanguage.current) {
                    snapshot = Self.image(for: live, date: .now)
                }
                .onDisappear { snapshot = nil }
        }
    }
}

/// MenuBarExtra caches a TimelineView's first text. Tick just this row so
/// opening the menu later reflects the work done since it was last opened.
private struct TrayToday: View {
    let model: Model
    @State private var now = Date.now

    var body: some View {
        let total = duration(model.todayTotals(at: now).seconds)
        Text(tr("今日专注  \(total)", "Focus today  \(total)"))
            .task(id: model.live) {
                while !Task.isCancelled {
                    now = .now
                    let interval = model.live.phase == .running ? 1 : 60
                    do { try await Task.sleep(for: .seconds(interval)) } catch { return }
                }
            }
    }
}

struct Tray: View {
    @Binding var model: Model
    @EnvironmentObject private var store: Store
    @Environment(\.openWindow) private var openWindow
    private var live: Session { model.live }
    private func open(_ page: Page) {
        model.tab = page
        openWindow(id: "toma")
        NSApp.activate()
    }

    private func select(_ item: SessionItem, from expected: Session) {
        guard live == expected, model.library.contains(item) else { return }
        if !expected.idle {
            if expected.sessionID == item.id {
                open(.focus)
                return
            }
            // A MenuBarExtra can be the only UI left after closing all windows.
            let alert = NSAlert()
            alert.messageText = tr("切换到「\(item.name)」？", "Switch to “\(item.name)”?")
            alert.informativeText = tr("「\(expected.name)」的有效专注会自动保存。没有有效专注时不新增记录。",
                                       "Your focus time on “\(expected.name)” will be saved automatically. No entry is added without focus time.")
            alert.addButton(withTitle: tr("结束并切换", "End and Switch"))
            alert.addButton(withTitle: tr("取消", "Cancel")).keyEquivalent = "\u{1b}"
            NSApp.activate()
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            // The phone may have changed the active visit or the destination
            // while the modal run loop was processing events.
            guard live == expected, model.library.contains(item) else { return }
        }
        model.resumeSession(item.id)
    }

    @ViewBuilder
    private func shortcuts(_ title: String, items: [SessionItem]) -> some View {
        if !items.isEmpty {
            let expected = live
            let names = Dictionary(items.map { ($0.name, 1) }, uniquingKeysWith: +)
            Menu(title) {
                shortcutRows(items.prefix(5), names: names, expected: expected)
                if items.count > 5 {
                    Divider()
                    Menu(tr("显示更多", "Show More")) {
                        shortcutRows(items.dropFirst(5), names: names, expected: expected)
                    }
                }
            }
        }
    }

    private func shortcutRows(_ items: ArraySlice<SessionItem>, names: [String: Int],
                              expected: Session) -> some View {
        ForEach(items) { item in
            let isCurrent = !expected.idle && expected.sessionID == item.id
            let label = names[item.name] == 1 ? item.name
                : item.name + " · " + item.lastUsed.formatted(
                    .dateTime.month(.defaultDigits).day().hour().minute().locale(AppLanguage.current.locale))
            Button {
                select(item, from: expected)
            } label: {
                Label {
                    Text(verbatim: label)
                } icon: {
                    Image(systemName: isCurrent ? "timer" : "play.fill")
                }
            }
        }
    }

    var body: some View {
        if let warning = model.storageWarning {
            Label(warning, systemImage: "exclamationmark.triangle.fill")
                .accessibilityIdentifier("trayStorageWarning")
            Divider()
        }
        TrayToday(model: model)
        Divider()
        Button(tr("打开 Toma", "Open Toma"), systemImage: "macwindow") { open(.focus) }
        if live.idle {
            Button(tr("新建专注", "New Session"), systemImage: "plus") { open(.focus) }
        } else {
            timerControls
        }
        let items = model.library.filter { !$0.archived }
        if !items.isEmpty {
            Divider()
            shortcuts(tr("已置顶", "Pinned"), items: items.filter(\.pinned))
            shortcuts(tr("最近专注", "Recent Sessions"), items: items.filter { !$0.pinned })
        }
        Divider()
        Button(tr("查看统计", "Show Stats"), systemImage: "chart.bar.fill") { open(.stats) }.keyboardShortcut(
            "a", modifiers: [.shift, .command])
        Button(tr("设置…", "Settings…"), systemImage: "gearshape") { open(.settings) }.keyboardShortcut(",")
        #if os(macOS) && TOMA_DIRECT
        CheckForUpdatesButton()
        #endif
        Divider()
        Button(tr("退出 Toma", "Quit Toma")) { NSApp.terminate(nil) }.keyboardShortcut("q")
    }

    @ViewBuilder private var timerControls: some View {
        Divider()
        if live.resting || live.phase == .retry {
            Button(
                live.resting ? tr("继续专注", "Resume Focus") : tr("重新开始本轮", "Restart Round"),
                systemImage: live.resting ? "play.fill" : "arrow.clockwise"
            ) {
                model.continueSession()
            }
        } else {
            Button(
                live.phase == .paused ? tr("继续计时", "Resume Timer") : tr("暂停计时", "Pause Timer"),
                systemImage: live.phase == .paused ? "play.fill" : "pause.fill"
            ) { model.live.pauseOrResume() }
            .disabled(!live.inRound)
        }
        Divider()
        Button(tr("减少 5 分钟", "Subtract 5 Minutes"), systemImage: "minus") { model.adjust(-5) }
            .disabled(!live.inRound || live.target <= 5)
        Button(tr("增加 5 分钟", "Add 5 Minutes"), systemImage: "plus") { model.adjust(5) }
            .disabled(!live.inRound || live.target > 175)
        Divider()
        Button(tr("休息", "Take a Break"), systemImage: "cup.and.saucer.fill") { model.live.takeBreak() }.disabled(!live.inRound)
        let currentID = live.id
        Button(tr("结束专注", "End Session"), systemImage: "stop.fill") {
            guard let entry = store.finishSession(currentID) else { return }
            openWindow.openFeedback(for: entry.id, in: store)
            NSApp.activate()
        }.disabled(live.idle)
        let attempt = live
        Menu(tr("放弃本轮", "Discard Round"), systemImage: "trash") {
            Button(tr("仅放弃本轮，保留事项", "Discard Round and Keep Session"), role: .destructive) {
                model.discardRound(ifUnchanged: attempt)
            }
        }.disabled(!live.inRound)
    }
}
#endif

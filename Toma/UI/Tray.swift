import SwiftUI

#if os(macOS)
import AppKit
import Combine

@MainActor
enum TrayLabel {
    private static func caption(for live: Session) -> String {
        let name = String(live.name.prefix(14)) + (live.name.count > 14 ? "…" : "")
        let prefix: String
        switch live.phase {
        case .resting: prefix = tr("休息 · ", "Break · ")
        case .paused: prefix = tr("暂停 · ", "Paused · ")
        case .retry: prefix = tr("待继续 · ", "Ready · ")
        default: prefix = ""
        }
        return prefix + name
    }

    static func progress(for live: Session, date: Date) -> Double {
        min(1, max(0, live.elapsed(date) / live.goal))
    }

    // One template keeps the tomato on the right and lets macOS tint the label.
    static func image(for live: Session, date: Date) -> NSImage {
        let phase = live.phase
        let caption = caption(for: live)
        let time = live.timer(date)
        let fraction = progress(for: live, date: date)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular),
            .foregroundColor: NSColor.black
        ]
        // Keep the name and tomato anchored when a digit rolls, when a long
        // countdown drops below one hour, and when the overtime sign appears.
        let name = NSAttributedString(string: caption, attributes: attributes)
        let clock = NSAttributedString(string: time, attributes: attributes)
        // Even a short focus or break can run more than an hour over.
        let reserved = NSAttributedString(string: "+00:00:00", attributes: attributes).size().width
        let right = ceil(name.size().width) + 4 + ceil(max(reserved, clock.size().width))
        let offset = live.idle ? 0 : right + 6
        let size = NSSize(width: offset + 15, height: 20)
        let image = NSImage(size: size, flipped: false) { bounds in
            if offset > 0 {
                name.draw(at: NSPoint(x: 0, y: (bounds.height - name.size().height) / 2))
                clock.draw(at: NSPoint(x: right - clock.size().width, y: (bounds.height - clock.size().height) / 2))
            }
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.saveGState()
            context.translateBy(x: offset, y: 0)
            drawIcon(in: context, phase: phase, fraction: fraction)
            context.restoreGState()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = live.idle ? "Toma" : "\(caption)  \(time)"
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

}

/// An app-level owner keeps the status item alive even with no open windows.
@MainActor
final class TrayDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private(set) var tray: Tray?

    func install(store: Store, openWindow: OpenWindowAction) {
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = item.button else { return }
        let tray = Tray(store: store, button: button, openWindow: openWindow)
        item.menu = tray.menu
        self.tray = tray
        statusItem = item
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

/// The menu owns its commands for an entire tracking session. Clock ticks
/// only draw into the status button and a fixed-size, noninteractive label.
@MainActor
final class Tray: NSObject, NSMenuDelegate {
    let menu = NSMenu(title: "Toma")
    private let store: Store
    private let button: NSButton
    private let openWindow: OpenWindowAction
    private let today = NSTextField(labelWithString: "")
    private var tracking = false
    private var sessionObserver: AnyCancellable?
    private var timer: Timer?

    init(store: Store, button: NSButton, openWindow: OpenWindowAction) {
        self.store = store
        self.button = button
        self.openWindow = openWindow
        super.init()
        menu.autoenablesItems = false
        menu.delegate = self
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleNone
        today.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        today.textColor = .secondaryLabelColor
        today.setAccessibilityIdentifier("trayToday")
        today.autoresizingMask = [.width]
        sessionObserver = store.$model.map(\.displayedSession).removeDuplicates().sink { [weak self] live in
            // @Published emits before store.model has been replaced.
            self?.draw(live, at: .now)
            self?.setTicking(live.ticking)
        }
    }

    deinit { timer?.invalidate() }

    private func setTicking(_ enabled: Bool) {
        guard enabled != (timer != nil) else { return }
        guard enabled else {
            timer?.invalidate()
            timer = nil
            return
        }
        let clock = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh(at: .now) }
        }
        RunLoop.main.add(clock, forMode: .default)
        RunLoop.main.add(clock, forMode: .eventTracking)
        timer = clock
    }

    private func draw(_ live: Session, at date: Date) {
        let image = TrayLabel.image(for: live, date: date)
        button.image = image
        button.setAccessibilityLabel(image.accessibilityDescription)
    }

    func refresh(at date: Date) {
        draw(store.model.displayedSession, at: date)
        if tracking { updateToday(at: date) }
    }

    private func updateToday(at date: Date) {
        let total = duration(store.model.todayTotals(at: date).seconds)
        let text = tr("今日专注  \(total)", "Focus today  \(total)")
        if today.stringValue != text { today.stringValue = text }
    }

    func menuWillOpen(_ menu: NSMenu) {
        tracking = true
        updateToday(at: .now)
    }

    func menuDidClose(_ menu: NSMenu) {
        tracking = false
    }

    private final class Command: NSMenuItem {
        var run: ((Tray) -> Void)?
    }

    @objc private func performCommand(_ item: Command) { item.run?(self) }

    @discardableResult
    private func add(_ title: String, _ symbol: String, to parent: NSMenu? = nil,
                     key: String = "", enabled: Bool = true, action: @escaping (Tray) -> Void) -> NSMenuItem {
        let item = Command(title: title, action: #selector(performCommand(_:)), keyEquivalent: key)
        item.target = self
        item.run = action
        item.isEnabled = enabled
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        (parent ?? menu).addItem(item)
        return item
    }

    private func submenu(_ title: String, in parent: NSMenu, icon: String? = nil, enabled: Bool = true) -> NSMenu {
        let item = parent.addItem(withTitle: title, action: nil, keyEquivalent: "")
        item.isEnabled = enabled
        if let icon { item.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil) }
        let children = NSMenu(title: title)
        children.autoenablesItems = false
        item.submenu = children
        return children
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard !tracking else { return }
        menu.removeAllItems()
        let model = store.model
        if let warning = model.storageWarning {
            let notice = menu.addItem(withTitle: warning, action: nil, keyEquivalent: "")
            notice.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)
            notice.isEnabled = false
            notice.setAccessibilityIdentifier("trayStorageWarning")
            menu.addItem(.separator())
        }
        let header = menu.addItem(withTitle: tr("今日专注", "Focus today"), action: nil, keyEquivalent: "")
        header.isEnabled = false
        let row = NSView(frame: NSRect(x: 0, y: 0, width: 236, height: 26))
        today.frame = row.bounds.insetBy(dx: 14, dy: 4)
        row.addSubview(today)
        header.view = row
        updateToday(at: .now)
        menu.addItem(.separator())
        add(tr("打开 Toma", "Open Toma"), "macwindow") { $0.open(.focus) }
        if model.live.idle {
            add(tr("新建专注", "New Session"), "plus") { $0.open(.focus) }
        } else {
            timerControls(model.live)
        }
        let items = model.library.filter { !$0.archived }
        if !items.isEmpty {
            menu.addItem(.separator())
            shortcuts(tr("已置顶", "Pinned"), items: items.filter(\.pinned), live: model.live)
            shortcuts(tr("最近专注", "Recent Sessions"), items: items.filter { !$0.pinned }, live: model.live)
        }
        menu.addItem(.separator())
        let stats = add(tr("查看统计", "Show Stats"), "chart.bar.fill", key: "a") { $0.open(.stats) }
        stats.keyEquivalentModifierMask = [.shift, .command]
        add(tr("设置…", "Settings…"), "gearshape", key: ",") { $0.open(.settings) }
        #if TOMA_DIRECT
        let update = add(tr("检查更新…", "Check for Updates…"), "arrow.triangle.2.circlepath",
                         enabled: DirectUpdates.shared.canCheckForUpdates) { _ in
            DirectUpdates.shared.checkForUpdates()
        }
        update.setAccessibilityIdentifier("checkForUpdates")
        #endif
        menu.addItem(.separator())
        add(tr("退出 Toma", "Quit Toma"), "power", key: "q") { _ in NSApp.terminate(nil) }
    }

    private func open(_ page: Page) {
        store.binding.wrappedValue.tab = page
        openWindow(id: "toma")
        NSApp.activate()
    }

    // A synced session can change between opening a menu and selecting a command.
    private func change(_ expected: Session, _ edit: (inout Model) -> Void) {
        var model = store.model
        guard model.live == expected else { return }
        edit(&model)
        store.replace(model)
    }

    private func timerControls(_ live: Session) {
        menu.addItem(.separator())
        if live.resting || live.phase == .retry {
            add(live.resting ? tr("继续专注", "Resume Focus") : tr("重新开始本轮", "Restart Round"),
                live.resting ? "play.fill" : "arrow.clockwise") { tray in
                tray.change(live) { $0.continueSession() }
            }
        } else {
            let paused = live.phase == .paused
            add(paused ? tr("继续计时", "Resume Timer") : tr("暂停计时", "Pause Timer"),
                paused ? "play.fill" : "pause.fill") { tray in
                tray.change(live) { $0.live.pauseOrResume() }
            }
        }
        menu.addItem(.separator())
        add(tr("减少 5 分钟", "Subtract 5 Minutes"), "minus", enabled: live.inRound && live.target > 5) { tray in
            tray.change(live) { $0.adjust(-5) }
        }
        add(tr("增加 5 分钟", "Add 5 Minutes"), "plus", enabled: live.inRound && live.target <= 175) { tray in
            tray.change(live) { $0.adjust(5) }
        }
        menu.addItem(.separator())
        add(tr("休息", "Take a Break"), "cup.and.saucer.fill", enabled: live.inRound) { tray in
            tray.change(live) { $0.live.takeBreak() }
        }
        add(tr("结束专注", "End Session"), "stop.fill") { tray in
            guard tray.store.model.live == live, let entry = tray.store.finishSession(live.id) else { return }
            tray.openWindow.openFeedback(for: entry.id, in: tray.store)
            NSApp.activate()
        }
        let discard = submenu(tr("放弃本轮", "Discard Round"), in: menu, icon: "trash", enabled: live.inRound)
        let confirm = add(tr("仅放弃本轮，保留事项", "Discard Round and Keep Session"),
                          "trash", to: discard, enabled: live.inRound) { tray in
            tray.change(live) { $0.discardRound(ifUnchanged: live) }
        }
        confirm.attributedTitle = NSAttributedString(string: confirm.title, attributes: [.foregroundColor: NSColor.systemRed])
    }

    private func shortcuts(_ title: String, items: [SessionItem], live: Session) {
        guard !items.isEmpty else { return }
        var group = submenu(title, in: menu)
        let names = Dictionary(items.map { ($0.name, 1) }, uniquingKeysWith: +)
        for (index, item) in items.enumerated() {
            if index == 5 {
                group.addItem(.separator())
                group = submenu(tr("显示更多", "Show More"), in: group)
            }
            let label = names[item.name] == 1 ? item.name
                : item.name + " · " + item.lastUsed.formatted(
                    .dateTime.month(.defaultDigits).day().hour().minute().locale(AppLanguage.current.locale))
            let isCurrent = !live.idle && live.sessionID == item.id
            add(label, isCurrent ? "timer" : "play.fill", to: group) { $0.select(item, from: live) }
        }
    }

    private func select(_ item: SessionItem, from expected: Session) {
        guard store.model.live == expected, store.model.library.contains(item) else { return }
        if !expected.idle {
            if expected.sessionID == item.id {
                open(.focus)
                return
            }
            let alert = NSAlert()
            alert.messageText = tr("切换到「\(item.name)」？", "Switch to “\(item.name)”?")
            alert.informativeText = tr("「\(expected.name)」的有效专注会自动保存。没有有效专注时不新增记录。",
                                       "Your focus time on “\(expected.name)” will be saved automatically. No entry is added without focus time.")
            alert.addButton(withTitle: tr("结束并切换", "End and Switch"))
            alert.addButton(withTitle: tr("取消", "Cancel")).keyEquivalent = "\u{1b}"
            NSApp.activate()
            guard alert.runModal() == .alertFirstButtonReturn,
                  store.model.library.contains(item) else { return }
        }
        change(expected) { $0.resumeSession(item.id) }
    }
}
#endif

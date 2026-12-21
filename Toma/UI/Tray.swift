import SwiftUI

#if os(macOS)
import AppKit

/// Keep a simple text item in the status bar. Recreating a rendered image
/// in a continuously scheduled menu label makes AppKit resize it indefinitely.
struct TrayLabel: View {
    let live: Session
    @State private var now = Date.now

    static func title(for live: Session, date: Date) -> String {
        let name = String(live.name.prefix(14)) + (live.name.count > 14 ? "…" : "")
        let prefix: String
        switch live.phase {
        case .resting: prefix = "休息 · "
        case .paused: prefix = "暂停 · "
        case .retry: prefix = "待继续 · "
        default: prefix = ""
        }
        let fraction = min(1, max(0, live.elapsed(date) / live.goal))
        let progress = ["○", "◔", "◑", "◕", "●"][Int(fraction * 4)]
        return "\(prefix)\(name)  \(live.timer(date))  \(progress)"
    }

    var body: some View {
        if live.idle {
            Label("Toma", systemImage: "timer")
        } else {
            Text(verbatim: Self.title(for: live, date: max(now, live.anchor)))
                .monospacedDigit()
                .task(id: live.ticking) {
                    now = .now
                    while live.ticking && !Task.isCancelled {
                        do { try await Task.sleep(for: .seconds(1)) } catch { return }
                        now = .now
                    }
                }
        }
    }
}

struct Tray: View {
    @Binding var model: Model
    @Environment(\.openWindow) private var openWindow
    private var live: Session { model.live }
    private func open(_ page: Page) {
        model.tab = page
        openWindow(id: "toma")
        NSApp.activate()
    }
    var body: some View {
        if let warning = model.storageWarning {
            Label(warning, systemImage: "exclamationmark.triangle.fill")
                .accessibilityIdentifier("trayStorageWarning")
            Divider()
        }
        Text("今日已记录  \(duration(model.today.reduce(0) { $0+$1.seconds }))")
        Divider()
        Button("打开 Toma", systemImage: "macwindow") { open(.focus) }
        Divider()
        Button("开始专注", systemImage: "play.fill") { open(.focus) }.disabled(!live.idle)
        if live.resting || live.phase == .retry {
            Button(
                live.resting ? "继续 Session" : "重新开始本轮",
                systemImage: live.resting ? "play.fill" : "arrow.clockwise"
            ) {
                model.continueSession()
            }
        } else {
            Button(
                live.phase == .paused ? "继续计时" : "暂停计时",
                systemImage: live.phase == .paused ? "play.fill" : "pause.fill"
            ) { model.live.pauseOrResume() }
            .disabled(!live.inRound)
        }
        Divider()
        Button("减少 5 分钟", systemImage: "minus") { model.adjust(-5) }.disabled(!live.inRound || live.target <= 5)
        Button("增加 5 分钟", systemImage: "plus") { model.adjust(5) }.disabled(!live.inRound || live.target > 175)
        Divider()
        Button("休息", systemImage: "cup.and.saucer.fill") { model.live.takeBreak() }.disabled(!live.inRound)
        Button("结束 Session", systemImage: "stop.fill") { model.endSession() }.disabled(live.idle)
        Button("重复上次专注", systemImage: "repeat") {
            if let entry = model.entries.max(by: { $0.end < $1.end }) {
                model.draft = entry.name
                model.startSession()
            }
        }.disabled(!live.idle || model.entries.isEmpty)
        let attempt = live
        Menu("放弃本轮", systemImage: "trash") {
            Button("放弃本轮并保留 Session", role: .destructive) { model.discardRound(ifUnchanged: attempt) }
        }.disabled(!live.inRound)
        Divider()
        Button("查看统计", systemImage: "chart.bar.fill") { open(.stats) }.keyboardShortcut(
            "a", modifiers: [.shift, .command])
        Button("设置…", systemImage: "gearshape") { open(.settings) }.keyboardShortcut(",")
        Divider()
        Button("退出 Toma") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}
#endif

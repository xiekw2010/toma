#if os(iOS)
import Foundation

/// Validate every command against the state the user saw on their wrist.
/// The phone alone advances and persists the Session.
@MainActor
final class WatchCommands {
    private unowned let store: Store
    private var revision = UUID()
    private var previous: Timing?

    private struct Timing: Equatable {
        let session: Session
        let minutes: Int
        let remind: Bool
    }

    init(store: Store) {
        self.store = store
    }

    func snapshot() -> WatchSnapshot {
        let model = store.model
        let timing = Timing(session: model.live, minutes: model.minutes, remind: model.remind)
        if previous != timing {
            revision = UUID()
            previous = timing
        }
        return WatchSnapshot(session: model.live, minutes: model.minutes, reminderEnabled: model.remind,
                             revision: revision, timestamp: .now)
    }

    func respond(to request: WatchRequest, at date: Date = .now) -> WatchReply {
        let current = snapshot()
        if request.action == .refresh { return WatchReply(snapshot: current, error: nil) }

        // Never turn a duplicate Pause into Resume, or end a newer session
        // because an old confirmation dialog was still open.
        let stale = WatchReply(snapshot: current, error: "计时状态已更新，请重试。")
        guard request.revision == current.revision else { return stale }
        var next = store.model
        guard next.storageWarning == nil else {
            return WatchReply(snapshot: current, error: "请先在 iPhone 上检查存储状态。")
        }
        switch request.action {
        case .start(let name) where next.live.idle:
            let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else {
                return WatchReply(snapshot: current, error: "请输入专注名称。")
            }
            guard title.utf8.count <= WatchSnapshot.titleByteLimit, title.count <= WatchSnapshot.titleLimit else {
                return WatchReply(snapshot: current, error: "专注名称太长，请缩短。")
            }
            next.draft = title
            next.startSession(at: date)
        case .pause where next.live.phase == .running, .resume where next.live.phase == .paused:
            next.live.pauseOrResume(at: date)
        case .takeBreak where next.live.inRound:
            next.live.takeBreak(at: date)
        case .proceed where next.live.resting || next.live.phase == .retry:
            next.continueSession(at: date)
        case .finish where !next.live.idle:
            next.endSession(at: date)
        default:
            return stale
        }
        store.replace(next, now: date)
        let error = store.model.storageWarning == nil ? nil : "更改未保存，请检查 iPhone 存储空间。"
        return WatchReply(snapshot: snapshot(), error: error)
    }
}
#endif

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
        let language: String
        let shortcuts: [WatchShortcut]
    }

    init(store: Store) {
        self.store = store
    }

    private func shortcuts(for model: Model) -> [WatchShortcut] {
        guard model.live.idle else { return [] }
        let items = model.library.filter { !$0.archived }
        let labels = items.map { WatchSnapshot.boundedTitle($0.name, byteLimit: 256) }
        let counts = Dictionary(labels.map { ($0, 1) }, uniquingKeysWith: +)
        return items.enumerated().map { index, item in
            let label = labels[index]
            return WatchShortcut(id: item.id, name: label.isEmpty ? "…" : label, pinned: item.pinned,
                                 lastUsed: counts[label] == 1 ? nil : item.lastUsed,
                                 hasMore: index + 1 < items.count && items[index + 1].pinned == item.pinned)
        }
    }

    func snapshot() -> WatchSnapshot {
        let model = store.model
        let rows = shortcuts(for: model)
        let timing = Timing(session: model.displayedSession, minutes: model.minutes, remind: model.remind,
                            language: AppLanguage.preference.rawValue, shortcuts: rows)
        if previous != timing {
            revision = UUID()
            previous = timing
        }
        let pinned = rows.prefix { $0.pinned }
        let first = pinned.prefix(WatchShortcut.pageSize) + rows.dropFirst(pinned.count).prefix(WatchShortcut.pageSize)
        return WatchSnapshot(session: timing.session, minutes: model.minutes, reminderEnabled: model.remind,
                             revision: revision, timestamp: .now, shortcuts: first.isEmpty ? nil : Array(first),
                             language: timing.language)
    }

    func respond(to request: WatchRequest, at date: Date = .now) -> WatchReply {
        let current = snapshot()
        if request.action == .refresh { return WatchReply(snapshot: current, error: nil) }

        // Never turn a duplicate Pause into Resume, or end a newer session
        // because an old confirmation dialog was still open.
        let stale = WatchReply.failure(.stale, snapshot: current)
        guard request.revision == current.revision else { return stale }
        if case .more(let cursor) = request.action {
            guard let rows = previous?.shortcuts,
                  let index = rows.firstIndex(where: { $0.id == cursor }), rows[index].hasMore else { return stale }
            let page = rows.dropFirst(index + 1).prefix(WatchShortcut.pageSize).prefix { $0.pinned == rows[index].pinned }
            return WatchReply(snapshot: current, error: nil, additional: Array(page))
        }
        var next = store.model
        guard next.storageWarning == nil else {
            return .failure(.storage, snapshot: current)
        }
        switch request.action {
        case .start(let name) where next.live.idle:
            let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else {
                return .failure(.missingTitle, snapshot: current)
            }
            guard title.utf8.count <= WatchSnapshot.titleByteLimit, title.count <= WatchSnapshot.titleLimit else {
                return .failure(.longTitle, snapshot: current)
            }
            next.draft = title
            next.startSession(at: date)
        case .continueSession(let id) where next.live.idle:
            guard previous?.shortcuts.contains(where: { $0.id == id }) == true else { return stale }
            next.resumeSession(id, at: date)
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
        if store.model.storageWarning != nil { return .failure(.save, snapshot: snapshot()) }
        return WatchReply(snapshot: snapshot(), error: nil)
    }
}
#endif

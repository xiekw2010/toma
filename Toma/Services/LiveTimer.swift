#if os(iOS)
import ActivityKit
import Foundation

extension TimerAttributes.ContentState {
    init(session: Session, now: Date = .now) {
        let phase: Phase
        switch session.phase {
        case .idle: preconditionFailure("Idle sessions have no Live Activity")
        case .running: phase = .running
        case .paused: phase = .paused
        case .resting: phase = .resting
        case .retry: phase = .retry
        }
        self.init(
            phase: phase, round: session.round, goal: session.goal, deadline: session.deadline,
            reachedGoal: session.ticking && session.elapsed(now) >= session.goal,
            frozenTime: phase == .paused ? session.timer(session.anchor) : nil,
            frozenProgress: phase == .paused ? min(1, session.elapsed(session.anchor) / session.goal) : nil,
            language: AppLanguage.preference.rawValue
        )
    }
}

/// One serialized writer for all windows. Only transitions publish new data.
/// The extension derives time and progress from the same deadline as the app.
@MainActor
final class LiveTimer {
    private typealias Card = Activity<TimerAttributes>
    private var pending: Session?
    private var processing = false
    private var presented: UUID?
    private var foreground = false
    private var boundary: Task<Void, Never>?

    func setForeground(_ active: Bool, session: Session) {
        foreground = active
        if active { reconcile(session) } else { boundary?.cancel() }
    }

    func reconcile(_ session: Session) {
        // Publish once at the boundary while active. While suspended WidgetKit
        // switches presentation when the activity becomes stale.
        boundary?.cancel()
        if foreground, let deadline = session.deadline, deadline > .now {
            boundary = Task { [weak self] in
                do {
                    try await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow)))
                    guard !Task.isCancelled, self?.foreground == true else { return }
                    self?.reconcile(session)
                } catch {}
            }
        }
        pending = session
        guard !processing else { return }
        processing = true
        Task { await drain() }
    }

    private func drain() async {
        defer { processing = false }
        while let session = pending {
            pending = nil
            let cards = Card.activities
            let current = session.idle ? nil : cards.first { $0.attributes.sessionID == session.id }
            for card in cards where card.id != current?.id {
                await card.end(nil, dismissalPolicy: .immediate)
            }
            // The user may have started another session while the old one was ending.
            guard pending == nil else { continue }
            guard !session.idle else {
                presented = nil
                continue
            }
            let state = TimerAttributes.ContentState(session: session)
            let content = ActivityContent(state: state, staleDate: state.reachedGoal ? nil : state.deadline)
            if let current {
                presented = session.id
                if current.content.state != state { await current.update(content) }
            } else if foreground, presented != session.id, ActivityAuthorizationInfo().areActivitiesEnabled {
                // Don't bring a dismissed activity back on every foreground transition.
                do {
                    _ = try Card.request(attributes: TimerAttributes(sessionID: session.id),
                                         content: content, pushType: nil)
                    presented = session.id
                } catch {
                    // An inactive app cannot start an activity. Retry on the next foreground event.
                    presented = nil
                }
            }
        }
    }
}
#endif

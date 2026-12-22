import Foundation

/// A watch can redraw the clock without receiving ticks. No timeline, notes or
/// individual intervals cross the link, even for a very long Session.
nonisolated struct WatchSnapshot: Codable, Equatable, Sendable {
    static let titleLimit = 60
    static let titleByteLimit = 1024

    let revision: UUID
    let timestamp: Date
    let phase: Session.Phase
    let name: String
    let round: Int
    let minutes: Int
    let goal: TimeInterval
    let deadline: Date?
    let reminderEnabled: Bool
    private let anchor: Date
    private let elapsedAtAnchor: TimeInterval
    private let roundGoal: TimeInterval
    private let completed: Int

    init(session: Session, minutes: Int, reminderEnabled: Bool, revision: UUID, timestamp: Date) {
        self.revision = revision
        self.timestamp = timestamp
        phase = session.phase
        // A single composed character can contain thousands of Unicode scalars.
        var title = ""
        for character in session.name.prefix(Self.titleLimit) {
            guard title.utf8.count + character.utf8.count <= Self.titleByteLimit else { break }
            title.append(character)
        }
        name = title
        round = session.round
        self.minutes = minutes
        goal = session.idle ? Double(minutes) * 60 : session.goal
        deadline = session.deadline
        self.reminderEnabled = reminderEnabled
        anchor = session.anchor
        elapsedAtAnchor = session.elapsed(session.anchor)
        roundGoal = session.roundGoal
        completed = session.completed
    }

    func elapsed(at date: Date) -> TimeInterval {
        guard deadline != nil else { return elapsedAtAnchor }
        return elapsedAtAnchor + max(0, date.timeIntervalSince(anchor))
    }

    func timer(at date: Date) -> String {
        timerString(goal: goal, elapsed: elapsed(at: date))
    }

    func tomatoes(at date: Date) -> Int {
        guard phase == .running || phase == .paused else { return completed }
        return completed + tomatoCount(seconds: elapsed(at: date), goal: roundGoal)
    }
}

nonisolated enum WatchAction: Codable, Equatable, Sendable {
    case refresh, start(String), pause, resume, takeBreak, proceed, finish
}

nonisolated struct WatchRequest: Codable, Sendable {
    let action: WatchAction
    let revision: UUID?
}

nonisolated struct WatchReply: Codable, Sendable {
    let snapshot: WatchSnapshot
    let error: String?
}

import Foundation

/// Only the phone owns the full session. The last-used date disambiguates
/// duplicate labels without transferring notes or individual work intervals.
nonisolated struct WatchShortcut: Codable, Equatable, Sendable, Identifiable {
    static let pageSize = 5
    let id: UUID
    let name: String
    let pinned: Bool
    let lastUsed: Date?
    let hasMore: Bool
}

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
    // Phones predating the language picker do not send a preference.
    let language: String?
    // Nil for earlier phones and while timing.
    let shortcuts: [WatchShortcut]?
    private let anchor: Date
    private let elapsedAtAnchor: TimeInterval
    private let roundGoal: TimeInterval
    private let completed: Int

    static func boundedTitle(_ name: String, byteLimit: Int = titleByteLimit) -> String {
        // A single composed character can contain thousands of Unicode scalars.
        var title = ""
        for character in name.prefix(titleLimit) {
            guard title.utf8.count + character.utf8.count <= byteLimit else { break }
            title.append(character)
        }
        return title
    }

    init(session: Session, minutes: Int, reminderEnabled: Bool, revision: UUID, timestamp: Date,
         shortcuts: [WatchShortcut]? = nil, language: String? = nil) {
        self.revision = revision
        self.timestamp = timestamp
        phase = session.phase
        name = Self.boundedTitle(session.name)
        self.shortcuts = shortcuts
        self.language = language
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
    case continueSession(UUID), more(after: UUID)
}

nonisolated struct WatchRequest: Codable, Sendable {
    let action: WatchAction
    let revision: UUID?
}

nonisolated struct WatchReply: Codable, Sendable {
    let snapshot: WatchSnapshot
    let error: String?
    var additional: [WatchShortcut]?
    var errorCode: String?

    static func failure(_ issue: WatchIssue, snapshot: WatchSnapshot) -> Self {
        // Keep the human-readable error for older watches. New watches can
        // follow their own locale when the phone selects the system setting.
        Self(snapshot: snapshot, error: issue.message, errorCode: issue.rawValue)
    }
}

nonisolated enum WatchIssue: String {
    case stale, storage, missingTitle, longTitle, save

    var message: String {
        switch self {
        case .stale: tr("计时状态已更新，请重试。", "The timer changed. Try again.")
        case .storage: tr("请先在 iPhone 上检查存储状态。", "Check the available storage on your iPhone.")
        case .missingTitle: tr("请输入事项名称。", "Enter a session name.")
        case .longTitle: tr("事项名称太长，请缩短。", "Choose a shorter session name.")
        case .save: tr("更改未保存，请检查 iPhone 存储空间。", "Changes weren’t saved. Check your iPhone storage.")
        }
    }
}

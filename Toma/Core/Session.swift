import Foundation

nonisolated func clockString(_ seconds: Double) -> String {
    let n = max(0, Int(seconds))
    let hours = n >= 3600 ? String(format: "%02ld:", n / 3600) : ""
    return hours + String(format: "%02ld:%02ld", n / 60 % 60, n % 60)
}

nonisolated func duration(_ seconds: Int) -> String {
    if seconds < 60 { return "\(seconds) 秒" }
    var parts: [String] = []
    if seconds >= 3600 { parts.append("\(seconds / 3600) 小时") }
    if seconds % 3600 >= 60 { parts.append("\(seconds / 60 % 60) 分") }
    if seconds % 60 != 0 { parts.append("\(seconds % 60) 秒") }
    return parts.joined(separator: " ")
}

nonisolated enum IntervalKind: String, Codable, Sendable {
    case work = "专注", pause = "暂停", rest = "休息", discarded = "已放弃"
}

nonisolated struct Span: Identifiable, Equatable, Codable, Sendable {
    let id: UUID
    let kind: IntervalKind
    let seconds: TimeInterval
    let round: Int?
    let goal: TimeInterval?

    init(
        _ kind: IntervalKind, _ seconds: TimeInterval, id: UUID = UUID(),
        round: Int? = nil, goal: TimeInterval? = nil
    ) {
        self.id = id
        self.kind = kind
        self.seconds = max(0, seconds)
        self.round = round
        self.goal = goal
    }
}

extension Array where Element == Span {
    nonisolated func sum(_ kind: IntervalKind? = nil) -> TimeInterval {
        reduce(0) { $0 + ((kind == nil || $1.kind == kind) ? $1.seconds : 0) }
    }
}

/// Display-only totals. An open Session can contribute without writing an Entry.
nonisolated struct FocusTotals: Equatable {
    var seconds = 0
    var completed = 0
    var sessions = 0

    static func + (lhs: Self, rhs: Self) -> Self {
        Self(seconds: lhs.seconds + rhs.seconds, completed: lhs.completed + rhs.completed,
             sessions: lhs.sessions + rhs.sessions)
    }
}

nonisolated struct Entry: Identifiable, Equatable, Codable, Sendable {
    let id: UUID
    let name: String
    let date: Date
    let spans: [Span]
    let completed: Int
    let closed: Date?

    var seconds: Int { Int(spans.sum(.work)) }
    var totals: FocusTotals { FocusTotals(seconds: seconds, completed: completed, sessions: 1) }
    var end: Date { closed ?? date.addingTimeInterval(spans.sum()) }

    init(id: UUID = UUID(), name: String, date: Date, spans: [Span], completed: Int, closed: Date? = nil) {
        self.id = id
        self.name = name
        self.date = date
        self.spans = spans
        self.completed = completed
        self.closed = closed
    }
}

/// Only user actions advance the phase. The wall-clock anchor survives sleep,
/// process termination and handoff to another device without a running timer.
nonisolated struct Session: Identifiable, Equatable, Codable, Sendable {
    enum Phase: String, Codable, Sendable { case idle, running, paused, resting, retry }

    let id: UUID
    let name: String
    let origin: Date
    private(set) var phase: Phase
    private(set) var anchor: Date
    var target: Int {
        didSet { target = min(180, max(1, target)) }
    }
    private(set) var restMinutes = 5
    private(set) var completed = 0
    private(set) var round = 1

    // Keep the open round separate so abandoning it can't erase earlier work.
    private(set) var settled: [Span] = []
    private(set) var current: [Span] = []

    init(
        phase: Phase = .idle,
        name: String = "",
        origin: Date = .now,
        anchor: Date? = nil,
        target: Int = 25,
        id: UUID? = nil
    ) {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let active = phase != .idle && !title.isEmpty
        self.phase = active ? phase : .idle
        self.name = active ? title : ""
        self.target = min(180, max(1, target))
        // The idle state is identical on all devices.
        self.origin = active ? origin : Date(timeIntervalSince1970: 0)
        self.anchor = active ? max(origin, anchor ?? origin) : self.origin
        self.id = active ? (id ?? UUID()) : UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
    }

    var idle: Bool { phase == .idle }
    var resting: Bool { phase == .resting }
    var inRound: Bool { phase == .running || phase == .paused }
    var ticking: Bool { phase == .running || resting }
    var goal: TimeInterval { Double(resting ? restMinutes : target) * 60 }
    var deadline: Date? {
        ticking ? anchor.addingTimeInterval(goal - current.sum(.work)) : nil
    }

    func elapsed(_ date: Date) -> TimeInterval {
        current.sum(.work) + (ticking ? max(0, date.timeIntervalSince(anchor)) : 0)
    }

    func focusTotals(at date: Date) -> FocusTotals {
        // During a break elapsed() measures the break itself. Only add work
        // from the open round, rounding once just as Entry.seconds does.
        let seconds = Int(settled.sum(.work) + (inRound ? elapsed(date) : 0))
        guard seconds > 0 else { return FocusTotals() }
        return FocusTotals(seconds: seconds, completed: roundProgress(at: date).total, sessions: 1)
    }

    /// A reached goal counts immediately, but remains reversible until the
    /// round closes. Keep all four dots filled until the next cycle starts.
    func roundProgress(at date: Date) -> (total: Int, inCycle: Int) {
        let reached = inRound && elapsed(date) >= goal ? 1 : 0
        let total = completed + reached
        let inCycle = resting && restMinutes == 15 ? 4 : completed % 4 + reached
        return (total, inCycle)
    }

    func timer(_ date: Date) -> String {
        let remaining = goal - elapsed(date).rounded(.down)
        return (remaining <= 0 ? "+" : "") + clockString(abs(remaining))
    }

    func status(_ date: Date) -> String {
        switch phase {
        case .idle: return "准备专注"
        case .running: return elapsed(date) >= goal ? "已达目标 · 继续专注" : "专注中"
        case .paused: return "已暂停"
        case .resting: return restMinutes == 15 ? "长休息" : "短休息"
        case .retry: return "本轮已放弃"
        }
    }

    /// Resume the same Session after a break or a discarded attempt.
    mutating func start(at date: Date = .now) {
        guard resting || phase == .retry else { return }
        settleWait(at: date)
        if resting { round += 1 }
        phase = .running
    }

    mutating func pauseOrResume(at date: Date = .now) {
        guard inRound else { return }
        closeInterval(at: date)
        phase = phase == .running ? .paused : .running
    }

    mutating func discard(at date: Date = .now) {
        guard inRound else { return }
        closeInterval(at: date)
        let discarded = current.sum()
        if discarded > 0 {
            settled.append(Span(.discarded, discarded, round: round, goal: goal))
        }
        current.removeAll()
        phase = .retry
    }

    mutating func takeBreak(at date: Date = .now) {
        guard inRound else { return }
        closeRound(at: date)
        phase = .resting
    }

    mutating func finish(at date: Date = .now) -> Entry? {
        guard !idle else { return nil }
        if inRound { closeRound(at: date) } else { settleWait(at: date) }
        defer { self = Session(target: target) }
        guard settled.sum(.work) >= 1 else { return nil }
        return Entry(id: id, name: name, date: origin, spans: settled, completed: completed, closed: anchor)
    }

    // Never move the anchor back if the wall clock is adjusted on another device.
    private mutating func advance(to date: Date) -> TimeInterval {
        let previous = anchor
        anchor = max(previous, date)
        return anchor.timeIntervalSince(previous)
    }

    private mutating func settleWait(at date: Date) {
        let seconds = advance(to: date)
        if seconds > 0 {
            settled.append(Span(resting ? .rest : .pause, seconds, round: round, goal: resting ? goal : nil))
        }
    }

    private mutating func closeInterval(at date: Date) {
        let seconds = advance(to: date)
        if seconds > 0 {
            current.append(Span(phase == .running ? .work : .pause, seconds, round: round, goal: goal))
        }
    }

    private mutating func closeRound(at date: Date) {
        closeInterval(at: date)
        let reached = current.sum(.work) >= goal
        settled += current
        current.removeAll()
        if reached { completed += 1 }
        restMinutes = reached && completed.isMultiple(of: 4) ? 15 : 5
    }
}

import Foundation

nonisolated func clockString(_ seconds: Double) -> String {
    let n = max(0, Int(seconds))
    let hours = n >= 3600 ? String(format: "%02ld:", n / 3600) : ""
    return hours + String(format: "%02ld:%02ld", n / 60 % 60, n % 60)
}

nonisolated func duration(_ seconds: Int) -> String {
    let english = AppLanguage.current == .english
    if seconds < 60 { return "\(seconds)" + (english ? "s" : " 秒") }
    var parts: [String] = []
    if seconds >= 3600 { parts.append("\(seconds / 3600)" + (english ? "h" : " 小时")) }
    if seconds % 3600 >= 60 { parts.append("\(seconds / 60 % 60)" + (english ? "m" : " 分")) }
    if seconds % 60 != 0 { parts.append("\(seconds % 60)" + (english ? "s" : " 秒")) }
    return parts.joined(separator: " ")
}

nonisolated enum IntervalKind: String, Codable, Sendable {
    // Raw values are stable archive keys, independent of the display language.
    case work = "专注", pause = "暂停", rest = "休息", discarded = "已放弃"
}

nonisolated func tomatoCount(seconds: TimeInterval, goal: TimeInterval) -> Int {
    Int(exactly: (seconds / goal).rounded(.down)) ?? 0
}

nonisolated func timerString(goal: TimeInterval, elapsed: TimeInterval) -> String {
    let remaining = goal - elapsed.rounded(.down)
    return (remaining <= 0 ? "+" : "") + clockString(abs(remaining))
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

    // Earlier builds saved at most one tomato per round. Recover each round's
    // first recorded goal and join work on both sides of a pause before flooring.
    nonisolated func recountedTomatoes() -> Int? {
        var total = 0
        var unit: (round: Int, goal: TimeInterval, work: TimeInterval)?
        for span in self where span.kind == .work {
            guard let number = span.round, number > 0, span.seconds >= 0 else { return nil }
            if number != unit?.round {
                guard let goal = span.goal, (60...10_800).contains(goal) else { return nil }
                if let unit { total += tomatoCount(seconds: unit.work, goal: unit.goal) }
                unit = (number, goal, 0)
            }
            unit?.work += span.seconds
        }
        guard let unit else { return nil }
        return total + tomatoCount(seconds: unit.work, goal: unit.goal)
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
    var name: String
    // id remains the immutable timer/visit key used by the watch, the lock
    // screen and feedback. Legacy visits implicitly own their own Session.
    var parentID: UUID?
    var sessionID: UUID { parentID ?? id }
    let date: Date
    let spans: [Span]
    let completed: Int
    let closed: Date?

    private enum CodingKeys: String, CodingKey {
        case id, name, date, spans, completed, closed, parentID
    }
    var displayedSeconds: Int? = nil
    var seconds: Int { displayedSeconds ?? Int(spans.sum(.work)) }
    var lastGoal: Int? {
        guard let last = spans.last(where: { $0.kind == .work }) else { return nil }
        // Older builds could write different goals before and after a pause.
        // Match the original unit used by recountedTomatoes().
        let first = last.round.flatMap { number in spans.first { $0.kind == .work && $0.round == number } }
        guard let goal = first?.goal ?? last.goal, (60...10800).contains(goal) else { return nil }
        return Int(goal / 60)
    }
    var lastRound: Int { spans.compactMap(\.round).max() ?? 1 }
    var totals: FocusTotals { FocusTotals(seconds: seconds, completed: completed, sessions: 1) }
    var end: Date { closed ?? date.addingTimeInterval(spans.sum()) }

    init(id: UUID = UUID(), name: String, date: Date, spans: [Span], completed: Int, closed: Date? = nil, parentID: UUID? = nil) {
        self.id = id
        self.name = name
        self.date = date
        self.spans = spans
        self.completed = completed
        self.closed = closed
        self.parentID = parentID
    }

    init(from decoder: Decoder) throws {
        let data = try decoder.container(keyedBy: CodingKeys.self)
        id = try data.decode(UUID.self, forKey: .id)
        name = try data.decode(String.self, forKey: .name)
        parentID = try data.decodeIfPresent(UUID.self, forKey: .parentID)
        date = try data.decode(Date.self, forKey: .date)
        closed = try data.decodeIfPresent(Date.self, forKey: .closed)
        spans = try data.decode([Span].self, forKey: .spans)
        completed = try spans.recountedTomatoes() ?? data.decode(Int.self, forKey: .completed)
    }
}

/// Only user actions advance the phase. The wall-clock anchor survives sleep,
/// process termination and handoff to another device without a running timer.
nonisolated struct Session: Identifiable, Equatable, Codable, Sendable {
    enum Phase: String, Codable, Sendable { case idle, running, paused, resting, retry }

    let id: UUID
    var name: String
    // id remains the immutable timer/visit key used by the watch, the lock
    // screen and feedback. Legacy visits implicitly own their own Session.
    var parentID: UUID?
    var sessionID: UUID { parentID ?? id }
    let origin: Date
    private(set) var phase: Phase
    private(set) var anchor: Date
    var target: Int {
        didSet {
            target = min(180, max(1, target))
            if idle { roundGoal = Double(target) * 60 }
        }
    }
    // The reminder can move by five minutes without changing the unit already in use.
    private(set) var roundGoal: TimeInterval
    private(set) var configuredMinutes: Int?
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
        id: UUID? = nil,
        parentID: UUID? = nil,
        startingRound: Int = 1
    ) {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let active = phase != .idle && !title.isEmpty
        self.parentID = active ? parentID : nil
        self.round = active ? max(1, startingRound) : 1
        self.phase = active ? phase : .idle
        self.name = active ? title : ""
        self.target = min(180, max(1, target))
        self.roundGoal = Double(self.target) * 60
        self.configuredMinutes = active ? self.target : nil
        // The idle state is identical on all devices.
        self.origin = active ? origin : Date(timeIntervalSince1970: 0)
        self.anchor = active ? max(origin, anchor ?? origin) : self.origin
        self.id = active ? (id ?? UUID()) : UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
    }

    init(from decoder: Decoder) throws {
        let data = try decoder.container(keyedBy: CodingKeys.self)
        id = try data.decode(UUID.self, forKey: .id)
        name = try data.decode(String.self, forKey: .name)
        parentID = try data.decodeIfPresent(UUID.self, forKey: .parentID)
        origin = try data.decode(Date.self, forKey: .origin)
        phase = try data.decode(Phase.self, forKey: .phase)
        anchor = try data.decode(Date.self, forKey: .anchor)
        target = try data.decode(Int.self, forKey: .target)
        restMinutes = try data.decode(Int.self, forKey: .restMinutes)
        round = try data.decode(Int.self, forKey: .round)
        settled = try data.decode([Span].self, forKey: .settled)
        current = try data.decode([Span].self, forKey: .current)
        completed = try settled.recountedTomatoes() ?? data.decode(Int.self, forKey: .completed)
        configuredMinutes = try data.decodeIfPresent(Int.self, forKey: .configuredMinutes)
        let initial = try data.decodeIfPresent(TimeInterval.self, forKey: .roundGoal)
            ?? current.first(where: { $0.kind == .work })?.goal
        roundGoal = initial.flatMap { (60...10_800).contains($0) ? $0 : nil } ?? Double(target) * 60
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

    /// Each whole unit counts immediately and remains reversible until the round closes.
    func roundProgress(at date: Date) -> (total: Int, inCycle: Int) {
        let earned = inRound ? tomatoCount(seconds: elapsed(date), goal: roundGoal) : 0
        let total = completed + earned
        let showFull = earned > 0 || (resting && restMinutes == 15)
        return (total, showFull && total.isMultiple(of: 4) ? 4 : total % 4)
    }

    func timer(_ date: Date) -> String {
        timerString(goal: goal, elapsed: elapsed(date))
    }

    func status(_ date: Date) -> String {
        switch phase {
        case .idle: return tr("准备专注", "Ready to focus")
        case .running:
            return elapsed(date) >= goal
                ? tr("倒计时结束 · 继续专注", "Countdown ended · Still focusing")
                : tr("专注中", "Focusing")
        case .paused: return tr("已暂停", "Paused")
        case .resting: return restMinutes == 15 ? tr("长休息", "Long break") : tr("短休息", "Short break")
        case .retry: return tr("本轮已放弃", "Round discarded")
        }
    }

    /// Resume the same Session after a break or a discarded attempt.
    mutating func start(at date: Date = .now) {
        guard resting || phase == .retry else { return }
        settleWait(at: date)
        if resting { round += 1 }
        configuredMinutes = target
        roundGoal = Double(target) * 60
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
        defer { self = Session(target: target) }
        return reportingEntry(at: date)
    }

    /// Project the open interval without advancing the timer. The UI may show
    /// a visit before its first second or while waiting to retry.
    func reportingEntry(at date: Date, includingEmpty: Bool = false) -> Entry? {
        guard !idle else { return nil }
        var spans = settled + current
        // Keep the open segment's identity stable between ticks.
        if let span = openInterval(at: date, id: id) { spans.append(span) }
        guard includingEmpty || spans.sum(.work) >= 1 else { return nil }
        return Entry(id: id, name: name, date: origin, spans: spans,
                     completed: roundProgress(at: date).total, closed: max(anchor, date), parentID: parentID)
    }

    private func openInterval(at date: Date, id: UUID) -> Span? {
        let seconds = date.timeIntervalSince(anchor)
        guard seconds > 0 else { return nil }
        switch phase {
        case .running, .paused:
            return Span(phase == .running ? .work : .pause, seconds, id: id, round: round, goal: roundGoal)
        case .resting, .retry:
            return Span(resting ? .rest : .pause, seconds, id: id, round: round, goal: resting ? goal : nil)
        case .idle:
            return nil
        }
    }

    private mutating func settleWait(at date: Date) {
        guard let span = openInterval(at: date, id: UUID()) else { return }
        settled.append(span)
        anchor = date
    }

    private mutating func closeInterval(at date: Date) {
        guard let span = openInterval(at: date, id: UUID()) else { return }
        current.append(span)
        anchor = date
    }

    private mutating func closeRound(at date: Date) {
        closeInterval(at: date)
        let earned = tomatoCount(seconds: current.sum(.work), goal: roundGoal)
        settled += current
        current.removeAll()
        // One overtime round can take the count from e.g. three to five.
        restMinutes = (completed + earned) / 4 > completed / 4 ? 15 : 5
        completed += earned
    }
}

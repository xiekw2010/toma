import Foundation

extension Entry {
    /// A projection for the timeline. Editing and deletion use the original visit ID.
    func portion(on date: Date, calendar: Calendar = .current) -> Entry? {
        guard let day = calendar.dateInterval(of: .day, for: date) else { return nil }
        return portion(in: day)
    }

    /// Work is a duration, but each tomato is an event at the instant a goal
    /// is reached. A goal reached exactly at midnight belongs to the new day.
    fileprivate func portion(in interval: DateInterval) -> Entry? {
        guard date < interval.end, end >= interval.start else { return nil }
        if date >= interval.start, end < interval.end { return self }

        var pieces: [Span] = []
        var cursor = date
        var before = 0.0, through = 0.0
        var round: Int?
        var unit = 0.0, prior = 0.0
        var tomatoes = 0
        var canRecount = true
        for span in spans {
            let start = cursor
            cursor = start.addingTimeInterval(span.seconds)
            let lower = min(span.seconds, max(0, interval.start.timeIntervalSince(start)))
            let upper = min(span.seconds, max(0, interval.end.timeIntervalSince(start)))
            if upper > lower {
                pieces.append(Span(span.kind, upper - lower, id: span.id, round: span.round, goal: span.goal))
            }
            guard span.kind == .work else { continue }
            before += lower
            through += upper

            // Join work separated by pauses. A changed reminder never changes
            // the size of the unit initially recorded for this round.
            if span.round != round {
                round = span.round
                unit = span.goal ?? 0
                prior = 0
            }
            guard let round, round > 0, (60...10_800).contains(unit) else {
                canRecount = false
                continue
            }
            func earned(before boundary: Date, elapsed: TimeInterval) -> Int {
                guard boundary > start else { return 0 }
                let total = prior + elapsed
                let limit = boundary <= cursor ? total.nextDown : total
                return max(0, tomatoCount(seconds: limit, goal: unit) - tomatoCount(seconds: prior, goal: unit))
            }
            tomatoes += earned(before: interval.end, elapsed: upper) - earned(before: interval.start, elapsed: lower)
            prior += span.seconds
        }
        // For old records without round goals there is no threshold timestamp.
        // Keep their stored count exactly once on the original start date.
        if !canRecount { tomatoes = date >= interval.start ? completed : 0 }
        // Difference two cumulative values so fractional seconds crossing a
        // boundary are not independently rounded away in both buckets.
        let seconds = Int(through) - Int(before)
        guard seconds > 0 || tomatoes > 0 else { return nil }
        var part = Entry(id: id, name: name, date: max(date, interval.start), spans: pieces,
                         completed: tomatoes, closed: min(end, interval.end), parentID: parentID)
        part.displayedSeconds = seconds
        return part
    }
}

extension Session {
    /// Use precisely the same intervals that ending now would save, without
    /// advancing the real timer or writing anything to disk.
    fileprivate func reportingEntry(at date: Date) -> Entry? {
        guard !idle else { return nil }
        var snapshot = self
        return snapshot.finish(at: date)
    }
}

/// Deduplicate the parent Session within each requested period, including when
/// another visit to a saved Session is still running.
private struct SessionTotals {
    private var ids: Set<UUID> = []
    private(set) var value = FocusTotals()

    mutating func include(_ entry: Entry) {
        value.seconds += entry.seconds
        value.completed += entry.completed
        if ids.insert(entry.sessionID).inserted { value.sessions += 1 }
    }
}

extension Model {
    var today: [Entry] {
        guard let day = Calendar.current.dateInterval(of: .day, for: .now) else { return [] }
        return entries.compactMap { $0.portion(in: day) }
    }

    func todayTotals(at date: Date, calendar: Calendar = .current) -> FocusTotals {
        guard let day = calendar.dateInterval(of: .day, for: date) else { return FocusTotals() }
        var summary = SessionTotals()
        for entry in entries {
            if let part = entry.portion(in: day) { summary.include(part) }
        }
        if !live.idle, !entries.contains(where: { $0.id == live.id }),
           let part = live.reportingEntry(at: date)?.portion(in: day) {
            summary.include(part)
        }
        return summary.value
    }
}

struct FocusSeries {
    struct Bucket: Identifiable {
        let id: Int
        let range: DateInterval
        var date: Date { range.start }
        fileprivate var summary = SessionTotals()
        var totals: FocusTotals { summary.value }
        var seconds: Int { totals.seconds }
    }

    private(set) var buckets: [Bucket] = []
    private var summary = SessionTotals()
    var totals: FocusTotals { summary.value }

    init(entries: [Entry], interval: DateInterval, unit: Calendar.Component, calendar: Calendar) {
        var start = interval.start
        while start < interval.end, let end = calendar.dateInterval(of: unit, for: start)?.end, end > start {
            let range = DateInterval(start: start, end: min(end, interval.end))
            buckets.append(Bucket(id: buckets.count, range: range))
            start = end
        }
        for entry in entries where entry.date < interval.end && entry.end >= interval.start {
            include(entry)
        }
    }

    private mutating func include(_ entry: Entry) {
        for i in buckets.indices {
            if let part = entry.portion(in: buckets[i].range) {
                buckets[i].summary.include(part)
                summary.include(part)
            }
        }
    }

    mutating func include(_ live: Session, at date: Date) {
        if let visit = live.reportingEntry(at: date) { include(visit) }
    }
}

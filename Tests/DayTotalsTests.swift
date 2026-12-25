import Foundation
import XCTest
@testable import Toma

final class DayTotalsTests: XCTestCase {
    private var utc: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = .gmt
        return value
    }

    private let midnight = Date(timeIntervalSinceReferenceDate: 0) // 2001-01-01

    func testMonthCoversWholeWeeksWithLocalFirstWeekdayAndLeapDay() throws {
        var calendar = utc
        calendar.firstWeekday = 2
        let leapDay = try XCTUnwrap(calendar.date(from: DateComponents(year: 2024, month: 2, day: 29)))
        let february = TimelineMonth(model: Model(), day: leapDay, calendar: calendar, now: leapDay)
        XCTAssertEqual(february.days.count, 35)
        XCTAssertEqual(february.days.first, leapDay - 31 * 86_400) // Jan 29
        XCTAssertEqual(february.days.last, leapDay + 3 * 86_400) // Mar 3
        XCTAssertEqual(february.days[31], leapDay)

        calendar.firstWeekday = 1
        let sunday = TimelineMonth(model: Model(), day: leapDay, calendar: calendar, now: leapDay)
        XCTAssertEqual(sunday.days.first, leapDay - 32 * 86_400)
        XCTAssertEqual(sunday.days.last, leapDay + 2 * 86_400)
        let march = TimelineMonth(model: Model(), day: leapDay + 86_400, calendar: calendar, now: leapDay)
        XCTAssertEqual(march.days.count, 42)
        XCTAssertTrue(march.days.contains(leapDay))
    }

    func testMonthSplitsOvernightVisitsAcrossNewYearAndKeepsVisibleAdjacentDays() throws {
        var calendar = utc
        calendar.firstWeekday = 1
        var model = Model()
        model.live = Session(phase: .running, name: "Study", origin: midnight - 600)
        let now = midnight + 1_200
        let january = TimelineMonth(model: model, day: now, calendar: calendar, now: now)
        let lastDay = midnight - 86_400
        XCTAssertEqual(january.days.first, lastDay)
        let before = try XCTUnwrap(january.events[lastDay]?.first)
        let after = try XCTUnwrap(january.events[midnight]?.first)
        XCTAssertEqual(before.id, after.id)
        XCTAssertEqual(before.end, midnight)
        XCTAssertEqual(after.date, midnight)
        XCTAssertEqual(before.seconds, 600)
        XCTAssertEqual(after.seconds, 1_200)
        XCTAssertEqual(after.completed, 1)
        XCTAssertTrue(model.entries.isEmpty)
        model.endSession(at: now)
        let december = TimelineMonth(model: model, day: lastDay, calendar: calendar, now: now)
        XCTAssertEqual(december.events, january.events)
    }

    func testMonthKeepsSameSessionVisitsInStartOrderAndCountsLiveOnlyOnce() throws {
        let first = Entry(name: "Draft", date: midnight + 20, spans: [Span(.work, 180)], completed: 0)
        let second = Entry(name: "Draft", date: midnight + 300, spans: [Span(.work, 60)],
                           completed: 0, parentID: first.id)
        var model = Model()
        model.entries = [second, first]
        let start = midnight + 1_000
        model.resumeSession(first.id, at: start)
        let active = model.live
        let ids = [first.id, second.id, active.id]
        func entries(_ now: Date) -> [Entry] {
            TimelineMonth(model: model, day: midnight, calendar: utc, now: now).events[midnight] ?? []
        }
        XCTAssertEqual(entries(start).map(\.id), ids)
        XCTAssertEqual(entries(start + 60).map(\.seconds), [180, 60, 60])
        model.endSession(at: start + 90)
        XCTAssertEqual(entries(start + 120).map(\.id), ids)
        model.live = active // A stale active snapshot must not override a saved visit.
        XCTAssertEqual(entries(start + 150).map(\.seconds), [180, 60, 90])
    }

    func testTimeAndTomatoesCrossYearButFeedbackIdentityIsShared() throws {
        let parent = UUID()
        var timer = Session(phase: .running, name: "Docs", origin: midnight - 600, parentID: parent)
        let entry = try XCTUnwrap(timer.finish(at: midnight + 1200))
        let first = try XCTUnwrap(entry.portion(on: midnight - 1, calendar: utc))
        let second = try XCTUnwrap(entry.portion(on: midnight, calendar: utc))
        XCTAssertEqual(first.id, entry.id)
        XCTAssertEqual(second.id, entry.id)
        XCTAssertEqual(second.sessionID, parent)
        XCTAssertEqual(first.end, midnight)
        XCTAssertEqual(second.date, midnight)
        XCTAssertEqual(first.totals, FocusTotals(seconds: 600, completed: 0, sessions: 1))
        XCTAssertEqual(second.totals, FocusTotals(seconds: 1200, completed: 1, sessions: 1))
        let year = try XCTUnwrap(utc.dateInterval(of: .year, for: midnight))
        let series = FocusSeries(entries: [entry], interval: year, unit: .month, calendar: utc)
        XCTAssertEqual(series.buckets.count, 12)
        XCTAssertEqual(series.buckets.first?.totals, second.totals)
        XCTAssertEqual(series.totals, second.totals)
    }

    func testExactMidnightThresholdIsCreditedOnlyOnTheNewDay() throws {
        var timer = Session(phase: .running, name: "读书", origin: midnight - 3000)
        let entry = try XCTUnwrap(timer.finish(at: midnight))
        let first = try XCTUnwrap(entry.portion(on: midnight - 1, calendar: utc))
        let second = try XCTUnwrap(entry.portion(on: midnight, calendar: utc))
        XCTAssertEqual(first.totals, FocusTotals(seconds: 3000, completed: 1, sessions: 1))
        XCTAssertEqual(second.totals, FocusTotals(seconds: 0, completed: 1, sessions: 1))
        XCTAssertNil(entry.portion(on: midnight + 86400, calendar: utc))
    }

    func testMidnightPauseOvertimeAndRestKeepRoundAccounting() throws {
        var timer = Session(phase: .running, name: "阅读", origin: midnight - 1000)
        timer.pauseOrResume(at: midnight - 100)
        timer.pauseOrResume(at: midnight + 90)
        timer.target = 30
        timer.takeBreak(at: midnight + 2190)
        timer.start(at: midnight + 2490)
        let entry = try XCTUnwrap(timer.finish(at: midnight + 3990))
        let first = try XCTUnwrap(entry.portion(on: midnight - 1, calendar: utc))
        let second = try XCTUnwrap(entry.portion(on: midnight, calendar: utc))
        XCTAssertEqual(first.spans.map(\.seconds), [900, 100])
        XCTAssertEqual(second.spans.map(\.seconds), [90, 2100, 300, 1500])
        XCTAssertEqual(first.totals, FocusTotals(seconds: 900, completed: 0, sessions: 1))
        // The two 25-minute units are reached after midnight across a pause.
        // The final 25 minutes are in a different, 30-minute round.
        XCTAssertEqual(second.totals, FocusTotals(seconds: 3600, completed: 2, sessions: 1))
    }

    func testFractionsAndLegacyCountsAreNeverDroppedOrDuplicated() throws {
        let old = Entry(name: "旧记录", date: midnight - 600.75,
                        spans: [Span(.work, 1501.5)], completed: 1)
        let first = try XCTUnwrap(old.portion(on: midnight - 1, calendar: utc))
        let second = try XCTUnwrap(old.portion(on: midnight, calendar: utc))
        XCTAssertEqual(first.seconds, 600)
        XCTAssertEqual(second.seconds, 901)
        XCTAssertEqual(first.completed, 1)
        XCTAssertEqual(second.completed, 0)
        XCTAssertEqual(first.seconds + second.seconds, old.seconds)
    }

    func testResumingAndIdenticalNamesCountDistinctSessionsAcrossBuckets() {
        let a = Entry(name: "阅读", date: midnight - 900, spans: [Span(.work, 600)], completed: 0)
        let b = Entry(name: "阅读", date: midnight + 100, spans: [Span(.work, 600)], completed: 0,
                      parentID: a.id)
        let c = Entry(name: "阅读", date: midnight + 900, spans: [Span(.work, 600)], completed: 0)
        var model = Model()
        model.entries = [c, b, a]
        model.live = Session(phase: .running, name: "阅读", origin: midnight + 2000, parentID: a.id)
        let range = DateInterval(start: midnight - 86400, end: midnight + 86400)
        var series = FocusSeries(entries: model.entries, interval: range, unit: .day, calendar: utc)
        series.include(model.live, at: midnight + 3500)
        XCTAssertEqual(series.buckets.map { $0.totals.sessions }, [1, 2])
        XCTAssertEqual(series.totals, FocusTotals(seconds: 3300, completed: 1, sessions: 2))
        let today = FocusTotals(seconds: 2700, completed: 1, sessions: 2)
        XCTAssertEqual(model.todayTotals(at: midnight + 3500, calendar: utc), today)
        XCTAssertEqual(series.buckets.last?.totals, today)
    }

    func testLiveOvernightTotalsCanBeRolledBackByDiscard() {
        var model = Model()
        model.draft = "写作"
        model.startSession(at: midnight - 600)
        var series = FocusSeries(entries: [], interval: DateInterval(start: midnight - 86400, end: midnight + 86400),
                                 unit: .day, calendar: utc)
        series.include(model.live, at: midnight + 1200)
        XCTAssertEqual(series.buckets.map(\.seconds), [600, 1200])
        XCTAssertEqual(series.buckets.map { $0.totals.completed }, [0, 1])
        XCTAssertEqual(series.totals, FocusTotals(seconds: 1800, completed: 1, sessions: 1))
        model.live.discard(at: midnight + 1200)
        XCTAssertEqual(model.todayTotals(at: midnight + 1300, calendar: utc), FocusTotals())
    }

    func testDaylightSavingBoundariesUseElapsedTimeOnBothClockChanges() throws {
        var local = utc
        local.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        for (month, day, hours) in [(3, 8, 23), (11, 1, 25)] {
            let start = try XCTUnwrap(local.date(from: DateComponents(year: 2026, month: month, day: day)))
            let seconds = hours * 3600
            let full = Entry(name: "长专注", date: start - 1800,
                             spans: [Span(.work, Double(seconds + 3600), round: 1, goal: 3600)], completed: hours + 1)
            let portion = try XCTUnwrap(full.portion(on: start, calendar: local))
            XCTAssertEqual(portion.totals, FocusTotals(seconds: seconds, completed: hours, sessions: 1))
            let period = try XCTUnwrap(local.dateInterval(of: .month, for: start))
            let series = FocusSeries(entries: [full], interval: period, unit: .day, calendar: local)
            XCTAssertEqual(series.buckets[day - 1].totals, portion.totals)
        }
    }
}

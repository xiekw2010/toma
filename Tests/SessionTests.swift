import Foundation
import XCTest
@testable import Toma

final class SessionTests: XCTestCase {
    private let zero = Date(timeIntervalSince1970: 1_800_000_000)

    private func at(_ seconds: TimeInterval) -> Date {
        zero.addingTimeInterval(seconds)
    }

    func testTimelineUsesNumericDaysAndZeroPaddedLocalTimes() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "zh_CN")
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let date = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2026, month: 12, day: 21, hour: 7, minute: 7, second: 22)))
        let week = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: date) }
        XCTAssertEqual(week.map { TimelineFormat.day($0, in: calendar) }, ["21","22","23","24","25","26","27"])
        let entry = Entry(name: "看 app", date: date, spans: [Span(.work, 4718)], completed: 1)
        XCTAssertEqual(TimelineFormat.clock(date, in: calendar), "07:07")
        XCTAssertEqual(TimelineFormat.clock(date, in: calendar, seconds: true), "07:07:22")
        XCTAssertEqual(TimelineFormat.endLabel(for: entry, in: calendar), "08:26")
        XCTAssertEqual(duration(entry.seconds), "1 小时 18 分 38 秒")
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        XCTAssertEqual(TimelineFormat.clock(date, in: calendar), "23:07")
    }

    func testTimelinePreservesSecondsAndMarksMidnight() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US")
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let date = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2026, month: 12, day: 31, hour: 23, minute: 59, second: 57)))
        let entry = Entry(name: "跨年", date: date, spans: [Span(.work, 8)], completed: 0)
        XCTAssertEqual(TimelineFormat.clock(date, in: calendar, seconds: true), "23:59:57")
        XCTAssertEqual(TimelineFormat.endLabel(for: entry, in: calendar), "次日 00:00:05")
        XCTAssertEqual(TimelineFormat.day(entry.end, in: calendar), "1")
        let long = Entry(name: "跨日", date: date, spans: [Span(.work, 305)], completed: 0)
        XCTAssertEqual(TimelineFormat.endLabel(for: long, in: calendar), "次日 00:05")
    }

    private func running(target: Int = 25) -> Session {
        Session(phase: .running, name: "  家庭学习  ", origin: zero, anchor: zero, target: target)
    }

    func testIdleIsStableAndRequiresAName() {
        var session = Session()
        session.start(at: zero)
        session.pauseOrResume(at: zero)
        session.discard(at: zero)
        session.takeBreak(at: zero)
        XCTAssertNil(session.finish(at: zero))
        XCTAssertEqual(session, Session(target: 25))
        XCTAssertEqual(session.timer(zero), "25:00")
        XCTAssertNil(session.deadline)
        XCTAssertEqual(Session(phase: .running, name: "  \n  ", origin: zero), session)
        XCTAssertEqual(running().name, "家庭学习")
        XCTAssertNotEqual(running().id, running().id)
    }

    func testPauseResumesTheCurrentRoundAndShiftsDeadline() throws {
        var session = running()
        let id = session.id
        XCTAssertEqual(session.deadline, at(1500))
        session.pauseOrResume(at: at(600))
        XCTAssertNil(session.deadline)
        XCTAssertEqual(session.timer(at(760)), "15:00")
        session.pauseOrResume(at: at(780))
        XCTAssertEqual(session.deadline, at(1680))
        XCTAssertEqual(session.round, 1)
        session.takeBreak(at: at(1680))
        XCTAssertEqual(session.completed, 1)
        XCTAssertEqual(session.deadline, at(1980))
        session.start(at: at(1980))
        XCTAssertEqual(session.id, id)
        XCTAssertEqual(session.round, 2)
        let entry = try XCTUnwrap(session.finish(at: at(3480)))
        XCTAssertEqual(entry.id, id)
        XCTAssertEqual(entry.seconds, 3000)
        XCTAssertEqual(entry.completed, 2)
        XCTAssertEqual(entry.date, zero)
        XCTAssertEqual(entry.end, at(3480))
        XCTAssertEqual(entry.spans.map(\.kind), [.work, .pause, .work, .rest, .work])
        XCTAssertEqual(entry.spans.map(\.seconds), [600, 180, 900, 300, 1500])
        XCTAssertEqual(entry.spans.compactMap(\.round), [1, 1, 1, 1, 2])
        XCTAssertEqual(entry.spans.compactMap(\.goal), [1500, 1500, 1500, 300, 1500])
        XCTAssertTrue(session.idle)
        XCTAssertNil(session.finish(at: at(3481)))
    }

    func testOvertimeStaysInOneRoundAndBreakWaitsForManualResume() throws {
        var session = running()
        XCTAssertEqual(session.timer(at(1499.99)), "00:01")
        XCTAssertEqual(session.timer(at(1500)), "+00:00")
        XCTAssertEqual(session.timer(at(1928)), "+07:08")
        XCTAssertEqual(session.phase, .running)
        session.takeBreak(at: at(1928))
        XCTAssertEqual(session.timer(at(3128)), "+15:00")
        XCTAssertTrue(session.resting)
        XCTAssertEqual(session.round, 1)
        session.start(at: at(3128))
        XCTAssertEqual(session.timer(at(3128)), "25:00")
        XCTAssertEqual(session.round, 2)
        let entry = try XCTUnwrap(session.finish(at: at(3188)))
        XCTAssertEqual(entry.spans.sum(.rest), 1200)
        XCTAssertEqual(entry.completed, 1)
        XCTAssertEqual(entry.seconds, 1928 + 60)
    }

    func testLongBreakOnlyAfterEveryFourthCompletedRound() throws {
        var session = running(target: 1)
        var date = zero
        for number in 1...8 {
            date.addTimeInterval(60)
            session.takeBreak(at: date)
            let minutes = number.isMultiple(of: 4) ? 15 : 5
            XCTAssertEqual(session.completed, number)
            XCTAssertEqual(session.restMinutes, minutes)
            XCTAssertEqual(session.deadline, date.addingTimeInterval(Double(minutes * 60)))
            date.addTimeInterval(Double(minutes * 60))
            session.start(at: date)
        }
        date.addTimeInterval(59)
        session.takeBreak(at: date)
        XCTAssertEqual(session.completed, 8)
        XCTAssertEqual(session.restMinutes, 5)
        let entry = try XCTUnwrap(session.finish(at: date.addingTimeInterval(900)))
        XCTAssertEqual(entry.seconds, 539)
        XCTAssertEqual(entry.spans.sum(.rest), 4500)
        XCTAssertEqual(entry.spans.sum(), entry.end.timeIntervalSince(zero))
    }

    func testFinishWhilePausedIncludesOnlyActiveIntervals() throws {
        var session = running()
        session.pauseOrResume(at: at(5.75))
        session.pauseOrResume(at: at(35.75))
        session.pauseOrResume(at: at(40.25))
        let entry = try XCTUnwrap(session.finish(at: at(2040.25)))
        XCTAssertEqual(entry.spans.sum(.work), 10.25)
        XCTAssertEqual(entry.spans.sum(.pause), 2030)
        XCTAssertEqual(entry.seconds, 10)
        XCTAssertEqual(entry.completed, 0)
        XCTAssertEqual(entry.spans.sum(), entry.end.timeIntervalSince(zero))
    }

    func testDiscardOnlyClearsThisRoundAndCanRetry() throws {
        var session = running()
        let id = session.id
        session.takeBreak(at: at(1500))
        session.start(at: at(1800))
        session.pauseOrResume(at: at(2100))
        session.discard(at: at(2130))
        XCTAssertEqual(session.phase, .retry)
        XCTAssertNil(session.deadline)
        XCTAssertEqual(session.elapsed(at(2400)), 0)
        XCTAssertEqual(session.completed, 1)
        session.start(at: at(2400))
        XCTAssertEqual(session.id, id)
        XCTAssertEqual(session.round, 2)
        let entry = try XCTUnwrap(session.finish(at: at(3900)))
        XCTAssertEqual(entry.completed, 2)
        XCTAssertEqual(entry.seconds, 3000)
        XCTAssertEqual(entry.spans.sum(.discarded), 330)
        XCTAssertEqual(entry.spans.sum(.pause), 270)
        XCTAssertEqual(entry.spans.sum(), 3900)
    }

    func testFinishAfterDiscardKeepsPriorWorkButOmitsEmptySessions() throws {
        var session = running()
        session.discard(at: at(300))
        XCTAssertFalse(session.idle)
        XCTAssertNil(session.finish(at: at(900)))
        XCTAssertTrue(session.idle)
        session = running()
        session.takeBreak(at: at(1500))
        session.start(at: at(1800))
        session.discard(at: at(3400))
        let entry = try XCTUnwrap(session.finish(at: at(3600)))
        XCTAssertEqual(entry.seconds, 1500)
        XCTAssertEqual(entry.completed, 1)
        XCTAssertEqual(entry.spans.sum(), 3600)
    }

    func testChangingTargetKeepsRealWorkAndUpdatesDeadline() throws {
        var session = running()
        session.pauseOrResume(at: at(1200))
        session.target -= 5
        XCTAssertEqual(session.timer(at(1220)), "+00:00")
        session.pauseOrResume(at: at(1250))
        session.target += 5
        XCTAssertEqual(session.deadline, at(1550))
        let entry = try XCTUnwrap(session.finish(at: at(1450)))
        XCTAssertEqual(entry.seconds, 1400)
        XCTAssertEqual(entry.completed, 0)
        session.target = -5
        XCTAssertEqual(session.target, 1)
        session.target = 240
        XCTAssertEqual(session.target, 180)
    }

    func testCodableRestoresIdentitiesAndElapsedTimeWithoutBackgroundTicks() throws {
        var session = running()
        session.takeBreak(at: at(1500))
        session.start(at: at(2200))
        session.pauseOrResume(at: at(2230))
        session.pauseOrResume(at: at(2290))
        let data = try JSONEncoder().encode(session)
        var restored = try JSONDecoder().decode(Session.self, from: data)
        XCTAssertEqual(restored, session)
        XCTAssertEqual(restored.timer(at(3760)), "+00:00")
        let entry = try XCTUnwrap(restored.finish(at: at(3760)))
        XCTAssertEqual(entry.id, session.id)
        XCTAssertEqual(entry.seconds, 3000)
        let encoded = try JSONEncoder().encode(entry)
        XCTAssertEqual(try JSONDecoder().decode(Entry.self, from: encoded), entry)
    }

    func testEarlierTimestampDoesNotDoubleCountElapsedTime() throws {
        var session = running()
        session.pauseOrResume(at: at(120))
        session.pauseOrResume(at: at(90))
        let entry = try XCTUnwrap(session.finish(at: at(200)))
        XCTAssertEqual(entry.seconds, 200)
        XCTAssertEqual(entry.spans.sum(), 200)
    }

    func testClockAndSummaryFormatting() {
        XCTAssertEqual(clockString(0), "00:00")
        XCTAssertEqual(clockString(3600), "01:00:00")
        XCTAssertEqual(clockString(3661.5), "01:01:01")
        XCTAssertEqual(duration(0), "0 秒")
        XCTAssertEqual(duration(3000), "50 分")
        XCTAssertEqual(duration(3661), "1 小时 1 分 1 秒")
    }
}

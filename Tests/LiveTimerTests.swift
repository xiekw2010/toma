#if os(iOS)
import Foundation
import XCTest
@testable import Toma

final class LiveTimerTests: XCTestCase {
    private typealias State = TimerAttributes.ContentState
    private let zero = Date(timeIntervalSince1970: 1_800_000_000)

    private func at(_ seconds: TimeInterval) -> Date {
        zero.addingTimeInterval(seconds)
    }

    private func running() -> Session {
        Session(phase: .running, name: "PrivateSessionTitle", origin: zero)
    }

    func testActivityPayloadRoundTripsWithoutSessionName() throws {
        let session = running()
        let state = State(session: session)
        XCTAssertEqual(state.phase, .running)
        XCTAssertEqual(state.round, 1)
        XCTAssertEqual(state.goal, 1500)
        XCTAssertEqual(state.deadline, at(1500))
        XCTAssertNil(state.frozenTime)

        let attributes = try JSONEncoder().encode(TimerAttributes(sessionID: session.id))
        let content = try JSONEncoder().encode(state)
        XCTAssertEqual(try JSONDecoder().decode(TimerAttributes.self, from: attributes).sessionID, session.id)
        XCTAssertEqual(try JSONDecoder().decode(State.self, from: content), state)
        for data in [attributes, content] {
            XCTAssertFalse(String(decoding: data, as: UTF8.self).contains(session.name))
        }
    }

    func testPausedTargetChangesRecalculateFrozenTimeAndResumeExcludesPause() {
        var session = running()
        session.pauseOrResume(at: at(1201.5))
        let paused = State(session: session)
        XCTAssertEqual(paused.phase, .paused)
        XCTAssertNil(paused.deadline)
        XCTAssertEqual(paused.frozenTime, "04:59")
        session.target -= 5
        XCTAssertEqual(State(session: session).frozenTime, "+00:01")
        session.target += 5
        XCTAssertEqual(State(session: session).frozenTime, "04:59")
        session.pauseOrResume(at: at(1381.5))
        let resumed = State(session: session)
        XCTAssertEqual(resumed.deadline, at(1680))
        XCTAssertNil(resumed.frozenTime)
    }

    func testPausingInOvertimePreservesElapsedOverrun() {
        var session = running()
        session.pauseOrResume(at: at(1928))
        XCTAssertEqual(State(session: session).frozenTime, "+07:08")
        session.pauseOrResume(at: at(1988))
        XCTAssertEqual(State(session: session).deadline, at(1560))
    }

    func testGoalBoundaryDoesNotChangeTheSessionPhase() {
        var session = running()
        XCTAssertFalse(State(session: session, now: at(1499.9)).reachedGoal)
        XCTAssertTrue(State(session: session, now: at(1500)).reachedGoal)
        session.takeBreak(at: at(1600))
        XCTAssertFalse(State(session: session, now: at(1899)).reachedGoal)
        let overtime = State(session: session, now: at(1901))
        XCTAssertEqual(overtime.phase, .resting)
        XCTAssertTrue(overtime.reachedGoal)
    }

    func testBreakHasItsOwnDeadlineUntilManualContinue() {
        var session = running()
        session.takeBreak(at: at(1500))
        let rest = State(session: session)
        XCTAssertEqual(rest.phase, .resting)
        XCTAssertEqual(rest.round, 1)
        XCTAssertEqual(rest.goal, 300)
        XCTAssertEqual(rest.deadline, at(1800))
        XCTAssertNil(rest.frozenTime)
        session.start(at: at(2700))
        let next = State(session: session)
        XCTAssertEqual(next.phase, .running)
        XCTAssertEqual(next.round, 2)
        XCTAssertEqual(next.deadline, at(4200))
    }

    func testDiscardClearsClockUntilRetryOfSameRound() {
        var session = running()
        session.discard(at: at(300))
        let retry = State(session: session)
        XCTAssertEqual(retry.phase, .retry)
        XCTAssertNil(retry.deadline)
        XCTAssertNil(retry.frozenTime)
        session.start(at: at(400))
        let restarted = State(session: session)
        XCTAssertEqual(restarted.round, retry.round)
        XCTAssertEqual(restarted.phase, .running)
        XCTAssertEqual(restarted.deadline, at(1900))
    }
}
#endif

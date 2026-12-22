#if os(iOS)
import XCTest
@testable import Toma

final class WatchCommandsTests: XCTestCase {
    private let origin = Date(timeIntervalSince1970: 1_800_000_000)

    private func freshDisk() -> DiskStore {
        DiskStore(url: URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".plist"))
    }

    @MainActor
    private func send(_ action: WatchAction, to commands: WatchCommands, after seconds: TimeInterval) -> WatchReply {
        let request = WatchRequest(action: action, revision: commands.snapshot().revision)
        return commands.respond(to: request, at: origin.addingTimeInterval(seconds))
    }

    func testProtocolIsBoundedAndClockMatchesPhoneAcrossPauseOvertimeAndRest() throws {
        let revision = UUID()
        var session = Session(phase: .running, name: String(repeating: "读", count: 100), origin: origin, target: 50)
        for i in 1...200 {
            session.pauseOrResume(at: origin.addingTimeInterval(Double(i) + 0.25))
        }
        session.target = 55
        func checkClock() throws {
            let state = WatchSnapshot(session: session, minutes: 50, reminderEnabled: false,
                                      revision: revision, timestamp: origin)
            let data = try PropertyListEncoder().encode(WatchReply(snapshot: state, error: nil))
            XCTAssertLessThan(data.count, 2048)
            let received = try PropertyListDecoder().decode(WatchReply.self, from: data).snapshot
            XCTAssertEqual(received, state)
            XCTAssertEqual(received.name.count, 60)
            XCTAssertEqual(received.deadline, session.deadline)
            for offset in [-1.0, 0, 1.99, 60, 3300, 6600] {
                let date = session.anchor.addingTimeInterval(offset)
                XCTAssertEqual(received.elapsed(at: date), session.elapsed(date))
                XCTAssertEqual(received.timer(at: date), session.timer(date))
                XCTAssertEqual(received.tomatoes(at: date), session.roundProgress(at: date).total)
            }
        }
        try checkClock()
        session.pauseOrResume(at: origin.addingTimeInterval(6100))
        try checkClock()
        session.takeBreak(at: origin.addingTimeInterval(7300))
        try checkClock()
        XCTAssertEqual(session.completed, 2)
    }

    @MainActor
    func testNamesAndReadOnlyRefresh() throws {
        let store = Store(disk: freshDisk())
        let commands = WatchCommands(store: store)
        let refresh = commands.respond(to: WatchRequest(action: .refresh, revision: nil))
        XCTAssertNil(refresh.error)
        XCTAssertEqual(refresh.snapshot.timer(at: origin), "25:00")
        let oversized = "e" + String(repeating: "\u{301}", count: 1024)
        for name in [" \n", String(repeating: "字", count: 61), oversized] {
            XCTAssertNotNil(send(.start(name), to: commands, after: 0).error)
            XCTAssertTrue(store.model.live.idle)
        }
        let giant = Session(phase: .running, name: oversized, origin: origin)
        let state = WatchSnapshot(session: giant, minutes: 25, reminderEnabled: true,
                                  revision: UUID(), timestamp: origin)
        XCTAssertLessThanOrEqual(state.name.utf8.count, WatchSnapshot.titleByteLimit)
        let start = WatchRequest(action: .start("  读书  "), revision: refresh.snapshot.revision)
        for action in [start.action, .pause, .resume, .takeBreak, .proceed, .finish, .refresh] {
            let request = WatchRequest(action: action, revision: start.revision)
            let data = try PropertyListEncoder().encode(request)
            let decoded = try PropertyListDecoder().decode(WatchRequest.self, from: data)
            XCTAssertEqual(decoded.action, request.action)
            XCTAssertEqual(decoded.revision, request.revision)
        }
        XCTAssertEqual(commands.respond(to: start, at: origin).snapshot.name, "读书")
        XCTAssertNotNil(commands.respond(to: start).error)
    }

    @MainActor
    func testStaleCommandsCannotToggleOrFinishAnotherSession() {
        let disk = freshDisk()
        let store = Store(disk: disk)
        let commands = WatchCommands(store: store)
        XCTAssertNotNil(commands.respond(to: WatchRequest(action: .start("阅读"), revision: nil)).error)
        let running = send(.start("阅读"), to: commands, after: 0).snapshot
        var edit = store.model
        edit.appearance = .dark
        store.replace(edit)
        XCTAssertEqual(commands.snapshot().revision, running.revision)
        XCTAssertNotNil(send(.resume, to: commands, after: 1).error)
        let pause = WatchRequest(action: .pause, revision: running.revision)
        XCTAssertNil(commands.respond(to: pause, at: origin.addingTimeInterval(2)).error)
        XCTAssertNotNil(commands.respond(to: pause).error)
        XCTAssertEqual(store.model.live.phase, .paused)
        let oldFinish = WatchRequest(action: .finish, revision: commands.snapshot().revision)
        _ = store.finishSession(store.model.live.id, at: origin.addingTimeInterval(3))
        _ = send(.start("第二次阅读"), to: commands, after: 4)
        let rejection = commands.respond(to: oldFinish)
        XCTAssertNotNil(rejection.error)
        XCTAssertEqual(rejection.snapshot.name, "第二次阅读")
        XCTAssertEqual(store.model.entries.count, 1)
        let restarted = Store(disk: disk)
        let preRestart = WatchRequest(action: .finish, revision: rejection.snapshot.revision)
        XCTAssertNotNil(WatchCommands(store: restarted).respond(to: preRestart).error)
        XCTAssertEqual(restarted.model.live, store.model.live)
    }

    @MainActor
    func testManualContinueAndFinishPersistExactlyOneRecord() throws {
        let disk = freshDisk()
        let store = Store(disk: disk)
        let commands = WatchCommands(store: store)
        XCTAssertNil(send(.start("写作"), to: commands, after: 0).error)
        let id = store.model.live.id
        XCTAssertNil(send(.pause, to: commands, after: 600).error)
        XCTAssertNil(send(.resume, to: commands, after: 780).error)
        let rest = send(.takeBreak, to: commands, after: 1680).snapshot
        XCTAssertEqual(rest.phase, .resting)
        XCTAssertEqual(rest.timer(at: origin.addingTimeInterval(2280)), "+05:00")
        XCTAssertEqual(rest.tomatoes(at: origin.addingTimeInterval(2280)), 1)
        XCTAssertEqual(send(.proceed, to: commands, after: 2280).snapshot.round, 2)
        let finish = WatchRequest(action: .finish, revision: commands.snapshot().revision)
        XCTAssertNil(commands.respond(to: finish, at: origin.addingTimeInterval(5280)).error)
        XCTAssertNotNil(commands.respond(to: finish).error)
        let model = Store(disk: disk).model
        XCTAssertTrue(model.live.idle)
        XCTAssertEqual(model.entries.map(\.id), [id])
        let entry = try XCTUnwrap(model.entries.first)
        XCTAssertEqual(entry.seconds, 4500)
        XCTAssertEqual(entry.completed, 3)
        XCTAssertEqual(model.feedback[id]?.mood, .neutral)
    }

    @MainActor
    func testPhoneDiscardInvalidatesWatchAndRetryPreservesSession() {
        let store = Store(disk: freshDisk())
        let commands = WatchCommands(store: store)
        let started = send(.start("学习"), to: commands, after: 0).snapshot
        var local = store.model
        let id = local.live.id
        local.live.discard(at: origin.addingTimeInterval(60))
        store.replace(local, now: origin.addingTimeInterval(60))
        let stale = commands.respond(to: WatchRequest(action: .finish, revision: started.revision))
        XCTAssertNotNil(stale.error)
        XCTAssertEqual(stale.snapshot.phase, .retry)
        XCTAssertEqual(send(.proceed, to: commands, after: 90).snapshot.round, 1)
        XCTAssertEqual(store.model.live.id, id)
        let rest = send(.takeBreak, to: commands, after: 6090).snapshot
        XCTAssertEqual(rest.phase, .resting)
        XCTAssertEqual(rest.goal, 900)
        XCTAssertEqual(rest.tomatoes(at: origin.addingTimeInterval(9000)), 4)
    }
}
#endif

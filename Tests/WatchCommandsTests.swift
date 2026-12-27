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
        for action in [start.action, .pause, .resume, .takeBreak, .proceed, .finish, .refresh,
                       .continueSession(UUID()), .more(after: UUID())] {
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
    func testQuickContinueByIDRestoresOriginalDurationAndProtectsActiveVisit() throws {
        let store = Store(disk: freshDisk())
        let commands = WatchCommands(store: store)
        var setup = store.model
        setup.adjust(25)
        store.replace(setup)
        XCTAssertNil(send(.start("家庭学习"), to: commands, after: 0).error)
        let first = store.model.live.id
        var extended = store.model
        extended.adjust(5)
        store.replace(extended)
        XCTAssertNil(send(.finish, to: commands, after: 3000).error)
        var changed = store.model
        changed.adjust(-25)
        store.replace(changed)
        XCTAssertNil(send(.start("家庭学习"), to: commands, after: 4000).error)
        let other = store.model.live.id
        XCTAssertNil(send(.finish, to: commands, after: 5500).error)
        let stale = WatchRequest(action: .continueSession(first), revision: commands.snapshot().revision)
        store.setPinned(first, true)
        XCTAssertNotNil(commands.respond(to: stale).error)
        let rows = try XCTUnwrap(commands.snapshot().shortcuts)
        XCTAssertEqual(rows.map(\.id), [first, other])
        XCTAssertEqual(rows.map(\.pinned), [true, false])
        XCTAssertEqual(rows.map(\.lastUsed), [origin.addingTimeInterval(3000), origin.addingTimeInterval(5500)])
        let request = WatchRequest(action: .continueSession(first), revision: commands.snapshot().revision)
        let reply = commands.respond(to: request, at: origin.addingTimeInterval(7000))
        XCTAssertNil(reply.error)
        XCTAssertNil(reply.snapshot.shortcuts)
        XCTAssertEqual(reply.snapshot.goal, 3000)
        XCTAssertEqual(reply.snapshot.round, 2)
        XCTAssertEqual(store.model.live.sessionID, first)
        XCTAssertNotEqual(store.model.live.id, first)
        XCTAssertNotNil(commands.respond(to: request).error)
        XCTAssertNotNil(send(.continueSession(other), to: commands, after: 7001).error)
        XCTAssertNil(send(.finish, to: commands, after: 10000).error)
        XCTAssertEqual(store.model.entries.filter { $0.sessionID == first }.count, 2)
        XCTAssertEqual(store.model.entries.filter { $0.sessionID == other }.count, 1)
        store.setArchived(first, true)
        XCTAssertEqual(commands.snapshot().shortcuts?.map(\.id), [other])
        XCTAssertNil(commands.snapshot().shortcuts?.first?.lastUsed)
        XCTAssertNotNil(send(.continueSession(first), to: commands, after: 11000).error)
        XCTAssertTrue(store.model.live.idle)
    }

    @MainActor
    func testWatchShortcutUsesEditedDurationWithoutChangingHistoryOrNewSessions() throws {
        let store = Store(disk: freshDisk())
        let commands = WatchCommands(store: store)
        XCTAssertNil(send(.start("阅读"), to: commands, after: 0).error)
        XCTAssertNil(send(.finish, to: commands, after: 1500).error)
        let original = try XCTUnwrap(store.model.entries.first)

        store.setFocusMinutes(40, for: original.sessionID)
        let resumed = send(.continueSession(original.sessionID), to: commands, after: 1800)
        XCTAssertNil(resumed.error)
        XCTAssertEqual(resumed.snapshot.goal, 2400)
        XCTAssertEqual(resumed.snapshot.tomatoes(at: origin.addingTimeInterval(4199)), 0)
        XCTAssertEqual(resumed.snapshot.tomatoes(at: origin.addingTimeInterval(4200)), 1)
        XCTAssertNil(send(.finish, to: commands, after: 4200).error)
        XCTAssertEqual(store.model.entries.last, original)

        let fresh = send(.start("阅读"), to: commands, after: 4500)
        XCTAssertNil(fresh.error)
        XCTAssertEqual(fresh.snapshot.goal, 1500)
    }

    @MainActor
    func testWatchAppliesPhoneDurationChangeAfterBreakAndKeepsCurrentReminder() throws {
        let store = Store(disk: freshDisk())
        let commands = WatchCommands(store: store)
        XCTAssertNil(send(.start("写作"), to: commands, after: 0).error)
        var edit = store.model
        edit.adjust(5)
        store.replace(edit)
        store.setFocusMinutes(15, for: edit.live.sessionID)

        let running = commands.snapshot()
        XCTAssertEqual(running.deadline, origin.addingTimeInterval(1800))
        XCTAssertEqual(running.tomatoes(at: origin.addingTimeInterval(1499)), 0)
        XCTAssertEqual(running.tomatoes(at: origin.addingTimeInterval(1500)), 1)
        XCTAssertNil(send(.takeBreak, to: commands, after: 1800).error)
        let next = send(.proceed, to: commands, after: 2100)
        XCTAssertNil(next.error)
        XCTAssertEqual(next.snapshot.goal, 900)
        XCTAssertEqual(next.snapshot.tomatoes(at: origin.addingTimeInterval(3000)), 2)
        XCTAssertNil(send(.finish, to: commands, after: 3000).error)
        let entry = try XCTUnwrap(store.model.entries.first)
        XCTAssertEqual(entry.spans.filter { $0.kind == .work }.compactMap(\.goal), [1500, 900])
        XCTAssertEqual(entry.completed, 2)
    }

    @MainActor
    func testShortcutPagesStayBoundedAndNeverContainNotes() throws {
        let store = Store(disk: freshDisk())
        let commands = WatchCommands(store: store)
        var ids: [UUID] = []
        let title = String(repeating: "👨‍👩‍👧‍👦", count: 24)
        for n in 0..<17 {
            let date = Double(n * 100)
            XCTAssertNil(send(.start("\(n) \(title)"), to: commands, after: date).error)
            let id = store.model.live.id
            ids.append(id)
            XCTAssertNil(send(.finish, to: commands, after: date + 25).error)
            if n < 7 { store.setPinned(id, true) }
        }
        let current = commands.snapshot()
        store.editFeedback(for: ids[0]) { $0.note = "only on phone" }
        XCTAssertEqual(commands.snapshot().revision, current.revision)
        let rows = try XCTUnwrap(current.shortcuts)
        XCTAssertEqual(rows.map(\.id), [6, 5, 4, 3, 2, 16, 15, 14, 13, 12].map { ids[$0] })
        XCTAssertTrue(rows.allSatisfy { $0.hasMore && $0.name.utf8.count <= 256 })
        let morePins = send(.more(after: ids[2]), to: commands, after: 1700)
        XCTAssertEqual(morePins.additional?.map(\.id), [ids[1], ids[0]])
        XCTAssertEqual(morePins.additional?.last?.hasMore, false)
        let moreRecent = send(.more(after: ids[12]), to: commands, after: 1700)
        XCTAssertEqual(moreRecent.additional?.map(\.id), [11, 10, 9, 8, 7].map { ids[$0] })
        let payload = try PropertyListEncoder().encode(moreRecent)
        XCTAssertLessThan(payload.count, 16_384)
        XCTAssertNil(payload.range(of: Data("only on phone".utf8)))
        let decoded = try PropertyListDecoder().decode(WatchReply.self, from: payload)
        XCTAssertEqual(decoded.additional, moreRecent.additional)
        XCTAssertNotNil(send(.more(after: ids[7]), to: commands, after: 1700).error)
        let request = WatchRequest(action: .more(after: ids[12]), revision: current.revision)
        store.setArchived(ids[8], true)
        XCTAssertNotNil(commands.respond(to: request).error)
        XCTAssertNil(send(.continueSession(ids[9]), to: commands, after: 1800).error)
        XCTAssertEqual(store.model.live.sessionID, ids[9])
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

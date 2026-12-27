import Foundation
import XCTest
@testable import Toma

final class LibraryTests: XCTestCase {
    private let origin = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ t: TimeInterval) -> Date { origin.addingTimeInterval(t) }
    private func disk() -> DiskStore {
        DiskStore(url: FileManager.default.temporaryDirectory.appendingPathComponent("lib-\(UUID()).plist"))
    }
    @MainActor @discardableResult
    private func record(_ store: Store, _ title: String, _ offset: Double, _ seconds: Double, minutes: Int = 25) -> UUID {
        var edit = store.model
        edit.draft = title
        edit.minutes = minutes
        edit.startSession(at: at(offset))
        store.replace(edit, now: at(offset))
        _ = store.finishSession(edit.live.id, at: at(offset + seconds))
        return edit.live.id
    }
}

extension LibraryTests {
    @MainActor
    func testDetailIncludesTodaysResumedVisitWithoutDuplicatingItOnFinish() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let first = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 10)))
        let today = first + 2 * 86_400
        var model = Model()
        model.draft = "Research"
        model.startSession(at: first)
        let id = model.live.sessionID
        model.endSession(at: first + 1_642)
        model.resumeSession(id, at: first + 3_600)
        model.endSession(at: first + 3_600 + 2_403)
        model.resumeSession(id, at: today)
        let now = today + 5_689
        let item = try XCTUnwrap(model.library.first)
        let active = try XCTUnwrap(item.currentVisit(model.live))
        let days = item.visitDays(current: active, calendar: calendar)
        XCTAssertEqual(days.map { calendar.component(.day, from: $0.id) }, [25, 23])
        XCTAssertEqual(days.map(\.count), [1, 2])
        XCTAssertNil(days.last?.current)
        let visit = try XCTUnwrap(days.first?.current?.reportingEntry(at: now))
        XCTAssertEqual(visit.totals, model.live.focusTotals(at: now))
        XCTAssertEqual(visit.seconds + item.seconds, 9_734) // 2h 42m 14s
        XCTAssertEqual(visit.completed + item.completed, 5)
        XCTAssertEqual(model.entries.count, 2)
        let timeline = TimelineDay(model: model, day: today, calendar: calendar)
        XCTAssertEqual(timeline.rows(at: now).map(\.seconds), [5_689])
        XCTAssertEqual(timeline.rows(at: now + 1).map(\.seconds), [5_690])
        let previous = TimelineDay(model: model, day: first, calendar: calendar)
        XCTAssertEqual(previous.rows(at: now).map(\.seconds), [4_045])

        model.endSession(at: now)
        let saved = try XCTUnwrap(model.library.first)
        XCTAssertNil(saved.currentVisit(model.live))
        XCTAssertEqual(saved.entries.filter { $0.id == visit.id }.count, 1)
        XCTAssertEqual(saved.seconds, 9_734)
        XCTAssertEqual(saved.completed, 5)

        model.resumeSession(id, at: now + 60)
        let resumed = try XCTUnwrap(model.library.first)
        let sameDay = resumed.visitDays(current: resumed.currentVisit(model.live), calendar: calendar)
        XCTAssertEqual(sameDay.map(\.count), [2, 2])
        XCTAssertEqual(sameDay.first?.entries.first?.id, visit.id)
        XCTAssertEqual(sameDay.first?.current?.id, model.live.id)
        let rows = TimelineDay(model: model, day: today, calendar: calendar).rows(at: now + 120)
        XCTAssertEqual(rows.map(\.seconds), [5_749])
        XCTAssertEqual(rows.first?.visits.map(\.id), [model.live.id, visit.id])
        XCTAssertEqual(rows.first?.item.entries.count, 3)
    }

    func testLiveDetailSpansStayStableAndExcludePausesBreaksAndDiscards() throws {
        var timer = Session(phase: .running, name: "Draft", origin: origin)
        func preview(_ t: Double) throws -> Entry {
            try XCTUnwrap(timer.reportingEntry(at: at(t), includingEmpty: true))
        }
        XCTAssertEqual(try preview(0).seconds, 0)
        XCTAssertNil(timer.reportingEntry(at: origin))
        XCTAssertEqual(try preview(5).spans.last?.id, try preview(6).spans.last?.id)
        timer.pauseOrResume(at: at(900))
        XCTAssertEqual(try preview(990).seconds, 900)
        XCTAssertEqual(try preview(990).spans.last?.kind, .pause)
        timer.pauseOrResume(at: at(1_000))
        timer.takeBreak(at: at(1_600))
        XCTAssertEqual(try preview(1_900).spans.last?.kind, .rest)
        XCTAssertEqual(try preview(1_900).seconds, 1_500)
        timer.start(at: at(1_900))
        XCTAssertEqual(try preview(3_400).completed, 2)
        timer.discard(at: at(3_400))
        let waiting = try preview(3_500)
        XCTAssertEqual(waiting.seconds, 1_500)
        XCTAssertEqual(waiting.completed, 1)
        XCTAssertEqual(waiting.spans.suffix(2).map(\.kind), [.discarded, .pause])
        XCTAssertEqual(timer.anchor, at(3_400))
        XCTAssertEqual(timer.phase, .retry)
    }

    @MainActor
    func testResumeStartsNextRoundButResetsBreakCycleAndPreservesMinutes() throws {
        let file = disk()
        let store = Store(disk: file)
        let id = record(store, "Docs", 0, 4500)
        _ = record(store, "Else", 5000, 120, minutes: 50)
        var edit = store.model
        edit.resumeSession(id, at: at(20_000))
        XCTAssertNotEqual(edit.live.id, id)
        XCTAssertEqual(edit.live.sessionID, id)
        // 75 minutes in one overtime round = three tomatoes but only one round.
        XCTAssertEqual(edit.live.round, 2)
        XCTAssertEqual(edit.live.target, 25)
        edit.adjust(5)
        store.replace(edit)
        let restored = Store(disk: file)
        var resumed = restored.model
        XCTAssertEqual(resumed.live.sessionID, id)
        resumed.live.takeBreak(at: at(21_500))
        XCTAssertEqual(resumed.live.restMinutes, 5)
        resumed.continueSession(at: at(21_800))
        XCTAssertEqual(resumed.live.target, 25)
        resumed.endSession(at: at(23_300))
        restored.replace(resumed)
        let item = try XCTUnwrap(restored.model.library.first { $0.id == id })
        XCTAssertEqual(item.entries.count, 2)
        XCTAssertEqual(item.seconds, 7500)
        XCTAssertEqual(item.completed, 5)
        XCTAssertEqual(item.entries.first?.lastRound, 3)
        XCTAssertEqual(restored.model.minutes, 50)
        XCTAssertEqual(try file.load().archive.version, 4)
    }

    @MainActor
    func testTemporaryAdditionsNeverBecomeTheSessionDuration() throws {
        let file = disk()
        let store = Store(disk: file)
        var edit = store.model
        edit.minutes = 5
        edit.draft = "Review"
        edit.startSession(at: origin)
        let id = edit.live.sessionID
        for _ in 0..<4 { edit.adjust(5) }
        store.replace(edit)
        XCTAssertEqual(edit.live.deadline, at(1500))
        XCTAssertEqual(edit.focusMinutes(for: try XCTUnwrap(edit.library.first)), 5)
        let saved = try XCTUnwrap(store.finishSession(id, at: at(1500)))
        XCTAssertEqual(saved.completed, 5)
        XCTAssertEqual(saved.lastGoal, 5)

        let other = record(store, "Review", 1600, 60, minutes: 50)
        var restored = Store(disk: file).model
        restored.resumeSession(id, at: at(1800))
        XCTAssertEqual(restored.live.target, 5)
        restored.resumeSession(other, at: at(1900))
        XCTAssertEqual(restored.live.target, 50)
    }

    @MainActor
    func testSessionDurationAppliesAfterPauseAndBreakAndSurvivesRelaunch() throws {
        let file = disk()
        let store = Store(disk: file)
        let id = record(store, "Review", 0, 300, minutes: 5)
        let original = try XCTUnwrap(store.model.entries.first)
        var edit = store.model
        edit.resumeSession(id, at: at(600))
        edit.adjust(5)
        edit.live.pauseOrResume(at: at(780))
        store.replace(edit)
        let paused = try file.load().archive
        store.setFocusMinutes(25, for: id)
        let changed = try file.load().archive
        XCTAssertEqual(changed.version, 5)
        XCTAssertEqual(changed.active, paused.active)
        XCTAssertEqual(changed.slot, paused.slot)
        XCTAssertEqual(changed.history, [original])
        XCTAssertEqual(changed.minutes.value, 5)

        let restored = Store(disk: file)
        edit = restored.model
        XCTAssertEqual(edit.focusMinutes(for: try XCTUnwrap(edit.library.first)), 25)
        XCTAssertEqual(edit.live.timer(at(900)), "07:00")
        edit.live.pauseOrResume(at: at(900))
        XCTAssertEqual(edit.live.deadline, at(1320))
        edit.live.takeBreak(at: at(1320))
        XCTAssertEqual(edit.live.completed, 2)
        edit.continueSession(at: at(1620))
        XCTAssertEqual(edit.live.target, 25)
        XCTAssertEqual(edit.live.roundGoal, 1500)
        edit.adjust(5)
        edit.adjust(5)
        XCTAssertEqual(edit.live.deadline, at(3720))
        restored.replace(edit)
        let entry = try XCTUnwrap(restored.finishSession(edit.live.id, at: at(3720)))
        XCTAssertEqual(entry.completed, 3) // Two 5-minute units and one 25-minute unit.
        XCTAssertEqual(entry.spans.filter { $0.kind == .work }.compactMap(\.goal), [300, 300, 1500])
        restored.setArchived(id, true)
        var next = Store(disk: file).model
        XCTAssertEqual(next.entries, [entry, original])
        next.resumeSession(id, at: at(4500))
        XCTAssertEqual(next.live.target, 25)
        XCTAssertEqual(next.minutes, 5)
        XCTAssertEqual(try file.load().archive.version, 5)
    }

    @MainActor
    func testEditWhileWaitingToRetryAndRejectInvalidOrDeletedRows() throws {
        let file = disk()
        let store = Store(disk: file)
        let id = record(store, "Read", 0, 60)
        for value in [0, 181] { store.setFocusMinutes(value, for: id) }
        XCTAssertNil(store.model.organization[id])
        var edit = store.model
        edit.resumeSession(id, at: at(120))
        edit.adjust(-5)
        edit.discardRound(ifUnchanged: edit.live, at: at(240))
        store.replace(edit)
        store.setFocusMinutes(1, for: id)
        XCTAssertEqual(store.model.displayedSession.timer(at(270)), "01:00")
        store.setFocusMinutes(180, for: id)
        edit = store.model
        XCTAssertEqual(edit.displayedSession.timer(at(270)), "03:00:00")
        edit.continueSession(at: at(270))
        XCTAssertEqual(edit.live.roundGoal, 10800)
        store.replace(edit)
        _ = store.finishSession(edit.live.id, at: at(330))
        try store.deleteSession(XCTUnwrap(store.model.library.first))
        store.setFocusMinutes(10, for: id)
        XCTAssertTrue(try file.load().archive.organization.isEmpty)
        XCTAssertTrue(store.model.library.isEmpty)
    }

    @MainActor
    func testSwitchSavesFeedbackExactlyOnceAndEditsStayLocalToVisit() throws {
        let file = disk()
        let store = Store(disk: file)
        let a = record(store, "同名", 0, 90)
        let b = record(store, "同名", 100, 60)
        store.editFeedback(for: a) { $0.goal = "one"; $0.note = "first" }
        var model = store.model
        model.resumeSession(a, at: at(300))
        let visit = model.live.id
        store.replace(model)
        model.resumeSession(a, at: at(315))
        XCTAssertEqual(model.live.id, visit)
        model.resumeSession(b, at: at(330))
        store.replace(model)
        XCTAssertEqual(store.model.feedback[visit]?.mood, .neutral)
        store.editFeedback(for: visit) { $0.goal = "two"; $0.note = "second" }
        let next = Store(disk: file)
        XCTAssertEqual(next.model.live.sessionID, b)
        XCTAssertEqual(next.model.library.count, 2)
        XCTAssertEqual(next.model.entries.first?.seconds, 30)
        XCTAssertEqual(next.model.feedback[a]?.note, "first")
        XCTAssertEqual(next.model.feedback[a]?.goal, "one")
        XCTAssertEqual(next.model.feedback[visit]?.goal, "two")
        XCTAssertEqual(next.model.feedback[b]?.note, "")
        XCTAssertNil(next.finishSession(visit))
        let row = try XCTUnwrap(next.model.entries.first)
        try next.deleteEntry(row)
        XCTAssertNil(next.model.feedback[visit])
        XCTAssertEqual(next.model.feedback[a]?.note, "first")
        XCTAssertEqual(next.model.library.count, 2)
    }

    @MainActor
    func testPinOrderArchiveRenameRestartAndStaleDeletion() throws {
        let file = disk()
        let store = Store(disk: file)
        let ids = (0..<7).map { record(store, "Item \($0)", Double($0 * 100), 60) }
        ids.forEach { store.setPinned($0, true) }
        XCTAssertEqual(store.model.library.map(\.id), ids.reversed())
        store.reorderPinned(ids)
        let stale = try XCTUnwrap(store.model.library.first)
        store.renameSession(ids[0], to: "New")
        XCTAssertThrowsError(try store.deleteSession(stale))
        store.setArchived(ids[1], true)
        let next = Store(disk: file)
        XCTAssertEqual(next.model.library.filter(\.pinned).map(\.id), ids.filter { $0 != ids[1] })
        XCTAssertEqual(next.model.library.last?.archived, true)
        XCTAssertEqual(next.model.library.first?.name, "New")
        XCTAssertEqual(next.model.entries.count, 7)
        var edit = next.model
        edit.resumeSession(ids[1], at: at(900))
        next.replace(edit)
        XCTAssertFalse(next.model.library.contains(where: \.archived))
        next.setArchived(ids[1], true)
        XCTAssertTrue(next.model.live.idle)
        let archived = try XCTUnwrap(next.model.library.last)
        XCTAssertTrue(archived.archived)
        try next.deleteSession(archived)
        XCTAssertFalse(next.model.entries.contains { $0.sessionID == ids[1] })
        let renamed = try XCTUnwrap(next.model.library.first?.entries.first)
        try next.deleteEntry(renamed)
        XCTAssertNil(next.model.organization[ids[0]])
        XCTAssertEqual(Store(disk: file).model.library.count, 5)
    }

    @MainActor
    func testRemoteDeletionRetainsOnlyUnseenOfflineWork() throws {
        let mac = disk(), phone = disk()
        let a = Store(disk: mac)
        let parent = record(a, "Docs", 0, 60)
        a.setPinned(parent, true)
        a.editFeedback(for: parent) { $0.note = "obsolete" }
        try phone.save(mac.load())
        let b = Store(disk: phone)
        var next = b.model
        next.resumeSession(parent, at: at(400))
        b.replace(next)
        let offline = try phone.load().archive
        try a.deleteSession(XCTUnwrap(a.model.library.first))
        let deleted = try mac.load().archive
        let running = deleted.merged(with: offline)
        XCTAssertEqual(running.currentSession?.sessionID, next.live.id)
        XCTAssertNil(running.organization[parent])
        _ = b.finishSession(next.live.id, at: at(700))
        let ended = try phone.load().archive
        let merged = deleted.merged(with: ended)
        XCTAssertEqual(merged, ended.merged(with: deleted))
        XCTAssertEqual(merged, running.merged(with: ended))
        XCTAssertEqual(merged, merged.merged(with: offline))
        let decoded = try PrivateCloud.unpack(PrivateCloud.pack(merged))
        XCTAssertEqual(decoded.history.map(\.seconds), [300])
        XCTAssertEqual(decoded.history.first?.sessionID, next.live.id)
        XCTAssertNil(decoded.feedback[parent])
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(decoded), as: UTF8.self).contains("obsolete"))
    }

    @MainActor
    func testConcurrentRenameAndPinAndGoalMergeIndependently() throws {
        let phone = disk(), mac = disk()
        let a = Store(disk: mac)
        let id = record(a, "Old", 0, 120)
        try phone.save(mac.load())
        let b = Store(disk: phone)
        a.renameSession(id, to: "Renamed")
        a.editFeedback(for: id) { $0.note = "A" }
        b.setPinned(id, true)
        b.editFeedback(for: id) { $0.goal = "B" }
        let left = try mac.load().archive, right = try phone.load().archive
        let merged = left.merged(with: right)
        XCTAssertEqual(merged, right.merged(with: left))
        XCTAssertEqual(merged.history.first?.name, "Renamed")
        XCTAssertNotNil(merged.organization[id]?.placement.rank)
        XCTAssertEqual(merged.feedback[id]?.note, "A")
        XCTAssertEqual(merged.feedback[id]?.goal, "B")
        XCTAssertEqual(try PrivateCloud.unpack(PrivateCloud.pack(merged)), merged)
    }
}

extension LibraryTests {
    @MainActor
    func testDiscardingFirstAttemptLeavesNoPinnedName() throws {
        let file = disk()
        let store = Store(disk: file)
        var model = store.model
        model.draft = "One attempt"
        model.startSession(at: origin)
        store.replace(model)
        let id = model.live.sessionID
        store.setPinned(id, true)
        store.renameSession(id, to: "Temporary")
        model = store.model
        model.live.discard(at: at(25))
        store.replace(model)
        XCTAssertNil(store.finishSession(id, at: at(30)))
        XCTAssertTrue(store.model.organization.isEmpty)
        XCTAssertTrue(try file.load().archive.organization.isEmpty)
        XCTAssertTrue(Store(disk: file).model.library.isEmpty)
    }
}

extension LibraryTests {
    func testPreferredLanguageResolution() {
        XCTAssertEqual(AppLanguage.resolve(["zh-Hans-CN", "en-US"]), .chinese)
        XCTAssertEqual(AppLanguage.resolve(["zh-Hant-TW"]), .chinese)
        XCTAssertEqual(AppLanguage.resolve(["en-CN", "zh-Hans"]), .english)
        XCTAssertEqual(AppLanguage.resolve(["fr-FR", "zh-Hans"]), .chinese)
        XCTAssertEqual(AppLanguage.resolve(["de-DE"]), .english)
    }

    @MainActor
    func testLanguageSwitchLeavesTimerAndStoredUserTextIntact() throws {
        let original = AppLanguage.preference
        defer { AppLanguage.preference = original }
        let file = disk()
        let store = Store(disk: file)
        let saved = record(store, "My Session", 0, 35)
        store.editFeedback(for: saved) { $0.note = "总结" }
        var model = store.model
        model.resumeSession(saved, at: at(40))
        store.replace(model)
        let before = try file.load()
        store.setLanguage(.english)
        XCTAssertEqual(Page.sessions.title, "Sessions")
        XCTAssertEqual(duration(3723), "1h 2m 3s")
        XCTAssertEqual(AppLanguage.current.locale.language.languageCode?.identifier, "en")
        let deadline = Date.now.addingTimeInterval(75)
        let en = DeadlineReminder(deadline: deadline, resting: true, sound: true)
        XCTAssertEqual(en.request()?.content.title, "Break time is up")
        store.setLanguage(.chinese)
        XCTAssertEqual(Page.sessions.title, "事项")
        XCTAssertEqual(duration(3723), "1 小时 2 分 3 秒")
        let zh = DeadlineReminder(deadline: deadline, resting: true, sound: true)
        XCTAssertNotEqual(en, zh)
        XCTAssertTrue(try XCTUnwrap(zh.request()).content.body.contains("继续专注"))
        XCTAssertEqual(store.model.live, model.live)
        XCTAssertEqual(store.model.live.name, "My Session")
        XCTAssertEqual(store.model.feedback[saved]?.note, "总结")
        XCTAssertEqual(try file.load(), before)
    }
}

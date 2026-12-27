import Foundation
import XCTest
@testable import Toma

final class ArchiveTests: XCTestCase {
    private let zero = Date(timeIntervalSince1970: 1_800_000_000)

    /// Simulate one action on a device that last saw this snapshot.
    private func edited(
        _ snapshot: Archive, after seconds: TimeInterval,
        _ action: (inout Model, Date) -> Void
    ) -> Archive {
        let date = zero.addingTimeInterval(seconds)
        var prior = Model()
        prior.apply(snapshot)
        var model = prior
        action(&model, date)
        var result = snapshot
        result.update(from: prior, to: model, now: date)
        return result
    }

    private func started(_ name: String, after seconds: TimeInterval = 0) -> Archive {
        edited(Archive(), after: seconds) { model, date in
            model.draft = name
            model.startSession(at: date)
        }
    }

    private func temporaryStore() -> DiskStore {
        DiskStore(url: FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathExtension("plist"))
    }

    func testFiftyMinuteUnitSurvivesHandoffAndFinishAt110Minutes() throws {
        let first = edited(Archive(), after: 0) { model, date in
            model.minutes = 50
            model.draft = "阅读"
            model.startSession(at: date)
            model.adjust(10)
        }
        let resumed = try PrivateCloud.unpack(PrivateCloud.pack(first))
        let live = try XCTUnwrap(resumed.active?.value)
        XCTAssertEqual(live.deadline, zero.addingTimeInterval(3600))
        XCTAssertEqual(live.roundProgress(at: zero.addingTimeInterval(5999)).total, 1)
        XCTAssertEqual(live.roundProgress(at: zero.addingTimeInterval(6000)).total, 2)
        let end = zero.addingTimeInterval(6600)
        let expected = FocusTotals(seconds: 6600, completed: 2, sessions: 1)
        XCTAssertEqual(live.focusTotals(at: end), expected)
        let finished = edited(resumed, after: 6600) { $0.endSession(at: $1) }
        let disk = temporaryStore()
        try disk.save(DeviceFile(archive: finished))
        var restored = try disk.load().archive
        let entry = try XCTUnwrap(restored.history.first)
        XCTAssertEqual(entry.spans.first?.goal, 3000)
        XCTAssertEqual(entry.totals, expected)
        XCTAssertTrue(restored.deleteEntry(entry))
    }

    func testLegacyHistoryRecountsWholeRoundsAndPreservesMissingMetadata() throws {
        let old = Entry(name: "阅读", date: zero, spans: [
            Span(.work, 1200, round: 1, goal: 1500),
            Span(.pause, 780, round: 1, goal: 1500),
            Span(.work, 2400, round: 1, goal: 1800),
            Span(.rest, 1500, round: 1, goal: 300),
            Span(.discarded, 3000, round: 2, goal: 1500),
            Span(.work, 2700, round: 2, goal: 3000)
        ], completed: 1)
        let decoder = PropertyListDecoder()
        let restored = try decoder.decode(Entry.self, from: PropertyListEncoder().encode(old))
        XCTAssertEqual(restored.completed, 2)
        XCTAssertEqual(restored.spans, old.spans)
        XCTAssertEqual(restored.seconds, 6300)
        let unknown = Entry(name: "旧记录", date: zero, spans: [Span(.work, 6600)], completed: 1)
        XCTAssertEqual(try decoder.decode(Entry.self, from: PropertyListEncoder().encode(unknown)), unknown)
    }

    func testUneditedLegacyDurationUsesOriginalUnitOfMostRecentRound() throws {
        let old = Entry(name: "Read", date: zero, spans: [
            Span(.work, 540, round: 1, goal: 300),
            Span(.work, 900, round: 2, goal: 1500),
            Span(.pause, 150, round: 2, goal: 1500),
            Span(.work, 600, round: 2, goal: 1800),
            Span(.rest, 30, round: 2, goal: 300)
        ], completed: 2)
        var model = Model()
        model.minutes = 45
        model.entries = [old]
        XCTAssertEqual(model.focusMinutes(for: try XCTUnwrap(model.library.first)), 25)
        model.resumeSession(old.id)
        XCTAssertEqual(model.live.roundGoal, 1500)
        XCTAssertEqual(model.entries, [old])
    }

    func testDurationMergesIndependentlyOfTimerAndOtherSessionFields() throws {
        let live = started("Read")
        let id = try XCTUnwrap(live.currentSession?.sessionID)
        let phone = edited(live, after: 10) { model, _ in
            model.organization[id] = SessionOrganization(focusMinutes: 40)
        }
        let mac = edited(live, after: 30) { model, date in
            model.organization[id] = SessionOrganization(name: "Research", placement: .pinned(1))
            model.adjust(5)
            model.live.takeBreak(at: date)
        }
        XCTAssertEqual(mac.version, 4)
        let merged = mac.merged(with: phone)
        XCTAssertEqual(merged, phone.merged(with: mac))
        XCTAssertEqual(merged.organization[id], SessionOrganization(name: "Research", placement: .pinned(1), focusMinutes: 40))
        XCTAssertEqual(merged.active, mac.active)
        let next = edited(try PrivateCloud.unpack(PrivateCloud.pack(merged)), after: 330) {
            $0.continueSession(at: $1)
        }
        XCTAssertEqual(next.currentSession?.target, 40)
        XCTAssertEqual(next.currentSession?.settled.first?.goal, 1500)
        XCTAssertEqual(next.version, 5)
        let later = edited(phone, after: 400) { model, _ in model.organization[id]?.focusMinutes = 15 }
        let result = next.merged(with: later)
        XCTAssertEqual(result.organization[id]?.focusMinutes, 15)
        XCTAssertEqual(result.active, next.active)
        XCTAssertEqual(result, later.merged(with: next))
        let invalid = edited(result, after: 500) { model, _ in model.organization[id]?.focusMinutes = 181 }
        XCTAssertThrowsError(try invalid.validate())
    }

    func testLegacyActiveSessionRecountsSettledWorkAndKeepsOpenRound() throws {
        var live = Session(phase: .running, name: "阅读", origin: zero)
        live.takeBreak(at: zero.addingTimeInterval(3000))
        live.start(at: zero.addingTimeInterval(3300))
        live.pauseOrResume(at: zero.addingTimeInterval(4200))
        live.target += 5
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(live)) as? [String: Any])
        json.removeValue(forKey: "roundGoal")
        json["completed"] = 1
        var restored = try JSONDecoder().decode(Session.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(restored.completed, 2)
        restored.pauseOrResume(at: zero.addingTimeInterval(4500))
        XCTAssertEqual(restored.finish(at: zero.addingTimeInterval(5100))?.completed, 3)
    }

    func testHandoffAndDelayedEditsNeverReopenFinishedSession() throws {
        let mac = started("写提纲")
        let phone = edited(mac, after: 600) { $0.live.pauseOrResume(at: $1) }
        let tablet = edited(phone, after: 660) { $0.live.pauseOrResume(at: $1) }
        XCTAssertEqual(mac.merged(with: tablet), tablet)
        XCTAssertEqual(tablet.active?.value.id, mac.active?.value.id)
        let ended = edited(tablet, after: 1560) { $0.endSession(at: $1) }
        let stale = edited(phone, after: 2000) { $0.live.pauseOrResume(at: $1) }
        let merged = stale.merged(with: ended)
        XCTAssertEqual(merged, ended.merged(with: stale))
        XCTAssertNil(merged.active)
        XCTAssertEqual(merged.history.map(\.seconds), [1500])
        XCTAssertEqual(merged.history.first?.id, mac.active?.value.id)
        XCTAssertEqual(merged.merged(with: mac), merged)
        try merged.validate()
    }

    func testLosingOfflineStartCannotReappearAfterWinnerFinishes() {
        let early = started("旧设备上的计时")
        let late = started("新设备上的计时", after: 10)
        let winner = early.merged(with: late)
        XCTAssertEqual(winner.active?.value.id, late.active?.value.id)
        let ended = edited(winner, after: 70) { $0.endSession(at: $1) }
        XCTAssertNil(ended.merged(with: early).active)
        XCTAssertEqual(ended, early.merged(with: ended))
        XCTAssertEqual(winner.merged(with: ended), early.merged(with: late.merged(with: ended)))
        let next = edited(ended, after: 80) { model, date in
            model.draft = "下一项"
            model.startSession(at: date)
        }
        XCTAssertEqual(next.merged(with: early).active?.value.name, "下一项")
    }

    func testLatePauseForPreviousSessionCannotEraseItsReplacement() throws {
        let first = started("上一项")
        let ended = edited(first, after: 60) { $0.endSession(at: $1) }
        let replacement = edited(ended, after: 70) { model, date in
            model.draft = "下一项"
            model.startSession(at: date)
        }
        // A device still showing the previous timer goes offline and pauses it.
        let latePause = edited(first, after: 120) { $0.live.pauseOrResume(at: $1) }
        XCTAssertEqual(latePause.slot, first.slot)
        let merged = replacement.merged(with: latePause)
        XCTAssertEqual(merged.active, replacement.active)
        XCTAssertEqual(merged.history, ended.history)
        XCTAssertEqual(merged, latePause.merged(with: replacement))
        XCTAssertEqual(merged, ended.merged(with: latePause).merged(with: replacement))
        XCTAssertEqual(merged, merged.merged(with: first))
        try merged.validate()
    }

    func testNewStartAfterClockRollbackOutranksAllObservedSessionEdits() throws {
        let live = started("原任务")
        let ended = edited(live, after: 400) { $0.endSession(at: $1) }
        let lateEdit = edited(live, after: 800) { model, _ in model.adjust(5) }
        let idle = ended.merged(with: lateEdit)
        XCTAssertNil(idle.active)
        XCTAssertEqual(idle.slot, live.slot)
        let restored = try JSONDecoder().decode(Archive.self, from: JSONEncoder().encode(idle))
        let next = edited(restored, after: -100) { model, date in
            model.draft = "时钟回拨后的任务"
            model.startSession(at: date)
        }
        XCTAssertGreaterThan(next.slot, try XCTUnwrap(lateEdit.active?.revision))
        XCTAssertEqual(next.active?.revision, next.slot)
        XCTAssertEqual(next, next.merged(with: lateEdit))
        XCTAssertEqual(next, next.merged(with: ended))
    }

    func testDiscardAndEndPersistsMarkerWithoutCreatingHistory() throws {
        let live = started("可放弃的番茄")
        let discarded = edited(live, after: 300) { $0.live.discard(at: $1) }
        XCTAssertEqual(discarded.active?.value.phase, .retry)
        let ended = edited(discarded, after: 330) { $0.endSession(at: $1) }
        let store = temporaryStore()
        try store.save(DeviceFile(archive: ended))
        let reloaded = try store.load().archive
        XCTAssertEqual(reloaded, ended)
        let merged = reloaded.merged(with: discarded)
        XCTAssertNil(merged.active)
        XCTAssertTrue(merged.history.isEmpty)
        let laterEdit = edited(live, after: 500) { $0.live.pauseOrResume(at: $1) }
        XCTAssertNil(merged.merged(with: laterEdit).active)
    }

    func testRealRecordBeatsEmptyEndForSameIDAndNeverDuplicates() {
        let live = started("检查结果")
        let finished = edited(live, after: 1500) { $0.endSession(at: $1) }
        let discarded = edited(live, after: 1520) { $0.live.discard(at: $1) }
        let empty = edited(discarded, after: 1650) { $0.endSession(at: $1) }
        let merged = finished.merged(with: empty)
        XCTAssertEqual(merged, empty.merged(with: finished))
        XCTAssertEqual(merged.history, finished.history)
        XCTAssertEqual(merged.history.count, 1)
        XCTAssertEqual(merged.merged(with: finished), merged)
    }

    func testExplicitDeletionSurvivesOldTimerAndLaterOfflineFinish() throws {
        let live = started("private-title")
        let original = edited(live, after: 90) { $0.endSession(at: $1) }
        let late = edited(live, after: 600) { $0.endSession(at: $1) }
        let entry = try XCTUnwrap(original.history.first)
        var deleted = original
        XCTAssertFalse(deleted.deleteEntry(try XCTUnwrap(late.history.first)))
        XCTAssertEqual(deleted, original)
        XCTAssertTrue(deleted.deleteEntry(entry, now: zero))
        XCTAssertFalse(deleted.deleteEntry(entry))
        XCTAssertEqual(deleted.version, 2)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(deleted), as: UTF8.self).contains(entry.name))
        let restored = try PrivateCloud.unpack(PrivateCloud.pack(deleted))
        XCTAssertEqual(restored, deleted)
        for stale in [live, original, late] {
            let merged = stale.merged(with: restored)
            XCTAssertEqual(merged, restored.merged(with: stale))
            XCTAssertEqual(merged.merged(with: stale), merged)
            XCTAssertTrue(merged.history.isEmpty)
            XCTAssertNil(merged.active)
            try merged.validate()
        }
    }

    func testLegacyHistoryAndConcurrentDeletionsKeepOtherSessions() throws {
        let first = edited(started("同名"), after: 60) { $0.endSession(at: $1) }
        let second = edited(started("同名", after: 70), after: 180) { $0.endSession(at: $1) }
        let live = started("同名", after: 200)
        let original = first.merged(with: second).merged(with: live)
        // A v1 reader sees its original key/value layout until the first deletion.
        struct Legacy: Decodable { let finished: [String: Versioned<Entry?>] }
        let bytes = try PropertyListEncoder().encode(original)
        let legacy = try PropertyListDecoder().decode(Legacy.self, from: bytes)
        XCTAssertEqual(legacy.finished.count, 2)
        var phone = try PropertyListDecoder().decode(Archive.self, from: bytes)
        XCTAssertEqual(phone.version, 1)
        var mac = phone
        XCTAssertTrue(phone.deleteEntry(try XCTUnwrap(first.history.first)))
        XCTAssertEqual(phone.history, second.history)
        XCTAssertEqual(phone.active, live.active)
        XCTAssertEqual(phone.slot, live.slot)
        XCTAssertTrue(mac.deleteEntry(try XCTUnwrap(second.history.first)))
        let merged = mac.merged(with: phone)
        XCTAssertTrue(merged.history.isEmpty)
        XCTAssertEqual(merged.active, live.active)
        XCTAssertEqual(merged, phone.merged(with: mac))
        XCTAssertEqual(merged, merged.merged(with: original))
        try merged.validate()
    }

    func testLegacyArchivesDoNotInventFeedbackOrOverwriteDevicePreferences() throws {
        let first = edited(started("保留"), after: 60) { $0.endSession(at: $1) }
        let second = edited(started("待删除", after: 70), after: 180) { $0.endSession(at: $1) }
        var deleted = first.merged(with: second)
        let id = try XCTUnwrap(first.history.first?.id)
        let removed = try XCTUnwrap(second.history.first)
        XCTAssertTrue(deleted.deleteEntry(removed))

        for legacy in [first, deleted] {
            let data = try PropertyListEncoder().encode(DeviceFile(archive: legacy))
            let file = try PropertyListDecoder().decode(DeviceFile.self, from: data)
            XCTAssertNil(file.soundEnabled)
            XCTAssertNil(file.showFeedback)
            var archive = file.archive
            XCTAssertTrue(archive.feedback.isEmpty)
            XCTAssertFalse(archive.setFeedback(SessionFeedback(), for: id))
            XCTAssertFalse(archive.setFeedback(SessionFeedback(note: "已删除"), for: removed.id))
            XCTAssertEqual(archive, legacy)
            let value = SessionFeedback(note: "只写笔记")
            XCTAssertTrue(archive.setFeedback(value, for: id, now: zero))
            XCTAssertEqual(archive.version, 3)
            let restored = try PrivateCloud.unpack(PrivateCloud.pack(archive))
            XCTAssertEqual(restored, archive)
            var model = Model()
            model.showFeedback = false
            model.soundEnabled = false
            model.apply(restored)
            XCTAssertEqual(model.feedback, [id: value])
            XCTAssertEqual(model.entries, legacy.history)
            XCTAssertFalse(model.showFeedback)
            XCTAssertFalse(model.soundEnabled)
        }
    }

    func testLaterOfflineFinishDoesNotReplaceAChoiceOrClearWithTheDefault() throws {
        let live = started("写作")
        var phone = edited(live, after: 60) { $0.endSession(at: $1) }
        var mac = edited(live, after: 120) { $0.endSession(at: $1) }
        let id = try XCTUnwrap(phone.history.first?.id)
        XCTAssertEqual(phone.seedFeedback(for: id), SessionFeedback(mood: .neutral))
        XCTAssertNotNil(mac.seedFeedback(for: id))
        for choice in [SessionFeedback(mood: .focused), SessionFeedback()] {
            XCTAssertTrue(phone.setFeedback(choice, for: id, now: zero.addingTimeInterval(75)))
            XCTAssertNil(phone.seedFeedback(for: id))
            let merged = phone.merged(with: mac)
            XCTAssertEqual(merged, mac.merged(with: phone))
            XCTAssertEqual(merged.feedback, phone.feedback)
            XCTAssertEqual(merged.history, mac.history)
        }
    }

    func testFeedbackFieldsMergeIndependentlyAndStayClearedAfterClockRollback() throws {
        let live = started("写作")
        var original = edited(live, after: 60) { $0.endSession(at: $1) }
        let id = try XCTUnwrap(original.history.first?.id)
        let initial = SessionFeedback(mood: .neutral, note: "草稿")
        XCTAssertTrue(original.setFeedback(initial, for: id, now: zero))
        var phone = original
        var mac = original
        XCTAssertFalse(phone.setFeedback(initial, for: id))
        XCTAssertEqual(phone, original)
        XCTAssertTrue(phone.setFeedback(SessionFeedback(mood: .focused, note: "草稿"),
                                        for: id, now: zero.addingTimeInterval(10)))
        XCTAssertTrue(mac.setFeedback(SessionFeedback(mood: .neutral, note: "定稿"),
                                      for: id, now: zero.addingTimeInterval(20)))
        let merged = mac.merged(with: phone)
        XCTAssertEqual(merged, phone.merged(with: mac))
        XCTAssertEqual(merged.feedback[id], SessionFeedback(mood: .focused, note: "定稿"))
        let laterFinish = edited(live, after: 120) { $0.endSession(at: $1) }
        XCTAssertEqual(merged.merged(with: laterFinish).feedback, merged.feedback)

        var cleared = merged
        XCTAssertTrue(cleared.setFeedback(SessionFeedback(note: "定稿"), for: id, now: zero))
        XCTAssertEqual(cleared.merged(with: merged).feedback[id], SessionFeedback(note: "定稿"))
        XCTAssertTrue(cleared.setFeedback(SessionFeedback(), for: id, now: zero))
        let restored = try PrivateCloud.unpack(PrivateCloud.pack(cleared))
        XCTAssertTrue(restored.feedback.isEmpty)
        XCTAssertEqual(phone.merged(with: restored).merged(with: mac), restored)
        XCTAssertEqual(restored.history, original.history)
    }

    func testDeletionRemovesFeedbackEvenWhenAnOfflineDeviceEditsItLater() throws {
        let ended = edited(started("private-task"), after: 60) { $0.endSession(at: $1) }
        let entry = try XCTUnwrap(ended.history.first)
        var withNote = ended
        let value = SessionFeedback(mood: .distracted, note: "private-note")
        XCTAssertTrue(withNote.setFeedback(value, for: entry.id, now: zero.addingTimeInterval(120)))
        // Either a v2 deletion from a device that hasn't seen feedback or
        // a v3 deletion on this device must erase the entire record.
        for var deleted in [ended, withNote] {
            XCTAssertTrue(deleted.deleteEntry(entry, now: zero))
            XCTAssertFalse(deleted.setFeedback(value, for: entry.id))
            let merged = withNote.merged(with: deleted)
            XCTAssertEqual(merged, deleted.merged(with: withNote))
            XCTAssertEqual(merged.merged(with: withNote), merged)
            XCTAssertEqual(merged.version, 3)
            XCTAssertTrue(merged.history.isEmpty)
            XCTAssertTrue(merged.feedback.isEmpty)
            let json = String(decoding: try JSONEncoder().encode(merged), as: UTF8.self)
            XCTAssertFalse(json.contains("private-"))
            XCTAssertFalse(json.contains(FocusMood.distracted.rawValue))
            try merged.validate()
        }
    }

    func testSettingsMergeSeparatelyFromActiveTimerAndBothDevicesHistory() throws {
        let first = edited(started("同名"), after: 90) { $0.endSession(at: $1) }
        let second = edited(started("同名", after: 100), after: 180) { $0.endSession(at: $1) }
        let mac = edited(first, after: 300) { model, _ in model.adjust(10) }
        let phone = edited(second, after: 310) { model, _ in model.remind = false }
        let live = started("继续计时", after: 200)
        let merged = mac.merged(with: phone).merged(with: live)
        XCTAssertEqual(merged, phone.merged(with: live.merged(with: mac)))
        XCTAssertEqual(merged, merged.merged(with: merged))
        XCTAssertEqual(merged.minutes.value, 35)
        XCTAssertFalse(merged.remind.value)
        XCTAssertEqual(merged.active?.value, live.active?.value)
        XCTAssertEqual(merged.history.map(\.seconds), [80, 90])
        XCTAssertEqual(Set(merged.history.map(\.id)).count, 2)
        try merged.validate()
    }

    func testConcurrentUpdatesHaveDeterministicOrderEvenWithClockSkew() throws {
        let base = started("对时")
        let a = edited(base, after: 20) { model, _ in model.adjust(-5) }
        let b = edited(base, after: 20) { model, _ in model.adjust(5) }
        let merged = a.merged(with: b)
        XCTAssertEqual(merged, b.merged(with: a))
        let newer = edited(merged, after: 10) { model, _ in model.adjust(1) }
        XCTAssertEqual(newer.merged(with: a).merged(with: b), newer)
        let oldRevision = try XCTUnwrap(merged.active?.revision)
        let newRevision = try XCTUnwrap(newer.active?.revision)
        XCTAssertGreaterThan(newRevision, oldRevision)
    }

    func testOfflineRestartRestoresActiveTimerAndDeviceOnlySettings() throws {
        let store = temporaryStore()
        XCTAssertEqual(try store.load(), DeviceFile())
        let live = started("离线写作")
        let file = DeviceFile(archive: live, cloudEnabled: false, owner: UUID().uuidString)
        try store.save(file)
        let restored = try DiskStore(url: store.url).load()
        XCTAssertEqual(restored, file)
        var model = Model()
        model.apply(restored.archive)
        XCTAssertEqual(model.live.timer(zero.addingTimeInterval(660)), "14:00")
        var later = restored
        later.archive = edited(restored.archive, after: 780) { $0.endSession(at: $1) }
        try store.save(later)
        let saved = try store.load()
        XCTAssertFalse(saved.cloudEnabled)
        XCTAssertEqual(saved.owner, file.owner)
        XCTAssertEqual(saved.archive.history.map(\.seconds), [780])
        XCTAssertNil(saved.archive.merged(with: live).active)
    }

    func testRejectedWriteAndUnreadableLoadPreserveContents() throws {
        let store = temporaryStore()
        let original = DeviceFile(archive: started("不要覆盖"))
        try store.save(original)
        var invalid = original
        invalid.archive = edited(original.archive, after: 100) { model, _ in model.minutes = 0 }
        XCTAssertThrowsError(try store.save(invalid))
        XCTAssertEqual(try store.load(), original)
        let invalidBytes = Data("not a property list".utf8)
        try invalidBytes.write(to: store.url)
        XCTAssertThrowsError(try store.load())
        XCTAssertEqual(try Data(contentsOf: store.url), invalidBytes)
    }
}

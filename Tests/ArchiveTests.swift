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

import CloudKit
import XCTest
@testable import Toma

private actor TestCloud: CloudService {
    var user = "first"
    var server = Archive()
    var uploads = 0
    var unavailable = false
    private var nextAccount: Archive?
    private var rejectRequests = false
    private(set) var attempts = 0

    func switchUser() { user = "second" }
    func switchOnNextRead(to archive: Archive) { nextAccount = archive }
    func setRejected(_ value: Bool) { rejectRequests = value }
    func setOffline(_ offline: Bool) { unavailable = offline }
    func account() throws -> String {
        if unavailable { throw CKError(.networkUnavailable) }
        return user
    }
    func reconcile(_ archive: Archive, owner: String) throws -> Archive {
        guard user == owner else { throw StoreError.accountChanged }
        attempts += 1
        if rejectRequests { throw CKError(.serverRejectedRequest) }
        if let nextAccount {
            self.nextAccount = nil
            switchUser()
            server = nextAccount
            return server
        }
        let next = server.merged(with: archive)
        if next != server { uploads += 1 }
        server = try PrivateCloud.unpack(PrivateCloud.pack(next))
        return server
    }
}

final class StoreTests: XCTestCase {
    private func freshDisk() -> DiskStore {
        DiskStore(url: URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".plist"))
    }
    private let origin = Date(timeIntervalSince1970: 1_800_000_000)

    @MainActor
    private func startSession(in store: Store) -> UUID {
        var next = store.model
        next.draft = "写作"
        next.startSession(at: origin)
        store.replace(next, now: origin)
        return next.live.id
    }

    @MainActor
    func testClosingFeedbackWithoutEditingKeepsNeutralRatingAfterRestart() throws {
        let disk = freshDisk()
        let store = Store(disk: disk)
        let id = startSession(in: store)
        let entry = try XCTUnwrap(store.finishSession(id, at: origin.addingTimeInterval(60)))
        XCTAssertEqual(entry.id, id)
        XCTAssertNil(store.finishSession(id))
        // No edit or dismiss callback is required to persist the default.
        let restarted = Store(disk: disk)
        XCTAssertEqual(restarted.model.entries, [entry])
        XCTAssertEqual(restarted.model.feedback, [id: SessionFeedback(mood: .neutral)])
        XCTAssertNil(restarted.model.saved)
    }

    @MainActor
    func testReeditingReplacesOnlyTheSelectedSessionsSummary() throws {
        let disk = freshDisk()
        let store = Store(disk: disk)
        let first = startSession(in: store)
        _ = try XCTUnwrap(store.finishSession(first, at: origin.addingTimeInterval(60)))
        let second = startSession(in: store)
        _ = try XCTUnwrap(store.finishSession(second, at: origin.addingTimeInterval(120)))

        // Same name, different Session IDs. Switching editors must flush pending input.
        #if os(macOS)
        store.selectFeedback(first)
        #endif
        store.editFeedback(for: first, typing: true) { $0.note = "初稿" }
        #if os(macOS)
        store.selectFeedback(second)
        XCTAssertEqual(store.feedbackEntryID, second)
        #else
        store.flushFeedback()
        #endif
        XCTAssertEqual(try disk.load().archive.feedback[first]?.note, "初稿")
        store.editFeedback(for: second) { $0.note = "另一次写作" }
        #if os(macOS)
        store.selectFeedback(first)
        XCTAssertEqual(store.feedbackEntryID, first)
        #endif
        store.editFeedback(for: first, typing: true) { $0.note = "定稿\n明天校对。" }
        store.flushFeedback()

        let saved = Store(disk: disk).model
        XCTAssertEqual(saved.entries.count, 2)
        XCTAssertEqual(saved.feedback, [
            first: SessionFeedback(mood: .neutral, note: "定稿\n明天校对。"),
            second: SessionFeedback(mood: .neutral, note: "另一次写作")
        ])
    }

    @MainActor
    func testEmptyOrDisabledFinishDoesNotRequestFeedbackOrAddARating() throws {
        let disk = freshDisk()
        let store = Store(disk: disk)
        let empty = startSession(in: store)
        XCTAssertNil(store.finishSession(empty, at: origin))
        XCTAssertTrue(store.model.entries.isEmpty)
        XCTAssertTrue(store.model.feedback.isEmpty)

        var preferences = store.model
        preferences.showFeedback = false
        store.replace(preferences)
        let restarted = Store(disk: disk)
        XCTAssertFalse(restarted.model.showFeedback)
        let id = startSession(in: restarted)
        XCTAssertNil(restarted.finishSession(id, at: origin.addingTimeInterval(60)))
        XCTAssertEqual(restarted.model.entries.map(\.id), [id])
        XCTAssertTrue(restarted.model.feedback.isEmpty)
        XCTAssertTrue(try disk.load().archive.feedback.isEmpty)
    }

    @MainActor
    func testNotesAutosaveAfterTypingAndFlushImmediatelyOnBackground() async throws {
        let disk = freshDisk()
        let store = Store(disk: disk)
        let id = startSession(in: store)
        _ = try XCTUnwrap(store.finishSession(id, at: origin.addingTimeInterval(60)))
        store.editFeedback(for: id) { $0.mood = .focused }
        store.editFeedback(for: id, typing: true) { $0.note = "第一" }
        store.editFeedback(for: id, typing: true) { $0.note = "第一段" }
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while ContinuousClock.now < deadline {
            if try disk.load().archive.feedback[id]?.note == "第一段" { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(try disk.load().archive.feedback[id], SessionFeedback(mood: .focused, note: "第一段"))
        store.editFeedback(for: id, typing: true) { $0.note += "\n第二段" }
        store.setForeground(false)
        let restarted = Store(disk: disk)
        XCTAssertEqual(restarted.model.feedback[id], SessionFeedback(mood: .focused, note: "第一段\n第二段"))
    }

    @MainActor
    func testAppearanceDefaultsToSystemAndPersistsWithoutChangingTheSession() throws {
        let disk = freshDisk()
        let store = Store(disk: disk)
        XCTAssertEqual(store.model.appearance, .system)
        XCTAssertNil(store.model.appearance.colorScheme)
        _ = startSession(in: store)
        let before = try disk.load().archive
        for mode in [AppAppearance.dark, .light, .system] {
            var next = store.model
            next.appearance = mode
            store.replace(next)
            XCTAssertEqual(Store(disk: disk).model.appearance, mode)
            XCTAssertEqual(try disk.load().archive, before)
        }
        var old = try disk.load()
        old.appearance = nil
        try disk.save(old)
        XCTAssertEqual(Store(disk: disk).model.appearance, .system)
        old.appearance = "unsupported"
        try disk.save(old)
        let restored = Store(disk: disk)
        XCTAssertEqual(restored.model.appearance, .system)
        XCTAssertEqual(restored.model.live, store.model.live)
    }

    @MainActor
    func testFeedbackSyncDoesNotPresentOnOtherDeviceOrSyncLocalPreferences() async throws {
        let service = TestCloud()
        let mac = Store(disk: freshDisk(), service: service)
        let disk = freshDisk()
        let phone = Store(disk: disk, service: service)
        var preferences = phone.model
        preferences.soundEnabled = false
        preferences.appearance = .dark
        phone.replace(preferences)
        let id = startSession(in: mac)
        await mac.synchronize()
        await phone.synchronize()
        XCTAssertEqual(phone.model.live.id, id)
        let entry = try XCTUnwrap(mac.finishSession(id, at: origin.addingTimeInterval(60)))
        mac.editFeedback(for: id) { $0.note = "明天继续" }
        await mac.synchronize()
        await phone.synchronize()
        XCTAssertTrue(phone.model.showFeedback)
        XCTAssertNil(phone.model.saved)
        XCTAssertEqual(phone.model.entries, [entry])
        XCTAssertEqual(phone.model.feedback[id], SessionFeedback(mood: .neutral, note: "明天继续"))
        preferences = phone.model
        preferences.showFeedback = false
        phone.replace(preferences)
        let restarted = Store(disk: disk, service: service)
        XCTAssertFalse(restarted.model.soundEnabled)
        XCTAssertEqual(restarted.model.appearance, .dark)
        XCTAssertFalse(restarted.model.showFeedback)
        restarted.editFeedback(for: id) { $0.mood = .focused }
        await restarted.synchronize()
        await mac.synchronize()
        XCTAssertEqual(mac.model.feedback[id], SessionFeedback(mood: .focused, note: "明天继续"))
        XCTAssertTrue(mac.model.showFeedback)
        XCTAssertTrue(mac.model.soundEnabled)
        XCTAssertEqual(mac.model.appearance, .system)

        mac.editFeedback(for: id, typing: true) { $0.note = "待保存" }
        try mac.deleteEntry(entry)
        mac.flushFeedback()
        await mac.synchronize()
        await restarted.synchronize()
        XCTAssertTrue(mac.model.feedback.isEmpty)
        XCTAssertTrue(restarted.model.feedback.isEmpty)
        XCTAssertTrue(try disk.load().archive.feedback.isEmpty)
    }

    func testRealPayloadRoundTripAndDamagedData() throws {
        var model = Model()
        model.draft = "阅读 📚"
        model.startSession(at: origin)
        model.live.takeBreak(at: origin.addingTimeInterval(1555))
        var archive = Archive()
        archive.update(from: Model(), to: model)
        let bytes = try PrivateCloud.pack(archive)
        XCTAssertEqual(try PrivateCloud.unpack(bytes), archive)
        XCTAssertThrowsError(try PrivateCloud.unpack(Data("broken".utf8)))
        XCTAssertEqual(SyncState.failure(CKError(.quotaExceeded)), .quota)
        XCTAssertEqual(SyncState.failure(CKError(.serverRejectedRequest)), .serverError)
        XCTAssertEqual(SyncState.failure(CKError(.networkUnavailable)), .pending)
        XCTAssertEqual(SyncState.failure(CKError(.notAuthenticated)), .unavailable)
    }

    @MainActor
    func testThreeDevicesAndRestart() async throws {
        let service = TestCloud()
        let disk = freshDisk()
        let mac = Store(disk: disk, service: service)
        let phone = Store(disk: freshDisk(), service: service)
        let pad = Store(disk: freshDisk(), service: service)
        var start = mac.model
        start.draft = "跨设备专注"
        start.startSession(at: origin)
        mac.replace(start, now: origin)
        await mac.synchronize()
        await phone.synchronize()
        XCTAssertEqual(phone.model.live.id, start.live.id)
        var paused = phone.model
        paused.live.pauseOrResume(at: origin.addingTimeInterval(600))
        phone.replace(paused, now: origin.addingTimeInterval(600))
        await phone.synchronize()
        await pad.synchronize()
        XCTAssertEqual(pad.model.live.phase, .paused)
        var end = pad.model
        end.live.pauseOrResume(at: origin.addingTimeInterval(780))
        end.live.takeBreak(at: origin.addingTimeInterval(1680))
        end.continueSession(at: origin.addingTimeInterval(1980))
        end.endSession(at: origin.addingTimeInterval(3480))
        pad.replace(end, now: origin.addingTimeInterval(3480))
        await pad.synchronize()
        await mac.synchronize()
        await phone.synchronize()
        let restarted = Store(disk: disk, service: service)
        XCTAssertEqual(restarted.model.entries.count, 1)
        XCTAssertEqual(restarted.model.entries.first?.seconds, 3000)
        XCTAssertEqual(restarted.model.entries.first?.completed, 2)
        XCTAssertEqual(phone.model.entries, restarted.model.entries)
        XCTAssertTrue(mac.model.live.idle)
        XCTAssertEqual(mac.model.syncState, .current)
    }

    @MainActor
    func testOfflineDeletePersistsAndClearsOtherDevicesAfterReconnect() async throws {
        let service = TestCloud()
        let disk = freshDisk()
        let mac = Store(disk: freshDisk(), service: service)
        let phone = Store(disk: disk, service: service)
        var first = mac.model
        first.draft = "同名"
        first.startSession(at: origin)
        mac.replace(first)
        first.endSession(at: origin.addingTimeInterval(1500))
        mac.replace(first)
        let entry = try XCTUnwrap(mac.model.saved)
        await mac.synchronize()
        await phone.synchronize()
        XCTAssertEqual(phone.model.entries, [entry])
        await service.setOffline(true)
        try phone.deleteEntry(entry)
        await phone.synchronize()
        XCTAssertEqual(phone.model.syncState, .pending)
        XCTAssertTrue(phone.model.entries.isEmpty)
        let restored = Store(disk: disk, service: service)
        XCTAssertTrue(restored.model.entries.isEmpty)
        XCTAssertEqual(mac.model.entries, [entry])
        await service.setOffline(false)
        await restored.synchronize()
        await mac.synchronize()
        XCTAssertTrue(mac.model.entries.isEmpty)
        XCTAssertNil(mac.model.saved)
        let server = await service.server
        XCTAssertTrue(server.history.isEmpty)
    }

    @MainActor
    func testDeletingOneOfTwoSameNameEntriesPreservesTodayAndLiveTimer() throws {
        let disk = freshDisk()
        let store = Store(disk: disk)
        let date = Calendar.current.startOfDay(for: .now)
        for seconds in [60.0, 1500.0] {
            var next = store.model
            next.draft = "同名"
            next.startSession(at: date.addingTimeInterval(seconds))
            store.replace(next)
            next.endSession(at: date.addingTimeInterval(2 * seconds))
            store.replace(next)
        }
        let recent = try XCTUnwrap(store.model.saved)
        let earlier = try XCTUnwrap(store.model.entries.last)
        XCTAssertEqual(store.model.today.count, 2)
        let stale = Entry(id: recent.id, name: recent.name, date: recent.date, spans: [], completed: 0)
        XCTAssertThrowsError(try store.deleteEntry(stale)) { error in
            XCTAssertEqual(error as? StoreError, .entryChanged)
        }
        XCTAssertEqual(store.model.saved, recent)
        var active = store.model
        active.draft = "同名"
        active.startSession(at: date.addingTimeInterval(3600))
        store.replace(active)
        try store.deleteEntry(recent)
        try store.deleteEntry(recent)
        XCTAssertEqual(store.model.today, [earlier])
        XCTAssertEqual(store.model.today.map(\.seconds), [60])
        XCTAssertEqual(store.model.today.map(\.completed), [0])
        XCTAssertEqual(store.model.live, active.live)
        let restored = Store(disk: disk)
        XCTAssertEqual(restored.model.live, active.live)
        XCTAssertEqual(restored.model.entries, [earlier])
    }

    @MainActor
    func testDeleteFailureDoesNotRemoveEntryFromMemory() throws {
        // A file as the parent component makes the temporary store unwritable.
        let parent = freshDisk()
        try parent.save(DeviceFile())
        let store = Store(disk: DiskStore(url: parent.url.appendingPathComponent("sessions.plist")))
        var next = store.model
        next.draft = "保留记录"
        next.startSession(at: origin)
        store.replace(next)
        next.endSession(at: origin.addingTimeInterval(60))
        store.replace(next)
        let entry = try XCTUnwrap(store.model.saved)
        XCTAssertThrowsError(try store.deleteEntry(entry))
        XCTAssertEqual(store.model.saved, entry)
        XCTAssertEqual(store.model.entries, [entry])
        XCTAssertEqual(try parent.load(), DeviceFile())
    }

    @MainActor
    func testSwitchingAccountsPreventsTransfer() async throws {
        let cloud = TestCloud()
        let disk = freshDisk()
        let app = Store(disk: disk, service: cloud)
        await app.synchronize()
        XCTAssertEqual(try disk.load().owner, "first")
        await cloud.switchUser()
        var local = app.model
        local.draft = "私人记录"
        local.startSession(at: origin)
        app.replace(local)
        await app.synchronize()
        XCTAssertEqual(app.model.syncState, .otherAccount)
        let uploads = await cloud.uploads
        XCTAssertEqual(uploads, 0)
        XCTAssertEqual(try disk.load().owner, "first")
    }

    @MainActor
    func testAccountChangeDuringDownloadCannotImportAnotherUsersSession() async throws {
        let service = TestCloud()
        let disk = freshDisk()
        let app = Store(disk: disk, service: service)
        await app.synchronize()
        let before = try disk.load()
        var other = Model()
        other.draft = "另一个账户的专注"
        other.startSession(at: origin)
        var foreign = Archive()
        foreign.update(from: Model(), to: other, now: origin)
        await service.switchOnNextRead(to: foreign)
        await app.synchronize()
        XCTAssertEqual(app.model.syncState, .otherAccount)
        XCTAssertTrue(app.model.live.idle)
        XCTAssertEqual(try disk.load(), before)
        let uploads = await service.uploads
        XCTAssertEqual(uploads, 0)
    }

    @MainActor
    func testServerRejectionRetainsLocalActionsAndRetriesAfterRestart() async throws {
        let service = TestCloud()
        let disk = freshDisk()
        await service.setRejected(true)
        let app = Store(disk: disk, service: service)
        var local = app.model
        local.draft = "断网前的专注"
        local.startSession(at: origin)
        app.replace(local, now: origin)
        await app.synchronize()
        XCTAssertEqual(app.model.syncState, .serverError)
        var paused = app.model
        paused.live.pauseOrResume(at: origin.addingTimeInterval(90))
        app.replace(paused, now: origin.addingTimeInterval(90))
        await app.synchronize()
        let attempts = await service.attempts
        XCTAssertEqual(attempts, 1)
        XCTAssertEqual(try disk.load().archive.active?.value, paused.live)
        await service.setRejected(false)
        let restarted = Store(disk: disk, service: service)
        await restarted.synchronize()
        let uploaded = await service.server
        XCTAssertEqual(uploaded.active?.value, paused.live)
        XCTAssertEqual(restarted.model.syncState, .current)
    }

    @MainActor
    func testOfflineStartReconnectAndSwitchOff() async throws {
        let cloud = TestCloud()
        let disk = freshDisk()
        await cloud.setOffline(true)
        let app = Store(disk: disk, service: cloud)
        var local = app.model
        local.draft = "离线工作"
        local.startSession(at: origin)
        app.replace(local)
        await app.synchronize()
        XCTAssertEqual(app.model.syncState, .pending)
        XCTAssertEqual(try disk.load().archive.active?.value, local.live)
        await cloud.setOffline(false)
        await app.synchronize()
        let first = await cloud.server
        XCTAssertEqual(first.active?.value, local.live)
        local = app.model
        local.cloud = false
        local.endSession(at: origin.addingTimeInterval(1200))
        app.replace(local)
        await app.synchronize()
        let unchanged = await cloud.server
        XCTAssertEqual(unchanged, first)
        XCTAssertEqual(app.model.syncState, .local)
        let reopened = Store(disk: disk, service: cloud)
        XCTAssertFalse(reopened.model.cloud)
        XCTAssertEqual(reopened.model.entries.first?.seconds, 1200)
    }

    @MainActor
    func testUnreadableFileCannotBeOverwritten() throws {
        let disk = freshDisk()
        let bytes = Data("unrecognized version".utf8)
        try bytes.write(to: disk.url, options: .atomic)
        let app = Store(disk: disk)
        XCTAssertNotNil(app.model.storageWarning)
        var changed = app.model
        changed.adjust(10)
        app.replace(changed)
        XCTAssertEqual(try Data(contentsOf: disk.url), bytes)
    }
}

#if DEBUG && TOMA_CLOUD_TESTS
// Opt in on a development-signed Mac. No access to the real Session record.
// Use a UUID-scoped synthetic record and clean up only that test fixture.
final class CloudIntegrationTests: XCTestCase {
    // Query only the default zone's metadata. A failure here precedes any
    // Toma record, field, serialization or merge operation.
    func testPrivateDevelopmentZoneAccess() async throws {
        let probe = PrivateCloud(recordName: "test-" + UUID().uuidString)
        _ = try await probe.account()
        let db = CKContainer(identifier: PrivateCloud.identifier).privateCloudDatabase
        let id = CKRecordZone.default().zoneID
        let zone = try await db.recordZone(for: id)
        XCTAssertEqual(zone.zoneID, id)
    }

    func testPrivateDevelopmentDatabaseRoundTrip() async throws {
        let name = "test-" + UUID().uuidString
        let writer = PrivateCloud(recordName: name)
        let reader = PrivateCloud(recordName: name)
        let owner = try await writer.account()
        let start = Date.now.addingTimeInterval(-90)
        var local = Model()
        local.draft = "Toma integration test"
        local.startSession(at: start)
        var snapshot = Archive()
        snapshot.update(from: Model(), to: local, now: start)
        // First fetch of a never-used ID must produce an empty archive.
        // A server rejection must not be treated as permission to overwrite.
        let initial = try await writer.reconcile(Archive(), owner: owner)
        XCTAssertEqual(initial, Archive())
        let saved = try await writer.reconcile(snapshot, owner: owner)
        XCTAssertEqual(saved, snapshot)
        do {
            let read = try await reader.reconcile(Archive(), owner: owner)
            XCTAssertEqual(read, snapshot)
            var final = local
            final.endSession(at: start.addingTimeInterval(90))
            snapshot.update(from: local, to: final)
            _ = try await reader.reconcile(snapshot, owner: owner)
            let actual = try await writer.reconcile(saved, owner: owner)
            XCTAssertEqual(actual.history.first?.seconds, 90)
            XCTAssertNil(actual.active)
        } catch {
            try await cleanUp(name, owner: owner)
            throw error
        }
        try await cleanUp(name, owner: owner)
    }

    private func cleanUp(_ testName: String, owner: String) async throws {
        guard testName.hasPrefix("test-"),
              try await PrivateCloud(recordName: testName).account() == owner
        else { throw StoreError.accountChanged }
        let db = CKContainer(identifier: PrivateCloud.identifier).privateCloudDatabase
        _ = try await db.deleteRecord(withID: .init(recordName: testName))
    }
}
#endif

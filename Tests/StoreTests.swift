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

import CloudKit
import XCTest
@testable import Toma

private actor TestCloud: CloudService {
    var user = "first"
    var server = Archive()
    var uploads = 0
    var unavailable = false

    func switchUser() { user = "second" }
    func setOffline(_ offline: Bool) { unavailable = offline }
    func account() throws -> String {
        if unavailable { throw CKError(.networkUnavailable) }
        return user
    }
    func reconcile(_ archive: Archive, owner: String) throws -> Archive {
        guard user == owner else { throw StoreError.accountChanged }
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
            try await cleanUp(name)
            throw error
        }
        try await cleanUp(name)
    }

    private func cleanUp(_ testName: String) async throws {
        let db = CKContainer(identifier: PrivateCloud.identifier).privateCloudDatabase
        _ = try await db.deleteRecord(withID: .init(recordName: testName))
    }
}
#endif

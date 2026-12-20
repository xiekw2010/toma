import UserNotifications
import XCTest
@testable import Toma

@MainActor
private final class TestReminderCenter: ReminderCenter {
    var status: UNAuthorizationStatus = .authorized
    var promptCount = 0
    var added: [Date] = []
    var deadline: Date?
    var resting = false
    var failToAdd = false
    var beforeAdd: (() -> Void)?
    var afterAdd: (() -> Void)?
    var cancellations = 0

    func authorizationStatus() async -> UNAuthorizationStatus { status }

    func requestAuthorization() async throws -> Bool {
        promptCount += 1
        status = .authorized
        return true
    }

    func schedule(deadline: Date, resting: Bool) async throws {
        beforeAdd?()
        if failToAdd { throw CocoaError(.featureUnsupported) }
        added.append(deadline)
        self.deadline = deadline
        self.resting = resting
        afterAdd?()
    }

    func cancel() {
        cancellations += 1
        deadline = nil
    }
}

final class RemindersTests: XCTestCase {
    @MainActor
    private func apply(
        _ service: Reminders, _ deadline: Date?, resting: Bool = false,
        enabled: Bool = true, requestPermission: Bool = false
    ) async -> String? {
        await withCheckedContinuation { continuation in
            service.reconcile(deadline: deadline, resting: resting, enabled: enabled,
                              requestPermission: requestPermission) { note in
                continuation.resume(returning: note)
            }
        }
    }

    @MainActor
    func testPermissionMustBeRequestedExplicitly() async {
        let center = TestReminderCenter()
        let service = Reminders(center: center)
        let deadline = Date.now.addingTimeInterval(60)
        center.status = .notDetermined
        let note = await apply(service, deadline)
        XCTAssertNotNil(note)
        XCTAssertEqual(center.promptCount, 0)
        XCTAssertNil(center.deadline)
        let granted = await apply(service, deadline, requestPermission: true)
        XCTAssertNil(granted)
        XCTAssertEqual(center.promptCount, 1)
        XCTAssertEqual(center.deadline, deadline)

        center.status = .denied
        let denied = await apply(service, deadline, requestPermission: true)
        XCTAssertNotNil(denied)
        XCTAssertEqual(center.promptCount, 1)
        XCTAssertNil(center.deadline)
    }

    @MainActor
    func testSupersededPromptNotRequestedOnPassiveRefresh() async {
        let center = TestReminderCenter()
        let service = Reminders(center: center)
        center.status = .notDetermined
        let finished = expectation(description: "Latest refresh completed")
        service.reconcile(deadline: nil, resting: false, enabled: true, requestPermission: true) { _ in
            XCTFail("Superseded permission request")
        }
        service.reconcile(deadline: nil, resting: false, enabled: true, requestPermission: false) { note in
            XCTAssertNotNil(note)
            finished.fulfill()
        }
        await fulfillment(of: [finished], timeout: 2)
        XCTAssertEqual(center.promptCount, 0)
    }

    @MainActor
    func testIdempotentRefreshPauseBreakAndDisable() async {
        let center = TestReminderCenter()
        let service = Reminders(center: center)
        let work = Date.now.addingTimeInterval(1500)
        let adjusted = work.addingTimeInterval(300)
        let rest = Date.now.addingTimeInterval(300)
        _ = await apply(service, work)
        _ = await apply(service, work)
        XCTAssertEqual(center.added, [work])
        _ = await apply(service, adjusted)
        XCTAssertEqual(center.deadline, adjusted)
        _ = await apply(service, nil)
        XCTAssertNil(center.deadline)
        _ = await apply(service, rest, resting: true)
        XCTAssertEqual(center.deadline, rest)
        XCTAssertTrue(center.resting)
        _ = await apply(service, rest, enabled: false)
        XCTAssertNil(center.deadline)
        _ = await apply(service, .distantPast)
        XCTAssertEqual(center.added, [work, adjusted, rest])
    }

    @MainActor
    func testIdenticalRefreshDuringAddKeepsTheAcceptedAlarm() async {
        let center = TestReminderCenter()
        let service = Reminders(center: center)
        let deadline = Date.now.addingTimeInterval(60)
        let finished = expectation(description: "Refresh reported")
        var cancellationsBeforeRefresh = 0
        center.afterAdd = {
            center.afterAdd = nil
            cancellationsBeforeRefresh = center.cancellations
            service.reconcile(deadline: deadline, resting: false, enabled: true, requestPermission: false) { note in
                XCTAssertNil(note)
                finished.fulfill()
            }
        }
        service.reconcile(deadline: deadline, resting: false, enabled: true, requestPermission: false) { _ in
            XCTFail("Superseded update")
        }
        await fulfillment(of: [finished], timeout: 2)
        XCTAssertEqual(center.cancellations, cancellationsBeforeRefresh)
        XCTAssertEqual(center.added, [deadline])
        XCTAssertEqual(center.deadline, deadline)
    }

    @MainActor
    func testReturningToCancelledAlarmDuringAddReinstallsIt() async {
        let center = TestReminderCenter()
        let service = Reminders(center: center)
        let first = Date.now.addingTimeInterval(1500)
        let other = Date.now.addingTimeInterval(300)
        let finished = expectation(description: "Restored alarm reported")
        center.afterAdd = {
            center.afterAdd = nil
            service.reconcile(deadline: other, resting: true, enabled: true, requestPermission: false) { _ in
                XCTFail("Intermediate update")
            }
            XCTAssertNil(center.deadline)
            service.reconcile(deadline: first, resting: false, enabled: true, requestPermission: false) { note in
                XCTAssertNil(note)
                finished.fulfill()
            }
        }
        service.reconcile(deadline: first, resting: false, enabled: true, requestPermission: false) { _ in
            XCTFail("Superseded update")
        }
        await fulfillment(of: [finished], timeout: 2)
        XCTAssertEqual(center.added, [first, first])
        XCTAssertEqual(center.deadline, first)
        XCTAssertFalse(center.resting)
    }

    @MainActor
    func testLocalStoreRestoresBreakReminderAfterRelaunch() async throws {
        let disk = DiskStore(url: URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".plist"))
        let original = Store(disk: disk)
        var model = original.model
        model.draft = "Reading"
        model.startSession(at: .now.addingTimeInterval(-1500))
        model.live.takeBreak()
        original.replace(model)
        let expected = try XCTUnwrap(model.live.deadline)

        let center = TestReminderCenter()
        let restored = Store(disk: disk, reminders: Reminders(center: center))
        let installed = expectation(description: "Original break deadline restored without CloudKit")
        center.afterAdd = { installed.fulfill() }
        restored.setForeground(true)
        await fulfillment(of: [installed], timeout: 2)
        XCTAssertEqual(restored.model.live.id, model.live.id)
        XCTAssertEqual(center.added, [expected])
        XCTAssertTrue(center.resting)
        XCTAssertEqual(center.promptCount, 0)
    }

    @MainActor
    func testLateCompletionCannotRestoreCancelledReminder() async {
        let center = TestReminderCenter()
        let service = Reminders(center: center)
        let deadline = Date.now.addingTimeInterval(60)
        let finished = expectation(description: "Superseding update reported")
        center.beforeAdd = {
            center.beforeAdd = nil
            service.reconcile(deadline: nil, resting: false, enabled: true, requestPermission: false) { note in
                XCTAssertNil(note)
                finished.fulfill()
            }
        }
        service.reconcile(deadline: deadline, resting: false, enabled: true, requestPermission: false) { _ in
            XCTFail("Stale update must not overwrite a newer status")
        }
        await fulfillment(of: [finished], timeout: 2)
        XCTAssertEqual(center.added, [deadline])
        XCTAssertNil(center.deadline)
    }

    @MainActor
    func testFailureIsReportedAndRetryCanSucceed() async {
        let center = TestReminderCenter()
        let service = Reminders(center: center)
        let deadline = Date.now.addingTimeInterval(60)
        center.failToAdd = true
        let failed = await apply(service, deadline)
        XCTAssertNotNil(failed)
        XCTAssertNil(center.deadline)
        center.failToAdd = false
        let retry = await apply(service, deadline)
        XCTAssertNil(retry)
        XCTAssertEqual(center.deadline, deadline)
    }
}

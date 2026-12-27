import AVFoundation
import UserNotifications
import XCTest
@testable import Toma

@MainActor
private final class TestReminderCenter: ReminderCenter {
    var status: UNAuthorizationStatus = .authorized
    var soundSetting: UNNotificationSetting = .enabled
    var promptCount = 0
    var added: [Date] = []
    var scheduled: DeadlineReminder?
    var deadline: Date? { scheduled?.deadline }
    var resting: Bool { scheduled?.resting == true }
    var failToAdd = false
    var beforeAdd: (() -> Void)?
    var afterAdd: (() -> Void)?
    var cancellations = 0
    var launchCleanups = 0
    var played: [URL] = []
    var onPlay: (() -> Void)?
    var playbackSucceeds = true
    #if os(macOS)
    var allowsBanners = true

    func canPresentBanner() async -> Bool {
        status == .authorized && allowsBanners
    }
    #endif

    func playSound(at url: URL) -> Bool {
        played.append(url)
        onPlay?()
        return playbackSucceeds
    }

    func settings() async -> (status: UNAuthorizationStatus, sound: UNNotificationSetting) {
        (status, soundSetting)
    }

    func requestAuthorization() async throws -> Bool {
        promptCount += 1
        status = .authorized
        return true
    }

    func schedule(_ alarm: DeadlineReminder) async throws {
        beforeAdd?()
        if failToAdd { throw CocoaError(.featureUnsupported) }
        added.append(alarm.deadline)
        scheduled = alarm
        afterAdd?()
    }

    func cancel() {
        cancellations += 1
        scheduled = nil
    }

    func cancelPendingOnLaunch() async {
        launchCleanups += 1
        cancel()
    }
}

final class RemindersTests: XCTestCase {
    @MainActor
    private func apply(
        _ service: Reminders, _ deadline: Date?, resting: Bool = false,
        enabled: Bool = true, sound: Bool = true, requestPermission: Bool = false
    ) async -> String? {
        await withCheckedContinuation { continuation in
            // Wait for scheduling only. A later playback failure can report again.
            var received = false
            service.reconcile(deadline: deadline, resting: resting, enabled: enabled, sound: sound,
                              requestPermission: requestPermission) { note in
                guard !received else { return }
                received = true
                continuation.resume(returning: note)
            }
        }
    }

    func testOneShotSoundsAndPlatformPresentation() throws {
        let now = Date.now
        for (resting, filename) in [(false, "focus.wav"), (true, "rest.wav")] {
            let alarm = DeadlineReminder(deadline: now.addingTimeInterval(60), resting: resting, sound: true)
            XCTAssertEqual(alarm.soundName, filename)
            let url = try XCTUnwrap(Bundle.main.url(forResource: filename, withExtension: nil))
            let file = try AVAudioFile(forReading: url)
            let audio = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                                      frameCapacity: AVAudioFrameCount(file.length)))
            try file.read(into: audio)
            let channel = try XCTUnwrap(audio.floatChannelData?[0])
            let samples = UnsafeBufferPointer(start: channel, count: Int(audio.frameLength))
            XCTAssertTrue(samples.contains { abs($0) > 0.01 })
            XCTAssertLessThan(Double(audio.frameLength) / file.processingFormat.sampleRate, 3)
            let request = try XCTUnwrap(alarm.request(now: now))
            let trigger = try XCTUnwrap(request.trigger as? UNTimeIntervalNotificationTrigger)
            XCTAssertEqual(trigger.timeInterval, 60)
            XCTAssertFalse(trigger.repeats)
            #if os(macOS)
            XCTAssertTrue(DeadlineReminder.owns(request.identifier))
            XCTAssertEqual(request.content.threadIdentifier, "toma.round.deadline")
            XCTAssertNil(request.content.sound)
            XCTAssertEqual(DeadlineReminder.foregroundOptions(for: request), [.banner, .list])
            #else
            XCTAssertEqual(request.identifier, "toma.round.deadline")
            XCTAssertNotNil(request.content.sound)
            XCTAssertEqual(DeadlineReminder.foregroundOptions(for: request), [.sound])
            #endif
            XCTAssertNil(alarm.request(now: alarm.deadline))
            XCTAssertNil(alarm.request(now: alarm.deadline.addingTimeInterval(1)))
        }
        let other = UNMutableNotificationContent()
        other.sound = .default
        let request = UNNotificationRequest(identifier: "other", content: other, trigger: nil)
        XCTAssertEqual(DeadlineReminder.foregroundOptions(for: request), [])
    }

    @MainActor
    func testRefreshAtDeadlineKeepsTheInFlightAlertUntilTheRoundChanges() async throws {
        let center = TestReminderCenter()
        let service = Reminders(center: center)
        for resting in [false, true] {
            let deadline = Date.now.addingTimeInterval(0.2)
            _ = await apply(service, deadline, resting: resting)
            let cancellations = center.cancellations
            try await Task.sleep(for: .milliseconds(300))
            _ = await apply(service, deadline, resting: resting)
            XCTAssertEqual(center.cancellations, cancellations)
            XCTAssertEqual(center.deadline, deadline)
            XCTAssertEqual(center.added.filter { $0 == deadline }.count, 1)
            _ = await apply(service, nil)
            XCTAssertNil(center.deadline)
        }
    }

    #if os(iOS)
    @MainActor
    func testOnlyLocalSuccessfulFinishChimesOnceWithOrWithoutFeedback() {
        let center = TestReminderCenter()
        let disk = DiskStore(url: URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".plist"))
        let store = Store(disk: disk, reminders: Reminders(center: center))
        func start(seconds: Double, remind: Bool = true, sound: Bool = true, feedback: Bool = true) -> UUID {
            var next = store.model
            next.draft = "Reading"
            next.remind = remind
            next.soundEnabled = sound
            next.showFeedback = feedback
            next.startSession(at: .now.addingTimeInterval(-seconds))
            store.replace(next)
            return next.live.id
        }
        let first = start(seconds: 60)
        XCTAssertNotNil(store.finishSession(first))
        XCTAssertNil(store.finishSession(first))
        XCTAssertNil(store.finishSession(start(seconds: 10, feedback: false)))
        XCTAssertEqual(center.played.map(\.lastPathComponent), ["focus.wav", "focus.wav"])
        _ = store.finishSession(start(seconds: 10, sound: false))
        _ = store.finishSession(start(seconds: 10, remind: false))
        _ = store.finishSession(start(seconds: 0))
        _ = start(seconds: 10)
        var fromWatch = store.model
        fromWatch.endSession()
        store.replace(fromWatch)
        XCTAssertEqual(center.played.count, 2)
    }

    @MainActor
    func testActivePhoneUsesBundledChimesOnceAndFallsBackOnlyOnPlaybackFailure() throws {
        let deadline = Date.now.addingTimeInterval(60)
        let center = TestReminderCenter()
        for resting in [false, true] {
            let alarm = DeadlineReminder(deadline: deadline, resting: resting, sound: true)
            let request = try XCTUnwrap(alarm.request())
            let copy = try XCTUnwrap(request.copy() as? UNNotificationRequest)
            XCTAssertNotNil(copy.content.sound)
            XCTAssertEqual(alarm.present(copy, play: center.playSound), [])
            XCTAssertEqual(center.played.last?.lastPathComponent, resting ? "rest.wav" : "focus.wav")
            let other = DeadlineReminder(deadline: deadline.addingTimeInterval(60), resting: resting, sound: true)
            XCTAssertEqual(other.present(copy, play: center.playSound), [])
            let silent = DeadlineReminder(deadline: deadline, resting: resting, sound: false)
            XCTAssertEqual(silent.present(copy, play: center.playSound), [])
            XCTAssertEqual(alarm.present(try XCTUnwrap(silent.request()), play: center.playSound), [])
        }
        XCTAssertEqual(center.played.map(\.lastPathComponent), ["focus.wav", "rest.wav"])
        center.playbackSucceeds = false
        let alarm = DeadlineReminder(deadline: deadline, resting: false, sound: true)
        XCTAssertEqual(alarm.present(try XCTUnwrap(alarm.request()), play: center.playSound), [.sound])
    }
    #endif

    #if os(macOS)
    func testMacScopesNotificationsToTheDeadlineWithoutReplacingEarlierCards() throws {
        let now = Date.now
        func identifier(_ elapsed: TimeInterval, resting: Bool, sound: Bool = true) throws -> String {
            let alarm = DeadlineReminder(deadline: now.addingTimeInterval(elapsed), resting: resting, sound: sound)
            return try XCTUnwrap(alarm.request(now: now)).identifier
        }
        let focus = try identifier(60, resting: false)
        let rest = try identifier(360, resting: true)
        let next = try identifier(1860, resting: false)
        XCTAssertEqual(Set([focus, rest, next]).count, 3)
        XCTAssertNotEqual(focus, try identifier(60, resting: true))
        XCTAssertEqual(focus, try identifier(60, resting: false, sound: false))
        XCTAssertTrue(DeadlineReminder.owns("toma.round.deadline"))
        XCTAssertFalse(DeadlineReminder.owns("toma.round.deadlineExtra"))
        XCTAssertFalse(DeadlineReminder.owns("other"))
    }

    @MainActor
    func testMacBannerWorksWhenSilentAndSurvivesDeadlineRefresh() async throws {
        let center = TestReminderCenter()
        let service = Reminders(center: center)
        let deadline = Date.now.addingTimeInterval(0.15)
        _ = await apply(service, deadline, sound: false)
        let cancellations = center.cancellations
        try await Task.sleep(for: .milliseconds(250))
        _ = await apply(service, deadline, sound: false)
        let banner = await service.hasDesktopBanner(for: deadline)
        XCTAssertTrue(banner)
        XCTAssertTrue(center.played.isEmpty)
        XCTAssertEqual(center.added, [deadline])
        XCTAssertEqual(center.cancellations, cancellations)
        XCTAssertEqual(center.launchCleanups, 1)
    }

    @MainActor
    func testMacInAppFallbackTracksActualBannerAvailability() async {
        let center = TestReminderCenter()
        let service = Reminders(center: center)
        let deadline = Date.now.addingTimeInterval(60)
        center.failToAdd = true
        _ = await apply(service, deadline)
        let failed = await service.hasDesktopBanner(for: deadline)
        XCTAssertFalse(failed)
        center.failToAdd = false
        center.soundSetting = .disabled
        _ = await apply(service, deadline)
        let silent = await service.hasDesktopBanner(for: deadline)
        XCTAssertTrue(silent)
        center.allowsBanners = false
        let hidden = await service.hasDesktopBanner(for: deadline)
        XCTAssertFalse(hidden)
        center.allowsBanners = true
        center.status = .denied
        let denied = await service.hasDesktopBanner(for: deadline)
        XCTAssertFalse(denied)
        center.status = .authorized
        _ = await apply(service, nil)
        let cancelled = await service.hasDesktopBanner(for: deadline)
        XCTAssertFalse(cancelled)
    }

    @MainActor
    func testMacPlaysEachBundledChimeOnceAcrossRefreshes() async throws {
        let center = TestReminderCenter()
        let service = Reminders(center: center)
        for (resting, filename) in [(false, "focus.wav"), (true, "rest.wav")] {
            let fired = expectation(description: filename)
            center.onPlay = { fired.fulfill() }
            let deadline = Date.now.addingTimeInterval(0.15)
            _ = await apply(service, deadline, resting: resting)
            _ = await apply(service, deadline, resting: resting)
            let request = try XCTUnwrap(center.scheduled?.request())
            XCTAssertNil(request.content.sound)
            await fulfillment(of: [fired], timeout: 2)
            XCTAssertEqual(center.played.last, Bundle.main.url(forResource: filename, withExtension: nil))
            _ = await apply(service, deadline, resting: resting)
        }
        XCTAssertEqual(center.played.map(\.lastPathComponent), ["focus.wav", "rest.wav"])
    }

    @MainActor
    func testMacCancelsStaleChimesAndRechecksSoundPermissionAtDeadline() async throws {
        let center = TestReminderCenter()
        let service = Reminders(center: center)
        let deadline = Date.now.addingTimeInterval(0.25)
        _ = await apply(service, deadline)
        _ = await apply(service, nil)
        _ = await apply(service, deadline)
        _ = await apply(service, deadline, sound: false)
        _ = await apply(service, deadline, resting: true)
        _ = await apply(service, deadline, enabled: false)
        _ = await apply(service, deadline)
        _ = await apply(service, deadline.addingTimeInterval(60))
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertTrue(center.played.isEmpty)
        let later = Date.now.addingTimeInterval(0.15)
        _ = await apply(service, later)
        center.soundSetting = .disabled
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(center.played.isEmpty)
        XCTAssertEqual(center.deadline, later)
    }

    @MainActor
    func testMacPlaybackFailureReportsWithoutAddingSystemSound() async throws {
        let center = TestReminderCenter()
        center.playbackSucceeds = false
        let service = Reminders(center: center)
        let warning = expectation(description: "Chime failure reported")
        let deadline = Date.now.addingTimeInterval(0.15)
        service.reconcile(deadline: deadline, resting: false, enabled: true,
                          requestPermission: false) { message in
            if message?.contains("无法播放提示音") == true { warning.fulfill() }
        }
        await fulfillment(of: [warning], timeout: 2)
        XCTAssertEqual(center.added, [deadline])
        XCTAssertEqual(center.played.map(\.lastPathComponent), ["focus.wav"])
        let request = try XCTUnwrap(center.scheduled?.request(now: deadline.addingTimeInterval(-1)))
        XCTAssertNil(request.content.sound)
        XCTAssertEqual(request.content.title, "专注倒计时结束")
    }
    #endif

    @MainActor
    func testSoundSwitchReplacesTheSameDeadlineWithoutDisablingNotifications() async throws {
        let center = TestReminderCenter()
        let service = Reminders(center: center)
        let deadline = Date.now.addingTimeInterval(60)
        _ = await apply(service, deadline)
        XCTAssertEqual(center.scheduled?.soundName, "focus.wav")
        _ = await apply(service, deadline, sound: false)
        _ = await apply(service, deadline, sound: false)
        let silent = try XCTUnwrap(center.scheduled?.request())
        XCTAssertEqual(center.added, [deadline, deadline])
        XCTAssertNil(silent.content.sound)
        XCTAssertFalse(silent.content.title.isEmpty)
        #if os(macOS)
        XCTAssertEqual(DeadlineReminder.foregroundOptions(for: silent), [.banner, .list])
        #else
        XCTAssertEqual(DeadlineReminder.foregroundOptions(for: silent), [])
        #endif
        _ = await apply(service, deadline)
        XCTAssertEqual(center.scheduled?.soundName, "focus.wav")
        _ = await apply(service, deadline, resting: true)
        XCTAssertEqual(center.scheduled?.soundName, "rest.wav")
        _ = await apply(service, deadline, resting: true, enabled: false)
        XCTAssertNil(center.scheduled)
        XCTAssertEqual(center.added.count, 4)
        XCTAssertEqual(center.promptCount, 0)
    }

    @MainActor
    func testSystemSoundDisabledWarnsOnlyWhenSoundRequestedAndKeepsReminder() async {
        let center = TestReminderCenter()
        let service = Reminders(center: center)
        let deadline = Date.now.addingTimeInterval(60)
        center.soundSetting = .disabled
        let warning = await apply(service, deadline)
        XCTAssertNotNil(warning)
        XCTAssertEqual(center.deadline, deadline)
        let silent = await apply(service, deadline, sound: false)
        XCTAssertNil(silent)
        XCTAssertEqual(center.deadline, deadline)
        XCTAssertEqual(center.promptCount, 0)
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
    func testResumingAHandoffRequestsPermissionOnlyAfterLocalAction() async throws {
        for onBreak in [true, false] {
            let disk = DiskStore(url: URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".plist"))
            let original = Store(disk: disk)
            var session = original.model
            session.draft = "Handoff"
            session.startSession(at: .now.addingTimeInterval(-60))
            if onBreak { session.live.takeBreak() } else { session.live.pauseOrResume() }
            original.replace(session)
            let center = TestReminderCenter()
            center.status = .notDetermined
            let restored = Store(disk: disk, reminders: Reminders(center: center))
            restored.setForeground(true)
            for _ in 0..<50 where restored.model.notificationNote == nil {
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTAssertNotNil(restored.model.notificationNote)
            XCTAssertEqual(center.promptCount, 0)
            let scheduled = expectation(description: "Next focus alarm")
            center.afterAdd = { scheduled.fulfill() }
            var resumed = restored.model
            if onBreak { resumed.continueSession() } else { resumed.live.pauseOrResume() }
            restored.replace(resumed)
            await fulfillment(of: [scheduled], timeout: 2)
            XCTAssertEqual(center.promptCount, 1)
            XCTAssertEqual(center.scheduled?.soundName, "focus.wav")
        }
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
        XCTAssertEqual(center.scheduled?.soundName, "rest.wav")

        let muted = expectation(description: "Muting replaces just the reminder")
        center.afterAdd = { muted.fulfill() }
        var edited = restored.model
        edited.soundEnabled = false
        restored.replace(edited)
        await fulfillment(of: [muted], timeout: 2)
        XCTAssertEqual(center.added, [expected, expected])
        XCTAssertEqual(center.scheduled?.sound, false)
        XCTAssertEqual(restored.model.live, model.live)
        XCTAssertTrue(restored.model.remind)
        XCTAssertEqual(center.promptCount, 0)

        let nextCenter = TestReminderCenter()
        let reopened = Store(disk: disk, reminders: Reminders(center: nextCenter))
        let reinstalled = expectation(description: "Restored reminder stays silent")
        nextCenter.afterAdd = { reinstalled.fulfill() }
        reopened.setForeground(true)
        await fulfillment(of: [reinstalled], timeout: 2)
        XCTAssertEqual(nextCenter.scheduled, DeadlineReminder(deadline: expected, resting: true, sound: false))
        XCTAssertEqual(nextCenter.promptCount, 0)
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

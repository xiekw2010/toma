import XCTest
@testable import Toma

final class UpdateTests: XCTestCase {
    func testBusyUntilBothSessionAndFeedbackAreClosed() {
        var model = Model()
        func busy(_ editing: Bool = false) -> Bool {
            UpdateAvailability(model, editingReflection: editing).busy
        }
        XCTAssertFalse(busy())
        model.draft = "Write a note"
        XCTAssertTrue(busy())
        let start = Date.now
        model.startSession(at: start)
        XCTAssertTrue(busy())
        model.live.pauseOrResume(at: start.addingTimeInterval(20))
        XCTAssertTrue(busy())
        model.live.pauseOrResume(at: start.addingTimeInterval(30))
        model.live.takeBreak(at: start.addingTimeInterval(90))
        XCTAssertTrue(busy())
        model.continueSession(at: start.addingTimeInterval(120))
        model.discardRound(ifUnchanged: model.live, at: start.addingTimeInterval(140))
        XCTAssertTrue(busy())
        model.endSession(at: start.addingTimeInterval(150))
        XCTAssertTrue(busy(true))
        XCTAssertFalse(busy())
        model.storageWarning = "Full"
        XCTAssertTrue(busy())
    }

    func testReminderCoalescesAndDoesNotConfuseDownloadWithAvailability() {
        var reminder = UpdateReminder()
        XCTAssertFalse(reminder.pending)
        reminder.received(build: "11", ready: true)
        XCTAssertTrue(reminder.pending)
        reminder.acknowledge()
        reminder.received(build: "11", ready: false)
        XCTAssertTrue(reminder.ready)
        XCTAssertFalse(reminder.pending)
        reminder.clear()
        reminder.received(build: "11", ready: true)
        XCTAssertFalse(reminder.pending)
        reminder.received(build: "12", ready: false)
        XCTAssertTrue(reminder.pending)
        XCTAssertFalse(reminder.ready)
        reminder.clear()
        XCTAssertFalse(reminder.pending)
    }
}

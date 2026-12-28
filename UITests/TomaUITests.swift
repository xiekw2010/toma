import XCTest
#if os(iOS)
import UIKit
#endif

final class TomaUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    private func press(_ element: XCUIElement) {
        guard element.exists || element.waitForExistence(timeout: 8) else {
            XCTFail("Missing control: \(element)")
            return
        }
        #if os(macOS)
        let app = XCUIApplication()
        if app.state != .runningForeground { app.activate() }
        // A full month can fill a short Mac window. Scroll the calendar's
        // list only when the requested row is actually below its viewport.
        if element.identifier == "historyEntry" {
            let list = app.scrollViews.containing(.button, identifier: "historyEntry").firstMatch
            if list.exists && element.frame.midY > list.frame.maxY {
                list.scroll(byDeltaX: 0, deltaY: -list.frame.height)
            }
        }
        if !element.isHittable { app.activate() }
        #endif
        guard element.isHittable || element.wait(for: \.isHittable, toEqual: true, timeout: 5) else {
            XCTFail("Control obscured: \(element)")
            return
        }
        #if os(macOS)
        element.click()
        #else
        element.tap()
        #endif
    }

    @MainActor
    private func startSession(named name: String, animated: Bool = false, arguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-TomaUITest", UUID().uuidString] + arguments
        if animated { app.launchArguments.append("-TomaTestMotion") }
        #if os(iOS) && !targetEnvironment(simulator)
        // Allow a signed, isolated launch by devicectl if the physical
        // device isn't supported by Xcode's debugger launch service.
        if CommandLine.arguments.contains("-TomaExternalTestLaunch") {
            print("Waiting for isolated Toma launch")
            guard app.wait(for: .runningForeground, timeout: 30) else {
                XCTFail("Could not start the isolated demo")
                return app
            }
        } else {
            app.launch()
        }
        #else
        app.launch()
        #endif

        let field = app.textFields["focusName"]
        let start = app.buttons["startFocus"]
        XCTAssertTrue(field.waitForExistence(timeout: 15))
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        XCTAssertFalse(start.isEnabled)
        app.activate()
        press(field)
        #if os(macOS)
        if app.state != .runningForeground { app.activate(); press(field) }
        #endif
        field.typeText(name)
        XCTAssertTrue(start.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        if start.isHittable {
            press(start)
        } else {
            // A software keyboard can obscure the primary action on a small phone.
            field.typeText("\n")
        }
        XCTAssertTrue(app.staticTexts[name].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["pauseResume"].waitForExistence(timeout: 5))
        return app
    }

    @MainActor
    private func dismissFeedback(in app: XCUIApplication, closeWindow: Bool = false) {
        let button = app.buttons["feedbackDone"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 7))
        if closeWindow {
            #if os(macOS)
            app.typeKey("w", modifierFlags: .command)
            #else
            press(app.buttons["feedbackClose"])
            #endif
        } else {
            press(button)
        }
        XCTAssertTrue(button.waitForNonExistence(timeout: 5))
        #if os(macOS)
        // Closing the feedback window can return focus to another app.
        app.activate()
        #endif
    }

    @MainActor
    private func openTimeline(in app: XCUIApplication) {
        #if os(macOS)
        app.activate()
        press(app.staticTexts.matching(identifier: "时间轴").firstMatch)
        #else
        // iPad can present the same destination in its tab bar or sidebar.
        let tab = app.tabBars.buttons.matching(identifier: "时间轴").firstMatch
        press(tab.exists ? tab : app.descendants(matching: .any).matching(identifier: "时间轴").firstMatch)
        #endif
    }

    @MainActor
    private func finishAndOpenTimeline(in app: XCUIApplication) {
        press(app.buttons["finishSession"])
        dismissFeedback(in: app)
        XCTAssertTrue(app.textFields["focusName"].waitForExistence(timeout: 5))
        openTimeline(in: app)
    }

    @MainActor
    private func clearShortNote(_ note: XCUIElement, expecting text: String) {
        press(note)
        XCTAssertEqual(note.value as? String, text)
        #if os(macOS)
        note.typeKey("a", modifierFlags: .command)
        note.typeText(XCUIKeyboardKey.delete.rawValue)
        #else
        // Use the software keyboard throughout. Sending Command-A while the
        // sheet expands can switch keyboards and leave the old text unselected.
        note.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.15)).tap()
        note.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: text.count))
        #endif
        XCTAssertEqual(note.value as? String ?? "", "")
    }

    @MainActor
    func testFeedbackDefaultCloseEditAndClear() async throws {
        let app = startSession(named: "Read")
        try await Task.sleep(for: .milliseconds(1100))
        press(app.buttons["finishSession"])
        let neutral = app.buttons["feedback-neutral"].firstMatch
        XCTAssertTrue(neutral.waitForExistence(timeout: 8))
        #if os(macOS)
        let window = app.windows.containing(.button, identifier: "feedbackDone").firstMatch
        XCTAssertTrue(window.exists)
        let preview = XCTAttachment(screenshot: window.screenshot())
        #else
        let preview = XCTAttachment(screenshot: app.screenshot())
        #endif
        preview.name = "Session feedback"
        preview.lifetime = .keepAlways
        add(preview)
        dismissFeedback(in: app, closeWindow: true)
        openTimeline(in: app)
        let item = app.descendants(matching: .any).matching(identifier: "historyEntry").firstMatch
        press(item)
        let edit = app.buttons["editFeedback"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 6))
        XCTAssertEqual(edit.value as? String, "一般")
        press(edit)
        let focused = app.buttons["feedback-focused"].firstMatch
        press(focused)
        let note = app.textViews["feedbackNote"].firstMatch
        press(note)
        note.typeText("Review tomorrow")
        dismissFeedback(in: app)
        XCTAssertTrue(app.staticTexts["savedNote"].waitForExistence(timeout: 5))
        XCTAssertEqual(edit.value as? String, "专注")
        press(edit)
        clearShortNote(note, expecting: "Review tomorrow")
        note.typeText("Updated review")
        XCTAssertEqual(note.value as? String, "Updated review")
        dismissFeedback(in: app)
        XCTAssertTrue(app.staticTexts["savedNote"].waitForExistence(timeout: 5))
        press(edit)
        press(focused)
        clearShortNote(note, expecting: "Updated review")
        dismissFeedback(in: app)
        XCTAssertTrue(app.staticTexts["savedNote"].waitForNonExistence(timeout: 5))
        XCTAssertEqual(edit.value as? String, "未评价")
    }

    @MainActor
    func testDeadlinesShowReminderAndWaitForUser() {
        let app = XCUIApplication()
        for mode in ["focus", "rest"] {
            let rest = mode == "rest"
            app.launchArguments = ["-TomaUITest", UUID().uuidString, "-TomaDeadlineFixture", mode]
            app.launch()
            XCTAssertTrue(app.staticTexts["Deadline"].waitForExistence(timeout: 12))
            let banner = rest ? "休息时间已到，准备好后点「继续专注」" : "倒计时结束，专注仍在计时"
            XCTAssertTrue(app.staticTexts[banner].waitForExistence(timeout: 14))
            XCTAssertTrue(app.staticTexts[banner].waitForNonExistence(timeout: 6))
            XCTAssertTrue(app.staticTexts[rest ? "短休息" : "倒计时结束 · 继续专注"].exists)
            XCTAssertTrue(app.staticTexts["Deadline"].exists)
            if rest {
                XCTAssertFalse(app.buttons["pauseResume"].exists)
                press(app.buttons["continueSession"])
            }
            XCTAssertTrue(app.buttons["pauseResume"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.staticTexts["Deadline"].exists)
            press(app.buttons["finishSession"])
            dismissFeedback(in: app)
            XCTAssertTrue(app.textFields["focusName"].waitForExistence(timeout: 5))
            app.terminate()
        }
    }

    @MainActor
    func testTwoRoundsSaveOneSessionInTimeline() async throws {
        let name = "Review"
        let app = startSession(named: name)
        let pause = app.buttons["pauseResume"]
        press(pause)
        XCTAssertTrue(app.staticTexts["已暂停"].waitForExistence(timeout: 5))
        press(pause)
        XCTAssertTrue(app.staticTexts["专注中"].waitForExistence(timeout: 5))
        // A real second of effective focus is the minimum duration for a record.
        try await Task.sleep(for: .milliseconds(1100))
        press(app.buttons["takeBreak"])
        XCTAssertTrue(app.staticTexts["短休息"].waitForExistence(timeout: 5))
        press(app.buttons["continueSession"])
        XCTAssertTrue(pause.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts[name].exists)
        finishAndOpenTimeline(in: app)

        // Query specific identifiers. Some AppKit AXValue attributes are numbers.
        let items = app.descendants(matching: .any)
        let saved = items.matching(identifier: "historyEntry")
        XCTAssertTrue(saved.firstMatch.waitForExistence(timeout: 8))
        // A NavigationLink and its child share an identifier on iPad.
        // Assert the actual count in the section header instead of counting AX nodes.
        let count = items.matching(identifier: "sessionCount").firstMatch
        XCTAssertTrue(count.waitForExistence(timeout: 5))
        let text = [count.label, count.value as? String ?? ""]
        XCTAssertTrue(text.contains(where: { $0.contains("1 个事项") }), "\(text)")
        press(saved.firstMatch)
        XCTAssertTrue(app.staticTexts["完整番茄 0 个"].waitForExistence(timeout: 5)
                      || app.staticTexts["有效专注"].firstMatch.exists)
    }

    #if os(iOS)
    /// Full flow with a fresh, local-only store. No time manipulation or seeded entries.
    @MainActor
    func testFocusFromLaunchThroughReviewAndResume() async throws {
        let app = startSession(named: "Read a book", animated: true)
        let pause = app.buttons["pauseResume"]
        try await Task.sleep(for: .seconds(2))
        press(pause)
        XCTAssertTrue(app.staticTexts["已暂停"].waitForExistence(timeout: 5))
        press(pause)
        try await Task.sleep(for: .seconds(1))
        press(app.buttons["takeBreak"])
        XCTAssertTrue(app.staticTexts["短休息"].waitForExistence(timeout: 5))
        try await Task.sleep(for: .seconds(1))
        press(app.buttons["continueSession"])
        XCTAssertTrue(pause.waitForExistence(timeout: 5))
        try await Task.sleep(for: .seconds(2))
        press(app.buttons["finishSession"])
        press(app.buttons["feedback-focused"].firstMatch)
        let note = app.textViews["feedbackNote"].firstMatch
        press(note)
        note.typeText("Finished chapter one")
        dismissFeedback(in: app)
        openTimeline(in: app)
        let row = app.descendants(matching: .any).matching(identifier: "historyEntry").firstMatch
        press(row)
        XCTAssertTrue(app.staticTexts["savedNote"].waitForExistence(timeout: 6))
        press(app.buttons["library-pin"].firstMatch)
        press(app.buttons["library-continue"].firstMatch)
        XCTAssertTrue(pause.waitForExistence(timeout: 5))
        try await Task.sleep(for: .seconds(2))
        press(app.buttons["finishSession"])
        dismissFeedback(in: app)
        let stats = app.tabBars.buttons["统计"].firstMatch
        press(stats.exists ? stats : app.descendants(matching: .any).matching(identifier: "统计").firstMatch)
        try await Task.sleep(for: .seconds(2))
    }
    #endif

    #if os(macOS)
    @MainActor
    func testIdleTimelineOpensInMonthAndRespondsToNavigation() {
        let app = XCUIApplication()
        app.launchArguments = ["-TomaUITest", UUID().uuidString, "-TomaTestMotion"]
        app.launch()
        openTimeline(in: app)
        let month = app.staticTexts["timelineMonth"]
        XCTAssertTrue(month.waitForExistence(timeout: 6))
        let title = month.value as? String
        press(app.radioButtons["周"].firstMatch)
        XCTAssertTrue(month.waitForNonExistence(timeout: 4))
        press(app.radioButtons["月"].firstMatch)
        XCTAssertTrue(month.waitForExistence(timeout: 4))
        XCTAssertEqual(month.value as? String, title)
        let next = app.buttons["timelineNext"].firstMatch
        XCTAssertFalse(next.isEnabled)
        press(app.buttons["timelinePrevious"].firstMatch)
        XCTAssertTrue(next.wait(for: \.isEnabled, toEqual: true, timeout: 4))
        press(next)
        XCTAssertTrue(next.wait(for: \.isEnabled, toEqual: false, timeout: 4))
    }
    #endif

    @MainActor
    func testMonthWeekAndLiveTimeline() {
        let app = startSession(named: "Planning", animated: true)
        openTimeline(in: app)
        let today = app.buttons["calendarToday"].firstMatch
        XCTAssertTrue(today.waitForExistence(timeout: 6))
        let row = app.descendants(matching: .any).matching(identifier: "historyEntry").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        #if os(iOS)
        let calendar = XCTAttachment(screenshot: app.screenshot())
        calendar.name = "Today timeline"
        calendar.lifetime = .keepAlways
        add(calendar)
        #endif
        let next = app.buttons["timelineNext"].firstMatch
        XCTAssertFalse(next.isEnabled)
        press(app.buttons["timelinePrevious"].firstMatch)
        XCTAssertTrue(next.wait(for: \.isEnabled, toEqual: true, timeout: 4))
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
        press(next)
        let jump = app.buttons["今天"].firstMatch
        if jump.isEnabled { press(jump) }
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        #if os(iOS)
        let picker = app.segmentedControls["calendarMode"].firstMatch
        press(picker.buttons["周"])
        XCTAssertTrue(today.waitForNonExistence(timeout: 4))
        press(picker.buttons["月"])
        XCTAssertTrue(today.waitForExistence(timeout: 4))
        // Two taps within one transition must advance twice. The header
        // remains interactive even while a new month is animating in.
        app.buttons["timelinePrevious"].firstMatch.doubleTap()
        XCTAssertTrue(next.wait(for: \.isEnabled, toEqual: true, timeout: 4))
        press(next)
        XCTAssertTrue(next.isEnabled)
        press(next)
        XCTAssertTrue(next.wait(for: \.isEnabled, toEqual: false, timeout: 4))
        if jump.isEnabled { press(jump) }
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        #endif
        let event = app.buttons["calendarVisit"].firstMatch
        press(event.exists ? event : row)
        XCTAssertTrue(app.buttons["liveVisitRow"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["editFeedback"].firstMatch.exists)
        XCTAssertFalse(app.buttons["deleteVisit"].firstMatch.exists)
    }

    @MainActor
    func testPinAndResumeSingleSessionAfterRelaunch() async throws {
        let app = startSession(named: "Research", animated: true)
        try await Task.sleep(for: .milliseconds(1100))
        finishAndOpenTimeline(in: app)
        let items = app.descendants(matching: .any)
        let row = items.matching(identifier: "historyEntry").firstMatch
        press(row)
        let pin = app.buttons["library-pin"].firstMatch
        press(pin)
        press(app.buttons["library-continue"].firstMatch)
        XCTAssertTrue(app.buttons["pauseResume"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Research"].firstMatch.exists)
        try await Task.sleep(for: .milliseconds(1100))
        press(app.buttons["finishSession"])
        dismissFeedback(in: app)

        // Same isolated store. Both visits and the pin must survive relaunch.
        app.terminate()
        app.launch()
        XCTAssertTrue(app.textFields["focusName"].waitForExistence(timeout: 12))
        openTimeline(in: app)
        let count = items.matching(identifier: "sessionCount").firstMatch
        XCTAssertTrue(count.waitForExistence(timeout: 5))
        XCTAssertTrue([count.label, count.value as? String ?? ""].contains { $0.contains("1 个事项") })
        #if os(iOS)
        let calendar = XCTAttachment(screenshot: app.screenshot())
        calendar.name = "Timeline month"
        calendar.lifetime = .keepAlways
        add(calendar)
        #endif
        let today = app.buttons["calendarToday"].firstMatch
        XCTAssertTrue(today.waitForExistence(timeout: 5), app.buttons.allElementsBoundByIndex.map(\.identifier).description)
        XCTAssertTrue(today.isSelected)
        press(row)
        XCTAssertTrue(pin.waitForExistence(timeout: 5))
        XCTAssertTrue(pin.value as? String == "已置顶" || pin.label == "取消置顶")
        let visits = app.buttons.matching(identifier: "visitRow")
        let second = visits.element(boundBy: 1)
        XCTAssertTrue(second.waitForExistence(timeout: 6))
        XCTAssertEqual(visits.count, 2)

        // Timeline opens the newest visit. Expanding its neighbour must leave it in place.
        let reviews = app.buttons.matching(identifier: "editFeedback")
        XCTAssertTrue(reviews.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(reviews.count, 1)
        // A single button gets the full list cell hit area until the edit and
        // delete controls appear. Compare the visual centre, not the hit inset.
        let originalY = second.frame.midY
        XCTAssertLessThan(reviews.firstMatch.frame.maxY, second.frame.minY)

        press(second)
        let secondReview = reviews.element(boundBy: 1)
        XCTAssertTrue(secondReview.waitForExistence(timeout: 5))
        XCTAssertEqual(reviews.count, 2)
        XCTAssertEqual(second.frame.midY, originalY, accuracy: 1)
        XCTAssertGreaterThan(secondReview.frame.minY, second.frame.maxY)

        press(second)
        XCTAssertTrue(secondReview.waitForNonExistence(timeout: 5))
        XCTAssertEqual(reviews.count, 1)
        XCTAssertLessThan(reviews.firstMatch.frame.maxY, second.frame.minY)
        XCTAssertEqual(second.frame.midY, originalY, accuracy: 1)

        press(app.buttons["library-continue"].firstMatch)
        XCTAssertTrue(app.buttons["pauseResume"].waitForExistence(timeout: 5))
        openTimeline(in: app)
        let live = app.buttons["liveVisitRow"].firstMatch
        if !live.exists && row.waitForExistence(timeout: 3) { press(row) }
        XCTAssertTrue(live.waitForExistence(timeout: 5))
        XCTAssertLessThan(live.frame.minY, visits.firstMatch.frame.minY)
        XCTAssertEqual(visits.count, 2)
    }

    @MainActor
    private func requestTimelineDeletion(in app: XCUIApplication) -> XCUIElement {
        finishAndOpenTimeline(in: app)
        let entry = app.descendants(matching: .any).matching(identifier: "historyEntry").firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 8))
        #if os(macOS)
        app.activate()
        guard entry.wait(for: \.isHittable, toEqual: true, timeout: 5) else {
            XCTFail("The timeline is obscured.")
            return entry
        }
        entry.rightClick()
        press(app.menuItems["删除事项…"].firstMatch)
        #else
        entry.swipeLeft()
        press(app.buttons["删除"].firstMatch)
        #endif
        return entry
    }

    @MainActor
    private func respondToDeletion(in app: XCUIApplication, with title: String) {
        #if os(macOS)
        // The app-level button query can pick the Touch Bar instead of the sheet.
        press(app.windows.buttons[title].firstMatch)
        #else
        press(app.alerts.buttons[title].firstMatch)
        #endif
    }

    @MainActor
    func testDeleteDirectlyFromTimeline() async throws {
        let app = startSession(named: "Draft")
        try await Task.sleep(for: .milliseconds(1100))
        let entry = requestTimelineDeletion(in: app)
        respondToDeletion(in: app, with: "删除")
        XCTAssertTrue(app.staticTexts["当天没有专注记录"].waitForExistence(timeout: 5))
        XCTAssertFalse(entry.exists)
    }

    @MainActor
    func testCancelTimelineDeletionThenDeleteFromDetail() async throws {
        let app = startSession(named: "Draft")
        try await Task.sleep(for: .milliseconds(1100))
        let entry = requestTimelineDeletion(in: app)
        respondToDeletion(in: app, with: "取消")
        XCTAssertTrue(entry.waitForExistence(timeout: 5))

        press(entry)
        press(app.buttons["deleteSession"])
        respondToDeletion(in: app, with: "删除")
        XCTAssertTrue(app.staticTexts["当天没有专注记录"].waitForExistence(timeout: 5))
        XCTAssertFalse(entry.exists)
    }

    @MainActor
    func testPausedSessionSurvivesRelaunch() {
        let name = "Draft"
        let app = startSession(named: name)
        press(app.buttons["pauseResume"])
        XCTAssertTrue(app.staticTexts["已暂停"].waitForExistence(timeout: 5))

        // Reuse the same launch arguments to reopen this test's local store.
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["已暂停"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts[name].exists)
        XCTAssertFalse(app.textFields["focusName"].exists)
        press(app.buttons["pauseResume"])
        XCTAssertTrue(app.staticTexts["专注中"].waitForExistence(timeout: 5))
        press(app.buttons["finishSession"])
        dismissFeedback(in: app)
        XCTAssertTrue(app.textFields["focusName"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testDurationChangesAndStatisticsAndSettings() {
        let app = XCUIApplication()
        app.launchArguments = ["-TomaUITest", UUID().uuidString, "-TomaTestMotion"]
        app.launch()
        app.activate()
        let duration = app.buttons["changeDuration"]
        XCTAssertTrue(duration.waitForExistence(timeout: 15))
        press(duration)
        XCTAssertTrue(app.staticTexts["25"].waitForExistence(timeout: 5))
        press(app.buttons["增加 5 分钟"])
        XCTAssertTrue(app.staticTexts["30"].waitForExistence(timeout: 5))
        press(app.buttons["减少 5 分钟"])
        XCTAssertTrue(app.staticTexts["25"].waitForExistence(timeout: 5))
        press(app.buttons["增加 5 分钟"])
        press(app.buttons["完成"])
        XCTAssertTrue(duration.wait(for: \.isHittable, toEqual: true, timeout: 5))

        func navigate(to page: String) {
            #if os(macOS)
            let label = app.staticTexts.matching(identifier: page).firstMatch
            press(label.exists ? label : app.buttons[page].firstMatch)
            #else
            let tab = app.tabBars.buttons.matching(identifier: page).firstMatch
            press(tab.exists ? tab : app.descendants(matching: .any).matching(identifier: page).firstMatch)
            #endif
        }
        navigate(to: "统计")
        XCTAssertTrue(app.staticTexts["有效专注"].waitForExistence(timeout: 5))
        navigate(to: "设置")
        let settings = app.descendants(matching: .any)
        let interval = settings.matching(identifier: "minutesPreference")
        XCTAssertTrue(interval.firstMatch.waitForExistence(timeout: 5))
    }

    #if os(iOS)
    @MainActor
    func testPhoneSessionsTodayOpensStatsAndHidesInSearch() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
        let app = XCUIApplication()
        app.launchArguments = ["-TomaUITest", UUID().uuidString]
        app.launch()

        let sessions = app.tabBars.buttons["事项"].firstMatch
        let today = app.buttons["library-today"].firstMatch
        press(sessions)
        press(today)
        XCTAssertTrue(app.staticTexts["有效专注"].firstMatch.waitForExistence(timeout: 5))
        press(sessions)
        XCTAssertTrue(today.wait(for: \.isHittable, toEqual: true, timeout: 5))

        let search = app.searchFields.firstMatch
        if !search.exists || !search.isHittable { app.swipeDown() }
        press(search)
        search.typeText("Read")
        XCTAssertTrue(today.waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testPhoneSessionRowUsesEditedDurationAndResumes() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
        let app = XCUIApplication()
        // End the fixture during its break to get a saved 25-minute session.
        app.launchArguments = ["-TomaUITest", UUID().uuidString, "-TomaDeadlineFixture", "rest"]
        app.launch()
        press(app.buttons["finishSession"])
        dismissFeedback(in: app)
        press(app.tabBars.buttons["事项"].firstMatch)

        let recent = app.buttons["最近"].firstMatch
        if recent.exists && recent.value as? String == "已折叠" { press(recent) }
        let play = app.buttons["library-play"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        XCTAssertTrue(play.label.contains("Deadline"))
        XCTAssertEqual(play.value as? String, "25 分钟")

        press(app.buttons["library-row"].firstMatch)
        press(app.buttons["library-more"].firstMatch)
        press(app.buttons["library-focus-duration"].firstMatch)
        press(app.buttons["增加 5 分钟"])
        let save = app.buttons["focus-duration-save"].firstMatch
        press(save)
        XCTAssertTrue(save.waitForNonExistence(timeout: 5))
        press(app.navigationBars.buttons.firstMatch)

        XCTAssertTrue(play.waitForExistence(timeout: 5))
        XCTAssertEqual(play.value as? String, "30 分钟")
        press(play)
        XCTAssertTrue(app.buttons["pauseResume"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Deadline"].firstMatch.exists)
    }

    @MainActor
    func testSessionDurationFromDetailAndRoundMenu() async throws {
        let app = startSession(named: "Research")
        try await Task.sleep(for: .milliseconds(1100))
        finishAndOpenTimeline(in: app)
        press(app.descendants(matching: .any).matching(identifier: "historyEntry").firstMatch)

        func editDuration(in menu: String, expecting minutes: Int) {
            press(app.buttons[menu].firstMatch)
            press(app.buttons["library-focus-duration"].firstMatch)
            XCTAssertTrue(app.staticTexts["\(minutes)"].firstMatch.waitForExistence(timeout: 5))
        }

        editDuration(in: "library-more", expecting: 25)
        press(app.buttons["增加 5 分钟"])
        press(app.buttons["focus-duration-save"])
        press(app.buttons["library-continue"].firstMatch)
        editDuration(in: "roundOptions", expecting: 30)
        press(app.buttons["减少 5 分钟"])
        press(app.buttons["focus-duration-cancel"])
        press(app.buttons["roundOptions"].firstMatch)
        press(app.buttons["增加 5 分钟"].firstMatch)
        editDuration(in: "roundOptions", expecting: 30)
        press(app.buttons["focus-duration-cancel"])
    }

    @MainActor
    func testLanguageMenuChangesLiveAndSurvivesRelaunch() {
        let app = XCUIApplication()
        app.launchArguments = ["-TomaUITest", UUID().uuidString, "-TomaSystemLanguage",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        func navigate(_ title: String) {
            let tab = app.tabBars.buttons[title].firstMatch
            press(tab.exists ? tab : app.descendants(matching: .any).matching(identifier: title).firstMatch)
        }
        func choose(_ language: String) {
            let picker = app.descendants(matching: .any).matching(identifier: "languagePreference").firstMatch
            press(picker)
            press(app.buttons[language].firstMatch)
        }
        navigate("Settings")
        choose("简体中文")
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "时间轴").firstMatch.waitForExistence(timeout: 6))
        app.terminate()
        app.launch()
        navigate("设置")
        choose("English")
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "Timeline").firstMatch.waitForExistence(timeout: 6))
        choose("System")
        navigate("Focus")
        XCTAssertTrue(app.textFields["focusName"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testAppearanceSelectionSurvivesRelaunchAndReturnsToSystem() {
        let app = XCUIApplication()
        app.launchArguments = ["-TomaUITest", UUID().uuidString]
        func openSettings() {
            app.launch()
            let tab = app.tabBars.buttons["设置"].firstMatch
            press(tab.exists ? tab : app.descendants(matching: .any).matching(identifier: "设置").firstMatch)
        }
        let control = app.segmentedControls["appearancePreference"]
        func check(_ title: String) {
            let button = control.buttons[title]
            XCTAssertTrue(button.wait(for: \.isSelected, toEqual: true, timeout: 5))
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "外观-\(title)"
            shot.lifetime = .keepAlways
            add(shot)
        }
        openSettings()
        check("跟随系统")
        press(control.buttons["浅色"])
        check("浅色")
        press(control.buttons["跟随系统"])
        check("跟随系统")
        press(control.buttons["深色"])
        check("深色")
        app.terminate()
        openSettings()
        check("深色")
        press(control.buttons["跟随系统"])
        check("跟随系统")
    }
    #endif

    #if os(macOS)
    @MainActor
    func testDiscardSubmenuStaysOpenAcrossCountdownTicks() async throws {
        let app = startSession(named: "T1", animated: true, arguments: ["-TomaTestTray"])
        let tray = app.descendants(matching: .statusItem).matching(NSPredicate(
            format: "title CONTAINS 'T1' OR label CONTAINS 'T1'"
        )).firstMatch
        XCTAssertTrue(tray.waitForExistence(timeout: 8))
        let trigger = tray.isHittable ? tray : app.buttons["testTray"]
        trigger.click()
        let discard = app.menuItems["放弃本轮"]
        XCTAssertTrue(discard.wait(for: \.isHittable, toEqual: true, timeout: 5))
        discard.hover()
        let confirm = app.menuItems["仅放弃本轮，保留事项"]
        XCTAssertTrue(confirm.wait(for: \.isHittable, toEqual: true, timeout: 5))
        let initial = tray.title + tray.label
        let statusFrame = tray.frame
        let frame = discard.frame
        let confirmFrame = confirm.frame
        try await Task.sleep(for: .seconds(2.5))
        XCTAssertNotEqual(tray.title + tray.label, initial, "Countdown should advance with a submenu open.")
        XCTAssertEqual(tray.frame, statusFrame)
        XCTAssertEqual(discard.frame, frame)
        XCTAssertEqual(confirm.frame, confirmFrame)
        XCTAssertTrue(confirm.isHittable, "The submenu closed without moving the pointer.")
        confirm.click()
        XCTAssertTrue(app.buttons["continueSession"].waitForExistence(timeout: 5))
        XCTAssertTrue(tray.title.contains("待继续") || tray.label.contains("待继续"))
    }

    @MainActor
    func testMenuBarCountdownAndSessionControls() async throws {
        let name = "Reading"
        let app = startSession(named: name, animated: true, arguments: ["-TomaTestTray"])
        let tray = app.descendants(matching: .statusItem).matching(NSPredicate(
            format: "title CONTAINS %@ OR label CONTAINS %@", name, name
        )).firstMatch
        XCTAssertTrue(tray.waitForExistence(timeout: 8))

        // A status item can expose its text as AXTitle or AXDescription.
        func secondsRemaining() -> Int? {
            for text in [tray.title, tray.label, tray.value as? String ?? ""] {
                for token in text.split(whereSeparator: \.isWhitespace) {
                    let parts = token.split(separator: ":")
                    if parts.count == 2, let minutes = Int(parts[0]), let seconds = Int(parts[1]) {
                        return minutes * 60 + seconds
                    }
                }
            }
            return nil
        }
        let initial = try XCTUnwrap(secondsRemaining())
        try await Task.sleep(for: .seconds(2))
        let later = try XCTUnwrap(secondsRemaining())
        XCTAssertLessThan(later, initial)

        // Exercise a first-level item across several ticks. Even when the
        // status item is in overflow, use the same native menu, not a shortcut.
        func perform(_ title: String, ticking: Bool) async throws {
            let trigger = tray.isHittable ? tray : app.buttons["testTray"]
            trigger.click()
            let action = app.menuItems[title]
            XCTAssertTrue(action.wait(for: \.isHittable, toEqual: true, timeout: 5))
            action.hover()
            let shown = try XCTUnwrap(secondsRemaining())
            let statusFrame = tray.frame
            let itemFrame = action.frame
            try await Task.sleep(for: .seconds(2.5))
            let after = try XCTUnwrap(secondsRemaining())
            if ticking {
                XCTAssertLessThan(after, shown)
            } else {
                XCTAssertEqual(after, shown)
            }
            XCTAssertEqual(tray.frame, statusFrame)
            XCTAssertEqual(action.frame, itemFrame)
            XCTAssertTrue(action.isHittable)
            action.click()
        }
        try await perform("暂停计时", ticking: true)
        XCTAssertTrue(app.staticTexts["已暂停"].waitForExistence(timeout: 5))
        XCTAssertTrue((tray.title + tray.label).contains("暂停"))
        let paused = try XCTUnwrap(secondsRemaining())
        XCTAssertLessThanOrEqual(paused, later - 2, "Opening the menu must not pause the actual timer.")
        try await Task.sleep(for: .seconds(2))
        XCTAssertEqual(secondsRemaining(), paused)
        try await perform("继续计时", ticking: false)
        XCTAssertTrue(app.staticTexts["专注中"].waitForExistence(timeout: 5))
        XCTAssertFalse((tray.title + tray.label).contains("暂停"))
        try await Task.sleep(for: .seconds(2))
        XCTAssertLessThan(try XCTUnwrap(secondsRemaining()), paused)
        try await perform("结束专注", ticking: true)
        dismissFeedback(in: app)
        XCTAssertTrue(app.textFields["focusName"].waitForExistence(timeout: 5))
    }
    #endif
}

import XCTest

final class TomaUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    private func press(_ element: XCUIElement) {
        if !element.exists { XCTAssertTrue(element.waitForExistence(timeout: 8)) }
        if !element.isHittable { XCTAssertTrue(element.wait(for: \.isHittable, toEqual: true, timeout: 5)) }
        #if os(macOS)
        element.click()
        #else
        element.tap()
        #endif
    }

    @MainActor
    private func startSession(named name: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-TomaUITest", UUID().uuidString]
        app.launch()

        let field = app.textFields["focusName"]
        let start = app.buttons["startFocus"]
        XCTAssertTrue(field.waitForExistence(timeout: 15))
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        XCTAssertFalse(start.isEnabled)
        app.activate()
        press(field)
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
    }

    @MainActor
    private func openTimeline(in app: XCUIApplication) {
        #if os(macOS)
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
            let banner = rest ? "休息时间已到，准备好后点「继续 Session」" : "已达目标，专注仍在计时"
            XCTAssertTrue(app.staticTexts[banner].waitForExistence(timeout: 14))
            XCTAssertTrue(app.staticTexts[banner].waitForNonExistence(timeout: 6))
            XCTAssertTrue(app.staticTexts[rest ? "短休息" : "已达目标 · 继续专注"].exists)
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
        XCTAssertTrue(text.contains(where: { $0.contains("1 个 Session") }), "\(text)")
        press(saved.firstMatch)
        XCTAssertTrue(app.staticTexts["完整番茄 0 个"].waitForExistence(timeout: 5)
                      || app.staticTexts["有效专注"].firstMatch.exists)
    }

    @MainActor
    private func requestTimelineDeletion(in app: XCUIApplication) -> XCUIElement {
        finishAndOpenTimeline(in: app)
        let entry = app.descendants(matching: .any).matching(identifier: "historyEntry").firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 8))
        #if os(macOS)
        entry.rightClick()
        press(app.menuItems["删除 Session…"].firstMatch)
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
        app.launchArguments = ["-TomaUITest", UUID().uuidString]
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
            press(app.staticTexts.matching(identifier: page).firstMatch)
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
    func testMenuBarCountdownAndSessionControls() async throws {
        let name = "Reading"
        let app = startSession(named: name)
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

        // macOS can put an extra in overflow or on another display. Keep
        // validating the live extra and menu availability in that case.
        let visible = tray.isHittable
        func perform(_ title: String, windowButton: String) {
            if visible {
                press(tray)
                press(app.menuItems[title])
            } else {
                let action = app.menuItems[title]
                XCTAssertTrue(action.waitForExistence(timeout: 5))
                XCTAssertTrue(action.isEnabled)
                press(app.buttons[windowButton])
            }
        }
        perform("暂停计时", windowButton: "pauseResume")
        XCTAssertTrue(app.staticTexts["已暂停"].waitForExistence(timeout: 5))
        XCTAssertTrue(tray.title.contains("暂停"))
        let paused = try XCTUnwrap(secondsRemaining())
        try await Task.sleep(for: .seconds(2))
        XCTAssertEqual(secondsRemaining(), paused)
        perform("继续计时", windowButton: "pauseResume")
        XCTAssertTrue(app.staticTexts["专注中"].waitForExistence(timeout: 5))
        XCTAssertFalse(tray.title.contains("暂停"))
        perform("结束 Session", windowButton: "finishSession")
        dismissFeedback(in: app)
        XCTAssertTrue(app.textFields["focusName"].waitForExistence(timeout: 5))
    }
    #endif
}

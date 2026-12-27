import Foundation
import XCTest
#if os(macOS)
import AppKit
import SwiftUI
#endif
@testable import Toma

final class SessionTests: XCTestCase {
    private let zero = Date(timeIntervalSince1970: 1_800_000_000)

    private func at(_ seconds: TimeInterval) -> Date {
        zero.addingTimeInterval(seconds)
    }

    func testTimelineUsesNumericDaysAndZeroPaddedLocalTimes() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "zh_CN")
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let date = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2026, month: 12, day: 21, hour: 7, minute: 7, second: 22)))
        let week = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: date) }
        XCTAssertEqual(week.map { TimelineFormat.day($0, in: calendar) }, ["21","22","23","24","25","26","27"])
        let entry = Entry(name: "看 app", date: date, spans: [Span(.work, 4718)], completed: 1)
        XCTAssertEqual(TimelineFormat.clock(date, in: calendar), "07:07")
        XCTAssertEqual(TimelineFormat.clock(date, in: calendar, seconds: true), "07:07:22")
        XCTAssertEqual(TimelineFormat.endLabel(for: entry, in: calendar), "08:26")
        XCTAssertEqual(duration(entry.seconds), "1 小时 18 分 38 秒")
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        XCTAssertEqual(TimelineFormat.clock(date, in: calendar), "23:07")
    }

    func testTimelinePreservesSecondsAndMarksMidnight() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US")
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let date = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2026, month: 12, day: 31, hour: 23, minute: 59, second: 57)))
        let entry = Entry(name: "跨年", date: date, spans: [Span(.work, 8)], completed: 0)
        XCTAssertEqual(TimelineFormat.clock(date, in: calendar, seconds: true), "23:59:57")
        XCTAssertEqual(TimelineFormat.endLabel(for: entry, in: calendar), "次日 00:00:05")
        XCTAssertEqual(TimelineFormat.day(entry.end, in: calendar), "1")
        let long = Entry(name: "跨日", date: date, spans: [Span(.work, 305)], completed: 0)
        XCTAssertEqual(TimelineFormat.endLabel(for: long, in: calendar), "次日 00:05")
    }

    private func running(target: Int = 25) -> Session {
        Session(phase: .running, name: "  家庭学习  ", origin: zero, anchor: zero, target: target)
    }

    #if os(macOS)
    @MainActor
    func testTrayTicksDuringTrackingWithoutReplacingMenuItems() throws {
        let url = URL.temporaryDirectory.appendingPathComponent("tray-\(UUID()).plist")
        let store = Store(disk: DiskStore(url: url))
        let button = NSButton(frame: .zero)
        let tray = Tray(store: store, button: button, openWindow: EnvironmentValues().openWindow)
        var model = store.model
        model.draft = "小模型训练"
        model.startSession()
        store.replace(model)
        let menu = tray.menu
        tray.menuNeedsUpdate(menu)
        tray.menuWillOpen(menu)
        let row = try XCTUnwrap(menu.item(at: 0)?.view)
        let label = try XCTUnwrap(row.subviews.first as? NSTextField)
        let pause = try XCTUnwrap(menu.item(withTitle: "暂停计时"))
        let discard = try XCTUnwrap(menu.item(withTitle: "放弃本轮")?.submenu)
        let confirm = try XCTUnwrap(discard.item(at: 0))
        let original = menu.items
        let frame = row.frame
        let initial = button.image?.accessibilityDescription
        let deadline = Date(timeIntervalSinceNow: 2.5)
        while initial == button.image?.accessibilityDescription, Date.now < deadline {
            guard RunLoop.main.run(mode: .eventTracking, before: deadline) else { break }
        }
        XCTAssertNotEqual(button.image?.accessibilityDescription, initial)
        for seconds in [9, 10, 59, 60, 1499, 1500, 5099, 5100] {
            let date = model.live.origin.addingTimeInterval(Double(seconds))
            tray.refresh(at: date)
            XCTAssertEqual(button.image?.accessibilityDescription, "小模型训练  \(model.live.timer(date))")
            XCTAssertEqual(label.stringValue, "今日专注  \(duration(model.todayTotals(at: date).seconds))")
            XCTAssertEqual(row.frame, frame)
            XCTAssertEqual(menu.items.map(ObjectIdentifier.init), original.map(ObjectIdentifier.init))
            XCTAssertTrue(menu.item(at: 0)?.view === row)
            XCTAssertTrue(menu.item(withTitle: "放弃本轮")?.submenu?.item(at: 0) === confirm)
        }
        tray.menuDidClose(menu)
        XCTAssertTrue(pause.target === tray)
        _ = tray.perform(try XCTUnwrap(pause.action), with: pause)
        XCTAssertEqual(store.model.live.phase, .paused)
        // An old submenu command must not affect the now-paused session.
        _ = tray.perform(try XCTUnwrap(confirm.action), with: confirm)
        XCTAssertEqual(store.model.live.phase, .paused)
        tray.menuNeedsUpdate(menu)
        let resume = try XCTUnwrap(menu.item(withTitle: "继续计时"))
        _ = tray.perform(try XCTUnwrap(resume.action), with: resume)
        XCTAssertEqual(store.model.live.phase, .running)
    }

    @MainActor
    func testTrayUsesCurrentCommandsOnEachOpening() throws {
        let url = URL.temporaryDirectory.appendingPathComponent("tray-\(UUID()).plist")
        let store = Store(disk: DiskStore(url: url))
        let button = NSButton(frame: .zero)
        let tray = Tray(store: store, button: button, openWindow: EnvironmentValues().openWindow)
        let menu = tray.menu
        func choose(_ title: String, in group: NSMenu) throws {
            let item = try XCTUnwrap(group.item(withTitle: title))
            XCTAssertTrue(item.isEnabled)
            _ = tray.perform(try XCTUnwrap(item.action), with: item)
            tray.menuNeedsUpdate(menu)
        }
        tray.menuNeedsUpdate(menu)
        XCTAssertNotNil(menu.item(withTitle: "新建专注"))
        var model = store.model
        model.showFeedback = false
        model.draft = "写作"
        model.startSession(at: .now.addingTimeInterval(-120))
        store.replace(model)
        tray.menuNeedsUpdate(menu)
        try choose("增加 5 分钟", in: menu)
        XCTAssertEqual(store.model.live.target, 30)
        try choose("减少 5 分钟", in: menu)
        XCTAssertEqual(store.model.live.target, 25)
        try choose("休息", in: menu)
        XCTAssertTrue(store.model.live.resting)
        XCTAssertFalse(try XCTUnwrap(menu.item(withTitle: "增加 5 分钟")).isEnabled)
        XCTAssertFalse(try XCTUnwrap(menu.item(withTitle: "放弃本轮")).isEnabled)
        store.setFocusMinutes(40, for: model.live.sessionID)
        XCTAssertEqual(store.model.live.goal, 300)
        try choose("继续专注", in: menu)
        XCTAssertEqual(store.model.live.target, 40)
        try choose("增加 5 分钟", in: menu)
        XCTAssertEqual(store.model.live.target, 45)
        let discard = try XCTUnwrap(menu.item(withTitle: "放弃本轮")?.submenu)
        try choose("仅放弃本轮，保留事项", in: discard)
        XCTAssertEqual(store.model.live.phase, .retry)
        XCTAssertTrue(try XCTUnwrap(button.image?.accessibilityDescription).contains("40:00"))
        store.setFocusMinutes(50, for: model.live.sessionID)
        XCTAssertTrue(try XCTUnwrap(button.image?.accessibilityDescription).contains("50:00"))
        try choose("重新开始本轮", in: menu)
        XCTAssertEqual(store.model.live.phase, .running)
        XCTAssertEqual(store.model.live.target, 50)
        try choose("结束专注", in: menu)
        XCTAssertTrue(store.model.live.idle)
        let recent = try XCTUnwrap(menu.item(withTitle: "最近专注")?.submenu)
        try choose("写作", in: recent)
        XCTAssertEqual(store.model.live.sessionID, model.live.sessionID)
        XCTAssertEqual(store.model.live.phase, .running)
        XCTAssertEqual(store.model.live.target, 50)
    }

    @MainActor
    func testTrayKeepsItsWidthAcrossDigitsHoursAndOvertime() {
        for minutes in [25, 60, 90] {
            let session = Session(phase: .running, name: "小模型训练", origin: zero, target: minutes)
            let width = TrayLabel.image(for: session, date: zero).size.width
            let times: [TimeInterval] = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 60, 1801, session.goal - 1,
                                         session.goal, session.goal + 1, session.goal + 3599, session.goal + 3600]
            for second in times {
                let image = TrayLabel.image(for: session, date: at(second))
                XCTAssertEqual(image.size.width, width, "\(minutes) minutes, \(second) seconds elapsed")
                XCTAssertEqual(image.accessibilityDescription, "小模型训练  \(session.timer(at(second)))")
            }
        }
    }

    @MainActor
    func testTrayDrawsProgressBeforeFirstQuarter() throws {
        let session = Session(phase: .running, name: "新规划", origin: zero)
        let early = TrayLabel.image(for: session, date: at(159))
        XCTAssertTrue(early.isTemplate)
        XCTAssertEqual(early.accessibilityDescription, "新规划  22:21")
        XCTAssertEqual(TrayLabel.progress(for: session, date: at(159)), 0.106, accuracy: 0.00001)
        XCTAssertEqual(early.size, TrayLabel.image(for: session, date: at(162)).size)

        // Sample the tomato's interior, below the leaves. Bitmap rows start at the top.
        func fill(_ image: NSImage) throws -> CGFloat {
            let pixels = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation)))
            let scale = CGFloat(pixels.pixelsWide) / image.size.width
            let x = CGFloat(pixels.pixelsWide) - 7.5 * scale
            let y = CGFloat(pixels.pixelsHigh) - 8 * scale
            let radius = 4 * scale
            var ink: CGFloat = 0
            for row in 0..<pixels.pixelsHigh {
                for col in Int(x - radius)..<Int(x + radius) {
                    if hypot(CGFloat(col) + 0.5 - x, CGFloat(row) + 0.5 - y) < radius {
                        ink += try XCTUnwrap(pixels.colorAt(x: col, y: row)).alphaComponent
                    }
                }
            }
            return ink
        }
        let full = try fill(TrayLabel.image(for: session, date: at(1500)))
        XCTAssertGreaterThan(full, 0)
        XCTAssertEqual(try fill(TrayLabel.image(for: session, date: zero)), 0, accuracy: 0.01)
        XCTAssertEqual(try fill(early) / full, 0.106, accuracy: 0.03)
        XCTAssertEqual(try fill(TrayLabel.image(for: session, date: at(750))) / full, 0.5, accuracy: 0.03)
    }

    @MainActor
    func testTrayStateIconsAndBreakFill() throws {
        // Compare only the template mask at the right edge, independent of the changing title.
        func icon(_ image: NSImage) throws -> [CGFloat] {
            XCTAssertTrue(image.isTemplate)
            let pixels = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation)))
            let width = Int(15 * CGFloat(pixels.pixelsWide) / image.size.width)
            var alpha: [CGFloat] = []
            for row in 0..<pixels.pixelsHigh {
                for col in (pixels.pixelsWide - width)..<pixels.pixelsWide {
                    alpha.append(try XCTUnwrap(pixels.colorAt(x: col, y: row)).alphaComponent)
                }
            }
            return alpha
        }

        let idle = TrayLabel.image(for: Session(), date: zero)
        XCTAssertEqual(idle.accessibilityDescription, "Toma")
        XCTAssertEqual(idle.size, NSSize(width: 15, height: 20))
        var session = running()
        let clock = try icon(idle)
        let empty = try icon(TrayLabel.image(for: session, date: zero))
        let full = try icon(TrayLabel.image(for: session, date: at(1500)))
        XCTAssertGreaterThan(clock.reduce(0, +), empty.reduce(0, +))
        XCTAssertEqual(try icon(TrayLabel.image(for: session, date: at(1545))), full)
        session.pauseOrResume(at: at(750))
        let paused = try icon(TrayLabel.image(for: session, date: at(750)))
        XCTAssertEqual(try icon(TrayLabel.image(for: session, date: at(900))), paused)
        session.takeBreak(at: at(900))
        let cup = try icon(TrayLabel.image(for: session, date: at(900)))
        let halfCup = try icon(TrayLabel.image(for: session, date: at(1050)))
        let fullCup = try icon(TrayLabel.image(for: session, date: at(1200)))
        XCTAssertEqual(Set([clock, empty, full, paused, cup]).count, 5)
        XCTAssertLessThan(cup.reduce(0, +), halfCup.reduce(0, +))
        XCTAssertLessThan(halfCup.reduce(0, +), fullCup.reduce(0, +))
        session.start(at: at(1250))
        XCTAssertEqual(try icon(TrayLabel.image(for: session, date: at(1250))), empty)
        session.discard(at: at(1300))
        XCTAssertEqual(try icon(TrayLabel.image(for: session, date: at(1300))), clock)
    }

    @MainActor
    func testTrayTracksCurrentRoundPauseAndRest() {
        var session = running()
        session.pauseOrResume(at: at(150))
        XCTAssertEqual(TrayLabel.progress(for: session, date: at(450)), 0.1)
        session.target = 20
        XCTAssertEqual(TrayLabel.progress(for: session, date: at(450)), 0.125)
        session.pauseOrResume(at: at(450))
        XCTAssertEqual(TrayLabel.progress(for: session, date: at(1550)), 1)
        session.takeBreak(at: at(1550))
        XCTAssertEqual(TrayLabel.progress(for: session, date: at(1550)), 0)
        XCTAssertEqual(TrayLabel.progress(for: session, date: at(1625)), 0.25)
        XCTAssertEqual(TrayLabel.progress(for: session, date: at(2000)), 1)
        session.start(at: at(2000))
        XCTAssertEqual(TrayLabel.progress(for: session, date: at(2000)), 0)
        session.discard(at: at(2030))
        XCTAssertEqual(TrayLabel.progress(for: session, date: at(2040)), 0)
    }
    #endif

    func testIdleIsStableAndRequiresAName() {
        var session = Session()
        session.start(at: zero)
        session.pauseOrResume(at: zero)
        session.discard(at: zero)
        session.takeBreak(at: zero)
        XCTAssertNil(session.finish(at: zero))
        XCTAssertEqual(session, Session(target: 25))
        XCTAssertEqual(session.timer(zero), "25:00")
        XCTAssertNil(session.deadline)
        XCTAssertEqual(Session(phase: .running, name: "  \n  ", origin: zero), session)
        XCTAssertEqual(running().name, "家庭学习")
        XCTAssertNotEqual(running().id, running().id)
    }

    func testPauseResumesTheCurrentRoundAndShiftsDeadline() throws {
        var session = running()
        let id = session.id
        XCTAssertEqual(session.deadline, at(1500))
        session.pauseOrResume(at: at(600))
        XCTAssertNil(session.deadline)
        XCTAssertEqual(session.timer(at(760)), "15:00")
        session.pauseOrResume(at: at(780))
        XCTAssertEqual(session.deadline, at(1680))
        XCTAssertEqual(session.round, 1)
        session.takeBreak(at: at(1680))
        XCTAssertEqual(session.completed, 1)
        XCTAssertEqual(session.deadline, at(1980))
        session.start(at: at(1980))
        XCTAssertEqual(session.id, id)
        XCTAssertEqual(session.round, 2)
        let entry = try XCTUnwrap(session.finish(at: at(3480)))
        XCTAssertEqual(entry.id, id)
        XCTAssertEqual(entry.seconds, 3000)
        XCTAssertEqual(entry.completed, 2)
        XCTAssertEqual(entry.date, zero)
        XCTAssertEqual(entry.end, at(3480))
        XCTAssertEqual(entry.spans.map(\.kind), [.work, .pause, .work, .rest, .work])
        XCTAssertEqual(entry.spans.map(\.seconds), [600, 180, 900, 300, 1500])
        XCTAssertEqual(entry.spans.compactMap(\.round), [1, 1, 1, 1, 2])
        XCTAssertEqual(entry.spans.compactMap(\.goal), [1500, 1500, 1500, 300, 1500])
        XCTAssertTrue(session.idle)
        XCTAssertNil(session.finish(at: at(3481)))
    }

    func testOvertimeStaysInOneRoundAndBreakWaitsForManualResume() throws {
        var session = running()
        XCTAssertEqual(session.timer(at(1499.99)), "00:01")
        XCTAssertEqual(session.timer(at(1500)), "+00:00")
        XCTAssertEqual(session.timer(at(1928)), "+07:08")
        XCTAssertEqual(session.phase, .running)
        session.takeBreak(at: at(1928))
        XCTAssertEqual(session.timer(at(3128)), "+15:00")
        XCTAssertTrue(session.resting)
        XCTAssertEqual(session.round, 1)
        session.start(at: at(3128))
        XCTAssertEqual(session.timer(at(3128)), "25:00")
        XCTAssertEqual(session.round, 2)
        let entry = try XCTUnwrap(session.finish(at: at(3188)))
        XCTAssertEqual(entry.spans.sum(.rest), 1200)
        XCTAssertEqual(entry.completed, 1)
        XCTAssertEqual(entry.seconds, 1928 + 60)
    }

    func testOvertimeCountsWholeTomatoesWithoutStartingAnotherRound() throws {
        var session = running()
        XCTAssertEqual(session.roundProgress(at: at(1499.99)).total, 0)
        XCTAssertEqual(session.roundProgress(at: at(1500)).total, 1)
        XCTAssertEqual(session.roundProgress(at: at(2999.99)).total, 1)
        XCTAssertEqual(session.roundProgress(at: at(3000)).total, 2)
        XCTAssertEqual(session.roundProgress(at: at(6600)).total, 4)
        XCTAssertEqual(session.roundProgress(at: at(6600)).inCycle, 4)
        XCTAssertEqual(session.timer(at(6600)), "+01:25:00")
        XCTAssertEqual(session.phase, .running)
        XCTAssertEqual(session.round, 1)
        XCTAssertEqual(session.completed, 0)
        let entry = try XCTUnwrap(session.finish(at: at(6600)))
        XCTAssertEqual(entry.completed, 4)
        XCTAssertEqual(entry.seconds, 6600)
        XCTAssertEqual(entry.spans.compactMap(\.round), [1])
    }

    func testChangingReminderPreservesOriginalUnitAcrossPauseAndRestore() throws {
        var session = running(target: 20)
        session.pauseOrResume(at: at(1200))
        session.target += 5
        let data = try JSONEncoder().encode(session)
        var restored = try JSONDecoder().decode(Session.self, from: data)
        XCTAssertEqual(restored.timer(at(1800)), "05:00")
        XCTAssertEqual(restored.roundProgress(at: at(1800)).total, 1)
        restored.pauseOrResume(at: at(1800))
        XCTAssertEqual(restored.deadline, at(2100))
        XCTAssertEqual(restored.roundProgress(at: at(2999.99)).total, 1)
        XCTAssertEqual(restored.roundProgress(at: at(3000)).total, 2)
        let entry = try XCTUnwrap(restored.finish(at: at(3000)))
        XCTAssertEqual(entry.completed, 2)
        XCTAssertEqual(entry.seconds, 2400)
    }

    func testPauseSplitsWorkButRemaindersDoNotCarryAcrossRounds() throws {
        var session = running()
        session.pauseOrResume(at: at(840))
        session.pauseOrResume(at: at(2340))
        XCTAssertEqual(session.roundProgress(at: at(2999.99)).total, 0)
        XCTAssertEqual(session.roundProgress(at: at(3000)).total, 1)
        session.takeBreak(at: at(3600)) // 35 minutes of work, 25 minutes paused.
        XCTAssertEqual(session.completed, 1)
        session.start(at: at(5100))
        let entry = try XCTUnwrap(session.finish(at: at(6300))) // 20 minutes in round 2.
        XCTAssertEqual(entry.seconds, 3300)
        XCTAssertEqual(entry.spans.sum(.pause), 1500)
        XCTAssertEqual(entry.spans.sum(.rest), 1500)
        XCTAssertEqual(entry.completed, 1)
    }

    func testLongBreakWhenOvertimeCrossesFourWithoutLandingOnFour() {
        var session = running()
        session.takeBreak(at: at(4500))
        XCTAssertEqual(session.completed, 3)
        XCTAssertEqual(session.restMinutes, 5)
        session.start(at: at(4800))
        XCTAssertEqual(session.roundProgress(at: at(6300)).inCycle, 4)
        XCTAssertEqual(session.roundProgress(at: at(7800)).inCycle, 1)
        session.takeBreak(at: at(7800))
        XCTAssertEqual(session.completed, 5)
        XCTAssertEqual(session.restMinutes, 15)
        XCTAssertEqual(session.roundProgress(at: at(7800)).inCycle, 1)
        session.start(at: at(8700))
        XCTAssertEqual(session.roundProgress(at: at(8700)).inCycle, 1)
        session.takeBreak(at: at(10200))
        XCTAssertEqual(session.completed, 6)
        XCTAssertEqual(session.restMinutes, 5)
    }

    func testLongBreakAfterEveryFourthTomatoResetsDotsOnResume() throws {
        var session = running(target: 1)
        var date = zero
        for number in 1...8 {
            XCTAssertEqual(session.roundProgress(at: date).inCycle, (number - 1) % 4)
            date.addTimeInterval(60)
            let progress = session.roundProgress(at: date)
            XCTAssertEqual(progress.total, number)
            XCTAssertEqual(progress.inCycle, (number - 1) % 4 + 1)
            session.takeBreak(at: date)
            let minutes = number.isMultiple(of: 4) ? 15 : 5
            XCTAssertEqual(session.completed, number)
            XCTAssertEqual(session.restMinutes, minutes)
            XCTAssertEqual(session.deadline, date.addingTimeInterval(Double(minutes * 60)))
            date.addTimeInterval(Double(minutes * 60))
            XCTAssertEqual(session.roundProgress(at: date).total, number)
            XCTAssertEqual(session.roundProgress(at: date).inCycle, progress.inCycle)
            session.start(at: date)
        }
        date.addTimeInterval(59)
        session.takeBreak(at: date)
        XCTAssertEqual(session.completed, 8)
        XCTAssertEqual(session.restMinutes, 5)
        let entry = try XCTUnwrap(session.finish(at: date.addingTimeInterval(900)))
        XCTAssertEqual(entry.seconds, 539)
        XCTAssertEqual(entry.spans.sum(.rest), 4500)
        XCTAssertEqual(entry.spans.sum(), entry.end.timeIntervalSince(zero))
    }

    func testFinishWhilePausedIncludesOnlyActiveIntervals() throws {
        var session = running()
        session.pauseOrResume(at: at(5.75))
        session.pauseOrResume(at: at(35.75))
        session.pauseOrResume(at: at(40.25))
        let entry = try XCTUnwrap(session.finish(at: at(2040.25)))
        XCTAssertEqual(entry.spans.sum(.work), 10.25)
        XCTAssertEqual(entry.spans.sum(.pause), 2030)
        XCTAssertEqual(entry.seconds, 10)
        XCTAssertEqual(entry.completed, 0)
        XCTAssertEqual(entry.spans.sum(), entry.end.timeIntervalSince(zero))
    }

    func testDiscardOnlyClearsThisRoundAndCanRetry() throws {
        var session = running()
        let id = session.id
        session.takeBreak(at: at(1500))
        session.start(at: at(1800))
        session.pauseOrResume(at: at(2100))
        session.discard(at: at(2130))
        XCTAssertEqual(session.phase, .retry)
        XCTAssertNil(session.deadline)
        XCTAssertEqual(session.elapsed(at(2400)), 0)
        XCTAssertEqual(session.completed, 1)
        session.start(at: at(2400))
        XCTAssertEqual(session.id, id)
        XCTAssertEqual(session.round, 2)
        let entry = try XCTUnwrap(session.finish(at: at(3900)))
        XCTAssertEqual(entry.completed, 2)
        XCTAssertEqual(entry.seconds, 3000)
        XCTAssertEqual(entry.spans.sum(.discarded), 330)
        XCTAssertEqual(entry.spans.sum(.pause), 270)
        XCTAssertEqual(entry.spans.sum(), 3900)
    }

    func testFinishAfterDiscardKeepsPriorWorkButOmitsEmptySessions() throws {
        var session = running()
        session.discard(at: at(300))
        XCTAssertFalse(session.idle)
        XCTAssertNil(session.finish(at: at(900)))
        XCTAssertTrue(session.idle)
        session = running()
        session.takeBreak(at: at(1500))
        session.start(at: at(1800))
        session.discard(at: at(3400))
        let entry = try XCTUnwrap(session.finish(at: at(3600)))
        XCTAssertEqual(entry.seconds, 1500)
        XCTAssertEqual(entry.completed, 1)
        XCTAssertEqual(entry.spans.sum(), 3600)
    }

    func testChangingTargetKeepsRealWorkAndUpdatesDeadline() throws {
        var session = running()
        session.pauseOrResume(at: at(1200))
        session.target -= 5
        XCTAssertEqual(session.timer(at(1220)), "+00:00")
        XCTAssertEqual(session.roundProgress(at: at(1220)).total, 0)
        session.pauseOrResume(at: at(1250))
        session.target += 5
        XCTAssertEqual(session.deadline, at(1550))
        let entry = try XCTUnwrap(session.finish(at: at(1450)))
        XCTAssertEqual(entry.seconds, 1400)
        XCTAssertEqual(entry.completed, 0)
        session.target = -5
        XCTAssertEqual(session.target, 1)
        session.target = 240
        XCTAssertEqual(session.target, 180)
    }

    func testCodableRestoresIdentitiesAndElapsedTimeWithoutBackgroundTicks() throws {
        var session = running()
        session.takeBreak(at: at(1500))
        session.start(at: at(2200))
        session.pauseOrResume(at: at(2230))
        session.pauseOrResume(at: at(2290))
        let data = try JSONEncoder().encode(session)
        var restored = try JSONDecoder().decode(Session.self, from: data)
        XCTAssertEqual(restored, session)
        XCTAssertEqual(restored.timer(at(3760)), "+00:00")
        let entry = try XCTUnwrap(restored.finish(at: at(3760)))
        XCTAssertEqual(entry.id, session.id)
        XCTAssertEqual(entry.seconds, 3000)
        let encoded = try JSONEncoder().encode(entry)
        XCTAssertEqual(try JSONDecoder().decode(Entry.self, from: encoded), entry)
    }

    func testEarlierTimestampDoesNotDoubleCountElapsedTime() throws {
        var session = running()
        session.pauseOrResume(at: at(120))
        session.pauseOrResume(at: at(90))
        let entry = try XCTUnwrap(session.finish(at: at(200)))
        XCTAssertEqual(entry.seconds, 200)
        XCTAssertEqual(entry.spans.sum(), 200)
    }

    func testClockAndSummaryFormatting() {
        XCTAssertEqual(clockString(0), "00:00")
        XCTAssertEqual(clockString(3600), "01:00:00")
        XCTAssertEqual(clockString(3661.5), "01:01:01")
        XCTAssertEqual(duration(0), "0 秒")
        XCTAssertEqual(duration(3000), "50 分")
        XCTAssertEqual(duration(3661), "1 小时 1 分 1 秒")
    }
}

import Foundation
import ImageIO
import SwiftUI
import XCTest
@testable import Toma

final class ModelTests: XCTestCase {
    func testReduceMotionDisablesAllCustomAnimationCurves() {
        let normal = TomaMotion(reduced: false)
        let reduced = TomaMotion(reduced: true)
        XCTAssertNotNil(normal.quick)
        XCTAssertNotNil(normal.standard)
        XCTAssertNotNil(normal.accent)
        XCTAssertNil(reduced.quick)
        XCTAssertNil(reduced.standard)
        XCTAssertNil(reduced.accent)
    }

    #if os(macOS)
    func testMacTextSizesPreserveHierarchyAndReadableMinimum() {
        XCTAssertEqual(TomaTypography().minimum, 14)
        XCTAssertEqual(TomaTypography(9).minimum, 14)
        XCTAssertEqual(TomaTypography(100).minimum, 14)
        for size in 14...18 {
            let type = TomaTypography(size)
            let detail = Font.system(size: CGFloat(size))
            let body = Font.system(size: CGFloat(size + 2))
            XCTAssertEqual(type.caption, detail)
            XCTAssertEqual(type.subheadline, detail)
            XCTAssertEqual(type.row, body)
            XCTAssertEqual(type.body, body)
            XCTAssertEqual(type.headline, body.weight(.semibold))
        }
    }
    #endif

    func testSummaryPreviewCompactsWhitespaceWithoutChangingTheOriginal() {
        XCTAssertNil(SessionFeedback(mood: .neutral).summaryPreview)
        XCTAssertNil(SessionFeedback(note: "  \n\t　 ").summaryPreview)
        XCTAssertEqual(SessionFeedback(note: "读完了。").summaryPreview, "读完了。")
        let paragraph = String(repeating: "找到了新的练习方法。", count: 20)
        let original = "\n 开始\t练琴。\n\n　\(paragraph)  "
        let feedback = SessionFeedback(note: original)
        XCTAssertEqual(feedback.summaryPreview, "开始 练琴。 \(paragraph)")
        XCTAssertEqual(feedback.note, original)
    }

    func testFeedbackFacesHaveDecodableAnimationAndPoster() throws {
        for mood in FocusMood.allCases {
            let url = try XCTUnwrap(Bundle.main.url(forResource: "TomaFace-\(mood.rawValue)", withExtension: "apng"))
            let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
            let count = CGImageSourceGetCount(source)
            XCTAssertGreaterThan(count, 1)
            for index in 0..<count {
                XCTAssertNotNil(CGImageSourceCreateImageAtIndex(source, index, nil))
            }
        }
    }

    private let zero = Date(timeIntervalSince1970: 1_800_000_000)

    private func at(_ seconds: TimeInterval) -> Date {
        zero.addingTimeInterval(seconds)
    }

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }

    func testTodayCombinesSavedAndLiveRoundsWithoutDoubleCountingAtFinish() {
        var model = Model()
        model.draft = "阅读"
        model.startSession(at: at(-6000))
        model.endSession(at: at(-421))
        model.draft = "新规划"
        model.startSession(at: zero)
        model.live.takeBreak(at: at(1527))
        model.continueSession(at: at(1827))

        // 92:59 earns three tomatoes, then 25:27 and 35:16 earn one each.
        let now = at(3943)
        let expected = FocusTotals(seconds: 9222, completed: 5, sessions: 2)
        XCTAssertEqual(model.entries.first?.completed, 3)
        XCTAssertEqual(model.live.focusTotals(at: now), FocusTotals(seconds: 3643, completed: 2, sessions: 1))
        XCTAssertEqual(model.todayTotals(at: now, calendar: utc), expected)
        XCTAssertEqual(model.entries.count, 1)
        model.endSession(at: now)
        XCTAssertEqual(model.entries.count, 2)
        XCTAssertEqual(model.todayTotals(at: now, calendar: utc), expected)
    }

    func testTodayRetainsCountAfterExtensionAndRollsBackAllDiscardedTomatoes() {
        var model = Model()
        model.draft = "写文档"
        model.startSession(at: zero)
        func totals(_ seconds: TimeInterval) -> FocusTotals {
            model.todayTotals(at: at(seconds), calendar: utc)
        }
        let first = FocusTotals(seconds: 1500, completed: 1, sessions: 1)
        XCTAssertEqual(totals(1499.9).completed, 0)
        XCTAssertEqual(totals(1500), first)
        model.live.pauseOrResume(at: at(1500))
        XCTAssertEqual(totals(1700), first)
        model.live.takeBreak(at: at(1700))
        XCTAssertEqual(totals(2300), first)
        model.continueSession(at: at(2300))
        XCTAssertEqual(totals(3800), FocusTotals(seconds: 3000, completed: 2, sessions: 1))
        model.adjust(5)
        XCTAssertEqual(totals(3800), FocusTotals(seconds: 3000, completed: 2, sessions: 1))
        XCTAssertEqual(totals(5300).completed, 3)
        XCTAssertEqual(totals(6800), FocusTotals(seconds: 6000, completed: 4, sessions: 1))
        model.discardRound(ifUnchanged: model.live, at: at(6800))
        XCTAssertEqual(totals(6900), first)
        XCTAssertEqual(model.live.roundProgress(at: at(6900)).inCycle, 1)
        model.endSession(at: at(6900))
        XCTAssertEqual(model.saved?.totals, first)
        XCTAssertEqual(totals(6900), first)
    }

    func testShortenedReminderDoesNotChangeCountingUnitBeforeOrAfterBreak() throws {
        var model = Model()
        model.adjust(5)
        model.draft = "阅读"
        model.startSession(at: zero)
        model.adjust(-5)
        // Restore before the first span is closed, when no prior goal is available.
        let data = try JSONEncoder().encode(model.live)
        model.live = try JSONDecoder().decode(Session.self, from: data)
        XCTAssertEqual(model.live.deadline, at(1500))
        XCTAssertEqual(model.todayTotals(at: at(1500), calendar: utc).completed, 0)
        model.live.takeBreak(at: at(3000))
        XCTAssertEqual(model.live.completed, 1)
        model.continueSession(at: at(3300))
        XCTAssertEqual(model.currentGoal, 30)
        XCTAssertEqual(model.todayTotals(at: at(4800), calendar: utc).completed, 1)
        XCTAssertEqual(model.todayTotals(at: at(5100), calendar: utc).completed, 2)
        model.endSession(at: at(5100))
        XCTAssertEqual(model.saved?.completed, 2)
    }

    func testTodaySplitsOvernightSessionBeforeAndAfterFinish() {
        var model = Model()
        let midnight = utc.startOfDay(for: zero)
        let finish = midnight.addingTimeInterval(60)
        model.draft = "阅读"
        model.startSession(at: midnight.addingTimeInterval(-1800))
        let yesterday = midnight.addingTimeInterval(-1)
        XCTAssertEqual(model.todayTotals(at: yesterday, calendar: utc).completed, 1)
        XCTAssertEqual(model.todayTotals(at: midnight, calendar: utc), FocusTotals())
        let secondDay = FocusTotals(seconds: 60, completed: 0, sessions: 1)
        XCTAssertEqual(model.todayTotals(at: finish, calendar: utc), secondDay)
        model.endSession(at: finish)
        XCTAssertEqual(model.todayTotals(at: finish, calendar: utc), secondDay)
        XCTAssertEqual(model.todayTotals(at: yesterday, calendar: utc),
                       FocusTotals(seconds: 1800, completed: 1, sessions: 1))
    }

    func testWindowNavigationAndDraftStayLocalWhileSessionAndSettingsAreShared() throws {
        var shared = Model()
        var first = WindowControls()
        var second = WindowControls()
        var edit = first.project(shared)
        edit.draft = "写文档"
        XCTAssertNil(first.accept(edit, over: shared))
        edit = second.project(shared)
        XCTAssertEqual(edit.draft, "")
        edit.tab = .settings
        edit.showCloud = true
        XCTAssertNil(second.accept(edit, over: shared))
        XCTAssertEqual(first.project(shared).tab, .focus)
        XCTAssertFalse(first.project(shared).showCloud)
        XCTAssertEqual(first.project(shared).draft, "写文档")
        XCTAssertEqual(shared, Model())

        edit = second.project(shared)
        edit.cloud = false
        edit.appearance = .light
        shared = try XCTUnwrap(second.accept(edit, over: shared))
        XCTAssertFalse(first.project(shared).cloud)
        XCTAssertEqual(first.project(shared).appearance, .light)
        XCTAssertTrue(second.project(shared).showCloud)
        XCTAssertFalse(shared.showCloud)

        edit = first.project(shared)
        edit.startSession(at: zero)
        shared = try XCTUnwrap(first.accept(edit, over: shared))
        XCTAssertEqual(first.draft, "")
        XCTAssertEqual(second.project(shared).tab, .settings)
        XCTAssertEqual(second.project(shared).live.name, "写文档")
        edit = second.project(shared)
        edit.tab = .focus
        edit.live.pauseOrResume(at: at(30))
        shared = try XCTUnwrap(second.accept(edit, over: shared))
        XCTAssertEqual(first.project(shared).live.phase, .paused)
        edit = first.project(shared)
        edit.endSession(at: at(90))
        shared = try XCTUnwrap(first.accept(edit, over: shared))
        XCTAssertTrue(second.project(shared).live.idle)
        XCTAssertEqual(second.project(shared).entries.map(\.seconds), [30])
        XCTAssertEqual(shared.draft, "")
    }

    func testStaleDiscardConfirmationCannotThrowAwayARetriedRound() {
        var model = Model()
        model.draft = "演讲"
        model.startSession(at: zero)
        let original = model.live
        model.discardRound(ifUnchanged: original, at: at(60))
        XCTAssertEqual(model.live.phase, .retry)
        model.continueSession(at: at(90))
        let retried = model.live
        XCTAssertEqual(original.id, retried.id)
        XCTAssertEqual(original.round, retried.round)
        model.discardRound(ifUnchanged: original, at: at(120))
        XCTAssertEqual(model.live, retried)
        model.endSession(at: at(130))
        XCTAssertEqual(model.saved?.seconds, 40)
    }

    func testNameIsRequiredAndOnlyOneSessionCanStart() {
        var model = Model()
        XCTAssertEqual(model.currentGoal, 25)
        XCTAssertTrue(model.entries.isEmpty)
        model.tab = .timeline
        model.draft = "  \n "
        model.startSession(at: zero)
        XCTAssertTrue(model.live.idle)
        model.draft = "  准备演讲  "
        model.startSession(at: zero)
        let live = model.live
        XCTAssertEqual(live.name, "准备演讲")
        XCTAssertEqual(live.origin, zero)
        XCTAssertEqual(model.draft, "")
        XCTAssertEqual(model.tab, .focus)
        model.draft = "另一个任务"
        model.startSession(at: at(60))
        XCTAssertEqual(model.live, live)
        model.live.takeBreak(at: at(1500))
        model.startSession(at: at(1560))
        XCTAssertTrue(model.live.resting)
        XCTAssertEqual(model.live.id, live.id)
    }

    func testEndSavesAllRoundsOnceAndANewSessionGetsANewID() throws {
        var model = Model()
        model.draft = "准备演讲"
        model.startSession(at: zero)
        let id = model.live.id
        model.live.takeBreak(at: at(1500))
        model.continueSession(at: at(2700))
        XCTAssertEqual(model.live.id, id)
        XCTAssertEqual(model.live.round, 2)
        XCTAssertTrue(model.entries.isEmpty)
        model.endSession(at: at(3000))
        let saved = try XCTUnwrap(model.saved)
        XCTAssertEqual(saved.id, id)
        XCTAssertEqual(saved.seconds, 1800)
        XCTAssertEqual(saved.completed, 1)
        XCTAssertTrue(model.live.idle)
        model.endSession(at: at(3010))
        XCTAssertEqual(model.entries, [saved])
        model.draft = saved.name
        model.startSession(at: at(3020))
        XCTAssertNil(model.saved)
        XCTAssertNotEqual(model.live.id, id)
        model.live.discard(at: at(3100))
        model.endSession(at: at(3110))
        XCTAssertNil(model.saved)
        XCTAssertEqual(model.entries, [saved])
    }

    func testDurationChangesApplyToTheIntendedRound() {
        var model = Model()
        model.adjust(-100)
        XCTAssertEqual(model.minutes, 1)
        model.adjust(200)
        XCTAssertEqual(model.live.target, 180)
        model.adjust(-150)
        model.draft = "整理素材"
        model.startSession(at: zero)
        XCTAssertEqual(model.currentGoal, 30)
        model.adjust(5)
        XCTAssertEqual(model.currentGoal, 35)
        XCTAssertEqual(model.minutes, 30)
        model.live.discard(at: at(60))
        XCTAssertEqual(model.displayedSession.timer(at(70)), "30:00")
        model.continueSession(at: at(120))
        XCTAssertEqual(model.live.round, 1)
        XCTAssertEqual(model.currentGoal, 30)
        XCTAssertEqual(model.live.roundGoal, 1800)
        model.live.takeBreak(at: at(2220))
        model.adjust(5)
        XCTAssertEqual(model.currentGoal, 30)
        model.continueSession(at: at(2520))
        XCTAssertEqual(model.currentGoal, 30)
        model.adjust(-5)
        model.endSession(at: at(2550))
        XCTAssertEqual(model.live.target, 30)
    }

    func testApplyingArchiveChangesSharedDataAndKeepsLocalControls() {
        var local = Model()
        local.draft = "草稿"
        local.tab = .settings
        local.cloud = false
        local.showCloud = true
        local.syncState = .local
        local.notificationNote = "仅这台设备"
        var archive = Archive()
        archive.update(from: Model(), to: local, now: zero)
        XCTAssertEqual(archive, Archive())

        var remote = Model()
        remote.adjust(5)
        remote.remind = false
        archive.update(from: Model(), to: remote, now: at(10))
        local.apply(archive)
        XCTAssertEqual(local.minutes, 30)
        XCTAssertEqual(local.live.target, 30)
        XCTAssertFalse(local.remind)
        XCTAssertEqual(local.draft, "草稿")
        let previous = remote
        remote.draft = "远端开始"
        remote.startSession(at: at(20))
        archive.update(from: previous, to: remote, now: at(20))
        local.apply(archive)
        XCTAssertEqual(local.live, remote.live)
        XCTAssertTrue(local.draft.isEmpty)
        XCTAssertEqual(local.tab, .settings)
        XCTAssertFalse(local.cloud)
        XCTAssertTrue(local.showCloud)
        XCTAssertEqual(local.syncState, .local)
        XCTAssertEqual(local.notificationNote, "仅这台设备")

        let active = remote
        remote.endSession(at: at(620))
        archive.update(from: active, to: remote, now: at(620))
        local.apply(archive)
        XCTAssertTrue(local.live.idle)
        XCTAssertEqual(local.entries, remote.entries)
        XCTAssertNil(local.saved)
    }
}

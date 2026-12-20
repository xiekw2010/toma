import Foundation
import UserNotifications

/// Keep permission prompts and scheduling outside the timer state machine.
@MainActor
protocol ReminderCenter {
    func authorizationStatus() async -> UNAuthorizationStatus
    func requestAuthorization() async throws -> Bool
    func schedule(deadline: Date, resting: Bool) async throws
    func cancel()
}

@MainActor
private struct LocalReminderCenter: ReminderCenter {
    // A single identifier also replaces any request left by the previous launch.
    private let identifier = "toma.round.deadline"
    private var center: UNUserNotificationCenter { .current() }

    func authorizationStatus() async -> UNAuthorizationStatus {
        await center.notificationSettings().authorizationStatus
    }

    func requestAuthorization() async throws -> Bool {
        try await center.requestAuthorization(options: [.alert, .sound])
    }

    func schedule(deadline: Date, resting: Bool) async throws {
        let content = UNMutableNotificationContent()
        content.title = resting ? "休息时间已到" : "已达专注目标"
        content.body = resting ? "准备好后，点「继续 Session」开始下一轮。" : "专注仍在计时，可以继续专注或休息。"
        content.sound = .default
        let delay = deadline.timeIntervalSinceNow
        guard delay > 0 else { return }
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)
        try await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
    }

    func cancel() {
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        center.removeDeliveredNotifications(withIdentifiers: [identifier])
    }
}

@MainActor
final class Reminders {
    private struct Alarm: Equatable {
        let deadline: Date
        let resting: Bool
    }

    private struct Update {
        let alarm: Alarm?
        let enabled: Bool
        let requestPermission: Bool
        let report: @MainActor (String?) -> Void
    }

    private let center: any ReminderCenter
    private var pending: Update?
    // Includes an add in flight, so a refresh for the same alarm won't cancel it.
    private var submitted: Alarm?
    private var clearPreviousLaunch = true
    private var processing = false

    convenience init() {
        self.init(center: LocalReminderCenter())
    }

    init(center: any ReminderCenter) {
        self.center = center
    }

    func reconcile(
        deadline: Date?,
        resting: Bool,
        enabled: Bool,
        requestPermission: Bool,
        report: @escaping @MainActor (String?) -> Void
    ) {
        var alarm: Alarm?
        if enabled, let deadline, deadline > .now {
            alarm = Alarm(deadline: deadline, resting: resting)
        }
        if clearPreviousLaunch || (submitted != nil && submitted != alarm) {
            // Stop outdated alerts immediately, even while a permission sheet is open.
            cancel()
        }
        pending = Update(alarm: alarm, enabled: enabled, requestPermission: requestPermission, report: report)
        guard !processing else { return }
        processing = true
        Task { await processUpdates() }
    }

    private func cancel() {
        clearPreviousLaunch = false
        submitted = nil
        center.cancel()
    }

    // UNUserNotificationCenter.add may complete even if its Task is cancelled.
    // Only one add can be in flight. Coalesce newer updates and undo a stale add
    // before scheduling the next deadline.
    private func processUpdates() async {
        defer { processing = false }
        while let update = pending {
            pending = nil
            guard update.enabled else {
                update.report(nil)
                continue
            }
            do {
                let status = await center.authorizationStatus()
                guard pending == nil else { continue }
                var allowed = status == .authorized || status == .provisional
                #if os(iOS)
                allowed = allowed || status == .ephemeral
                #endif
                if status == .notDetermined && update.requestPermission {
                    allowed = try await center.requestAuthorization()
                    guard pending == nil else { continue }
                }
                guard allowed else {
                    if submitted != nil { cancel() }
                    update.report(status == .notDetermined && !update.requestPermission
                        ? "尚未授权，当前仅在应用内提醒。"
                        : "请在系统设置的「通知」中允许 Toma 发送提醒。")
                    continue
                }
                if let alarm = update.alarm, alarm != submitted, alarm.deadline > .now {
                    submitted = alarm
                    try await center.schedule(deadline: alarm.deadline, resting: alarm.resting)
                    // A → B → A still invalidates the original add. Its completion
                    // cannot tell us whether the cancellation happened before or
                    // after acceptance, so clear it and process the latest update.
                    if submitted != alarm {
                        cancel()
                        continue
                    }
                }
                if pending == nil { update.report(nil) }
            } catch {
                cancel()
                if pending == nil { update.report("暂时无法安排通知，当前仅在应用内提醒。") }
            }
        }
    }
}

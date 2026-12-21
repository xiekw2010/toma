import Foundation
import UserNotifications
#if os(macOS)
import AVFoundation
#endif

struct DeadlineReminder: Equatable {
    // Also matches the single pending request used by earlier Mac builds.
    static let identifier = "toma.round.deadline"
    let deadline: Date
    let resting: Bool
    let sound: Bool

    var soundName: String? {
        sound ? (resting ? "rest.wav" : "focus.wav") : nil
    }

    private var requestID: String {
        #if os(macOS)
        // Reusing a delivered notification's ID removes its card as soon
        // as the next timer is scheduled, before that timer even expires.
        let phase = resting ? "rest" : "focus"
        return "\(Self.identifier).\(phase).\(deadline.timeIntervalSinceReferenceDate.bitPattern)"
        #else
        return Self.identifier
        #endif
    }

    static func owns(_ id: String) -> Bool {
        #if os(macOS)
        return id == identifier || id.hasPrefix(identifier + ".")
        #else
        return id == identifier
        #endif
    }

    func request(now: Date = .now) -> UNNotificationRequest? {
        let delay = deadline.timeIntervalSince(now)
        guard delay > 0 else { return nil }
        let content = UNMutableNotificationContent()
        content.title = resting ? "休息时间已到" : "已达专注目标"
        content.body = resting ? "准备好后，点「继续 Session」开始下一轮。" : "专注仍在计时，可以继续专注或休息。"
        // On Mac the menu-bar process plays the exact file. A second sound
        // on the system notification can result in a default alert on top.
        #if os(macOS)
        content.threadIdentifier = Self.identifier
        #else
        if let soundName {
            content.sound = UNNotificationSound(named: UNNotificationSoundName(rawValue: soundName))
        }
        #endif
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)
        return UNNotificationRequest(identifier: requestID, content: content, trigger: trigger)
    }

    static func foregroundOptions(for request: UNNotificationRequest) -> UNNotificationPresentationOptions {
        guard owns(request.identifier) else { return [] }
        #if os(macOS)
        return [.banner, .list]
        #else
        return request.content.sound == nil ? [] : [.sound]
        #endif
    }
}

/// Keep permission prompts and scheduling outside the timer state machine.
@MainActor
protocol ReminderCenter {
    func settings() async -> (status: UNAuthorizationStatus, sound: UNNotificationSetting)
    func requestAuthorization() async throws -> Bool
    func schedule(_ alarm: DeadlineReminder) async throws
    func cancel()
    func cancelPendingOnLaunch() async
    #if os(macOS)
    func canPresentBanner() async -> Bool
    func playSound(at url: URL) -> Bool
    #endif
}

@MainActor
private final class LocalReminderCenter: NSObject, ReminderCenter, UNUserNotificationCenterDelegate {
    private let center = UNUserNotificationCenter.current()
    private var latestID = DeadlineReminder.identifier
    #if os(macOS)
    private var player: AVAudioPlayer?

    func canPresentBanner() async -> Bool {
        let settings = await center.notificationSettings()
        return settings.authorizationStatus == .authorized &&
            settings.alertSetting == .enabled && settings.alertStyle != .none
    }

    func playSound(at url: URL) -> Bool {
        guard let next = try? AVAudioPlayer(contentsOf: url) else { return false }
        player = next
        return next.play()
    }
    #endif

    override init() {
        super.init()
        center.delegate = self
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        DeadlineReminder.foregroundOptions(for: notification.request)
    }

    func settings() async -> (status: UNAuthorizationStatus, sound: UNNotificationSetting) {
        let settings = await center.notificationSettings()
        return (settings.authorizationStatus, settings.soundSetting)
    }

    func requestAuthorization() async throws -> Bool {
        try await center.requestAuthorization(options: [.alert, .sound])
    }

    func schedule(_ alarm: DeadlineReminder) async throws {
        guard let request = alarm.request() else { return }
        latestID = request.identifier
        try await center.add(request)
    }

    func cancelPendingOnLaunch() async {
        #if os(macOS)
        let ids = await center.pendingNotificationRequests().map(\.identifier).filter(DeadlineReminder.owns)
        if !ids.isEmpty { center.removePendingNotificationRequests(withIdentifiers: ids) }
        #else
        cancel()
        #endif
    }

    func cancel() {
        #if os(macOS)
        player?.stop()
        player = nil
        #endif
        // Keep latestID for a second cancellation if a stale add finishes late.
        center.removePendingNotificationRequests(withIdentifiers: [latestID])
        // Rescheduling the Mac timer must not erase a delivered desktop alert.
        #if os(iOS)
        center.removeDeliveredNotifications(withIdentifiers: [DeadlineReminder.identifier])
        #endif
    }
}

@MainActor
final class Reminders {
    #if os(macOS)
    private var soundTask: Task<Void, Never>?

    func hasDesktopBanner(for deadline: Date) async -> Bool {
        guard submitted?.deadline == deadline, await center.canPresentBanner() else { return false }
        return submitted?.deadline == deadline
    }

    private func scheduleSound(for alarm: DeadlineReminder, report: @escaping @MainActor (String?) -> Void) {
        guard let name = alarm.soundName else { return }
        soundTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(max(0, alarm.deadline.timeIntervalSinceNow))) }
            catch { return }
            guard let self, !Task.isCancelled else { return }
            // Permission or the current round may change while waiting. Don't
            // replay a missed chime when the Mac wakes long after the deadline.
            let settings = await center.settings()
            guard !Task.isCancelled, submitted == alarm,
                  settings.status == .authorized, settings.sound == .enabled,
                  alarm.deadline.timeIntervalSinceNow >= -5 else { return }
            guard let url = Bundle.main.url(forResource: name, withExtension: nil),
                  center.playSound(at: url) else {
                report("无法播放提示音，文字提醒仍然有效。")
                return
            }
        }
    }
    #endif

    private struct Update {
        let alarm: DeadlineReminder?
        let enabled: Bool
        let sound: Bool
        let requestPermission: Bool
        let report: @MainActor (String?) -> Void
    }

    private let center: any ReminderCenter
    private var pending: Update?
    // Includes an add in flight, so a refresh for the same alarm won't cancel it.
    private var submitted: DeadlineReminder?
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
        sound: Bool = true,
        requestPermission: Bool,
        report: @escaping @MainActor (String?) -> Void
    ) {
        var alarm: DeadlineReminder?
        if enabled, let deadline {
            let candidate = DeadlineReminder(deadline: deadline, resting: resting, sound: sound)
            if deadline > .now { alarm = candidate }
            #if os(macOS)
            // A window refresh at the deadline must not cancel an alert in
            // flight, including a silent banner or the second note of a chime.
            if submitted == candidate { alarm = candidate }
            #endif
        }
        if submitted != nil && submitted != alarm {
            // Stop outdated alerts immediately, even while a permission sheet is open.
            cancel()
        }
        pending = Update(alarm: alarm, enabled: enabled, sound: sound,
                         requestPermission: requestPermission, report: report)
        guard !processing else { return }
        processing = true
        Task { await processUpdates() }
    }

    private func cancel() {
        submitted = nil
        #if os(macOS)
        soundTask?.cancel()
        soundTask = nil
        #endif
        center.cancel()
    }

    // UNUserNotificationCenter.add may complete even if its Task is cancelled.
    // Only one add can be in flight. Coalesce newer updates and undo a stale add
    // before scheduling the next deadline.
    private func processUpdates() async {
        defer { processing = false }
        if clearPreviousLaunch {
            clearPreviousLaunch = false
            await center.cancelPendingOnLaunch()
        }
        while let update = pending {
            pending = nil
            guard update.enabled else {
                update.report(nil)
                continue
            }
            do {
                let (status, soundSetting) = await center.settings()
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
                    #if os(macOS)
                    scheduleSound(for: alarm, report: update.report)
                    #endif
                    try await center.schedule(alarm)
                    // A → B → A still invalidates the original add. Its completion
                    // cannot tell us whether the cancellation happened before or
                    // after acceptance, so clear it and process the latest update.
                    if submitted != alarm {
                        cancel()
                        continue
                    }
                }
                if pending == nil {
                    let muted = update.sound && status != .notDetermined && soundSetting == .disabled
                    update.report(muted ? "系统已关闭 Toma 的通知声音。" : nil)
                }
            } catch {
                cancel()
                if pending == nil { update.report("暂时无法安排通知，当前仅在应用内提醒。") }
            }
        }
    }
}

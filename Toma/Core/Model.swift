import SwiftUI

enum AppAppearance: String, CaseIterable {
    case light, dark, system

    var title: String {
        switch self {
        case .light: tr("浅色", "Light")
        case .dark: tr("深色", "Dark")
        case .system: tr("跟随系统", "System")
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .light: .light
        case .dark: .dark
        case .system: nil
        }
    }
}

nonisolated enum FocusMood: String, CaseIterable, Codable, Sendable {
    case distracted, neutral, focused
}

nonisolated struct SessionFeedback: Codable, Equatable, Sendable {
    var mood: FocusMood? = nil
    var note = ""
    var goal = ""

    // Only compact the list preview. Editing and detail keep the original paragraphs.
    var summaryPreview: String? {
        let preview = note.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return preview.isEmpty ? nil : preview
    }
}

enum SyncState: Equatable {
    case local, connecting, current, pending, unavailable, otherAccount, damaged, quota, setup, serverError

    var title: String {
        switch self {
        case .local: tr("仅存于本机", "On this device only")
        case .connecting: tr("正在同步…", "Syncing…")
        case .current: tr("iCloud 已同步", "Synced with iCloud")
        case .pending: tr("等待同步", "Waiting to sync")
        case .serverError: tr("iCloud 暂不可用", "iCloud temporarily unavailable")
        case .unavailable: tr("iCloud 不可用", "iCloud unavailable")
        case .otherAccount: tr("iCloud 账户已更换", "iCloud account changed")
        case .damaged: tr("同步已暂停", "Sync paused")
        case .quota: tr("iCloud 空间不足", "iCloud storage full")
        case .setup: tr("iCloud 未配置", "iCloud not set up")
        }
    }

    var detail: String {
        switch self {
        case .local:
            tr("记录保留在这台设备上。开启后会合并已有记录。",
               "Your records stay on this device. Turning on sync merges them with your iCloud records.")
        case .connecting:
            tr("正在核对个人 iCloud 中的专注记录。", "Checking your focus history in iCloud.")
        case .current:
            tr("当前事项、专注记录和计时设置已与个人 iCloud 同步。",
               "Your current session, focus history and timer settings are up to date in iCloud.")
        case .serverError:
            tr("iCloud 服务暂时无法处理同步请求。记录已保存在本机，稍后会自动重试。",
               "iCloud can’t sync right now. Your records are saved on this device. Toma will try again later.")
        case .pending:
            tr("暂时无法连接 iCloud，恢复连接后会自动重试。",
               "Toma will try again when it can reconnect to iCloud.")
        case .unavailable:
            tr("请检查系统设置中的 iCloud 登录状态。你仍然可以在本机专注。",
               "Check that you’re signed in to iCloud in Settings. You can still focus on this device.")
        case .otherAccount:
            tr("为保护隐私，已停止上传。请在系统设置中切回原 iCloud 账户。",
               "Uploads have stopped to protect your privacy. Switch back to your original iCloud account in Settings.")
        case .damaged:
            tr("无法读取记录。为保留原数据，已暂停同步。请检查应用版本和本机空间。",
               "Toma can’t read your records. Sync is paused to protect your data. Check your app version and available storage.")
        case .quota:
            tr("请腾出 iCloud 存储空间。本机计时不受影响。",
               "Free up some space in iCloud. The timer still works on this device.")
        case .setup:
            tr("当前安装版本无法使用 iCloud。你仍然可以在本机专注。",
               "This version of Toma can’t use iCloud. You can still focus on this device.")
        }
    }
    var icon: String {
        switch self {
        case .local: "icloud.slash"
        case .current: "checkmark.icloud"
        case .connecting, .pending: "arrow.triangle.2.circlepath.icloud"
        default: "exclamationmark.icloud"
        }
    }
}

/// A scene owns only its navigation and unsubmitted text. A new projection
/// always uses the latest Session, history and device settings from the store.
struct WindowControls: Equatable {
    var tab = Page.focus
    var draft = ""
    var showCloud = false

    func project(_ shared: Model) -> Model {
        var local = shared
        local.tab = tab
        local.draft = shared.live.idle ? draft : ""
        local.showCloud = showCloud
        return local
    }

    /// A navigation change or keystroke must never write to another window.
    mutating func accept(_ local: Model, over shared: Model) -> Model? {
        tab = local.tab
        draft = local.live.idle ? local.draft : ""
        showCloud = local.showCloud
        var updated = local
        updated.tab = shared.tab
        updated.draft = shared.draft
        updated.showCloud = shared.showCloud
        return updated == shared ? nil : updated
    }
}

/// Transient controls (draft, selected page, notification status) stay on the device.
struct Model: Equatable {
    var tab = Page.focus
    var draft = ""
    var minutes = 25
    var live = Session()
    var entries: [Entry] = []
    var organization: [UUID: SessionOrganization] = [:]
    var feedback: [UUID: SessionFeedback] = [:]
    var cloud = true
    var showCloud = false
    var remind = true
    var soundEnabled = true
    var showFeedback = true
    var appearance: AppAppearance = .system
    var saved: Entry?
    var syncState: SyncState = .connecting
    var notificationNote: String?
    var storageWarning: String?
    var syncTitle: String { syncState.title }
    var syncDetail: String { syncState.detail }
    var syncIcon: String { syncState.icon }
    var title: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }
    var accent: Color { live.resting ? .tea : .tomato }
    var currentGoal: Int { live.idle ? minutes : displayedSession.target }

    var nextRoundMinutes: Int {
        guard !live.idle else { return minutes }
        return organization[live.sessionID]?.focusMinutes ?? live.configuredMinutes ?? Int(live.roundGoal / 60)
    }

    /// A discarded attempt has no current countdown. Preview the restart
    /// without changing the persisted timer or taking ownership of its slot.
    var displayedSession: Session {
        guard live.phase == .retry else { return live }
        var preview = live
        preview.target = nextRoundMinutes
        return preview
    }

    /// Continuing a finished timer creates a new visit. Keeping the previous
    /// saved value through a switch lets Archive commit both changes together.
    mutating func resumeSession(_ id: UUID, at date: Date = .now) {
        guard let item = library.first(where: { $0.id == id }) else { return }
        tab = .focus
        guard live.idle || live.sessionID != id else { return }
        guard !item.entries.isEmpty else { return }
        let duration = focusMinutes(for: item)
        if !live.idle { endSession(at: date) } else { saved = nil }
        if item.archived { organization[id, default: SessionOrganization()].placement = .recent }
        live = Session(phase: .running, name: item.name, origin: date,
                       target: duration, parentID: id,
                       startingRound: (item.entries.map(\.lastRound).max() ?? 0) + 1)
        draft = ""
    }

    mutating func startSession(at date: Date = .now) {
        guard live.idle, !title.isEmpty else { return }
        saved = nil
        live = Session(phase: .running, name: title, origin: date, target: minutes)
        draft = ""
        tab = .focus
    }
    mutating func endSession(at date: Date = .now) {
        guard !live.idle else { return }
        saved = live.finish(at: date)
        if let saved { entries.insert(saved, at: 0) }
        live = Session(target: minutes)
        draft = ""
    }
    mutating func continueSession(at date: Date = .now) {
        guard live.resting || live.phase == .retry else { return }
        live.target = nextRoundMinutes
        live.start(at: date)
    }
    mutating func discardRound(ifUnchanged expected: Session, at date: Date = .now) {
        // A retry keeps both the Session ID and the round number. Compare the
        // captured attempt so an old confirmation cannot discard the retry.
        guard live == expected, live.inRound else { return }
        live.discard(at: date)
    }
    mutating func adjust(_ change: Int) {
        guard live.idle || live.inRound else { return }
        let adjusted = min(180, max(1, currentGoal + change))
        if live.idle { minutes = adjusted }
        live.target = adjusted
    }
    mutating func apply(_ archive: Archive) {
        minutes = archive.minutes.value
        remind = archive.remind.value
        let newLive = archive.currentSession ?? Session(target: minutes)
        if live.id != newLive.id { draft = ""; saved = nil }
        live = newLive
        organization = archive.organization
        entries = archive.history
        feedback = archive.feedback
        if let saved, !entries.contains(where: { $0.id == saved.id }) { self.saved = nil }
    }
}

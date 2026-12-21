import SwiftUI

enum AppAppearance: String, CaseIterable {
    case light, dark, system

    var title: String {
        switch self {
        case .light: "浅色"
        case .dark: "深色"
        case .system: "跟随系统"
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
        case .local: "仅存于本机"
        case .connecting: "正在同步…"
        case .current: "iCloud 已同步"
        case .pending: "等待同步"
        case .serverError: "iCloud 暂不可用"
        case .unavailable: "iCloud 不可用"
        case .otherAccount: "iCloud 账户已更换"
        case .damaged: "同步已暂停"
        case .quota: "iCloud 空间不足"
        case .setup: "iCloud 未配置"
        }
    }

    var detail: String {
        switch self {
        case .local: "记录保留在这台设备上。开启后会合并已有记录。"
        case .connecting: "正在核对个人 iCloud 中的专注记录。"
        case .current: "已与个人 iCloud 中的当前 Session、专注记录和计时设置同步。"
        case .serverError: "iCloud 服务暂时无法处理同步请求。记录已保存在本机，稍后会自动重试。"
        case .pending: "暂时无法连接 iCloud，恢复连接后会自动重试。"
        case .unavailable: "请检查系统设置中的 iCloud 登录状态。你仍然可以在本机专注。"
        case .otherAccount: "为保护隐私，已停止上传。请在系统设置中切回原 iCloud 账户。"
        case .damaged: "无法读取记录。为保留原数据，已暂停同步。请检查应用版本和本机空间。"
        case .quota: "请腾出 iCloud 存储空间。本机计时不受影响。"
        case .setup: "当前安装版本无法使用 iCloud。你仍然可以在本机专注。"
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
    var today: [Entry] { savedEntries(on: .now, calendar: .current) }
    var currentGoal: Int { live.idle ? minutes : live.target }

    private func savedEntries(on date: Date, calendar: Calendar) -> [Entry] {
        guard let day = calendar.dateInterval(of: .day, for: date) else { return [] }
        return entries.filter { $0.date >= day.start && $0.date < day.end }
    }

    func todayTotals(at date: Date, calendar: Calendar = .current) -> FocusTotals {
        let saved = savedEntries(on: date, calendar: calendar)
        let totals = saved.reduce(FocusTotals()) { $0 + $1.totals }
        guard !live.idle, calendar.isDate(live.origin, inSameDayAs: date),
              !saved.contains(where: { $0.id == live.id }) else { return totals }
        return totals + live.focusTotals(at: date)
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
        if live.resting { live.target = minutes }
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
        let newLive = archive.active?.value ?? Session(target: minutes)
        if live.id != newLive.id { draft = ""; saved = nil }
        live = newLive
        entries = archive.history
        feedback = archive.feedback
        if let saved, !entries.contains(where: { $0.id == saved.id }) { self.saved = nil }
    }
}

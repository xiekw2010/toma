import Foundation
import CloudKit
import SwiftUI

/// One store is shared by the app, all windows and the Mac menu. Persist only
/// on a transition, never on a display tick or while typing a draft.
@MainActor
final class Store: ObservableObject {
    @Published private(set) var model = Model()
    #if os(macOS)
    @Published private(set) var feedbackEntryID: UUID?
    #endif

    private let disk: DiskStore
    private let service: (any CloudService)?
    private let reminders: Reminders?
    #if os(iOS)
    private var liveTimer: LiveTimer?
    private var watchLink: PhoneWatchLink?
    #endif
    private var file = DeviceFile()
    private var readable = true
    private var refresh: Task<Void, Never>?
    private var nextSync: Task<Void, Never>?
    private var pendingNote: Task<Void, Never>?
    private var syncing = false
    private var requested = false
    private var generation = 0
    private var failureCount = 0
    private var retryAfter = Date.distantPast

    var binding: Binding<Model> {
        Binding(get: { self.model }, set: { self.replace($0) })
    }

    convenience init() {
        let root = URL.applicationSupportDirectory.appendingPathComponent("Toma", isDirectory: true)
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-TomaUITest"), i + 1 < args.count, let run = UUID(uuidString: args[i + 1]) {
            self.init(disk: DiskStore(url: URL.temporaryDirectory.appendingPathComponent("test-\(run).plist")))
            #if os(iOS)
            if args.contains("-TomaPairWatch") { watchLink = PhoneWatchLink(store: self) }
            #endif
            // Begin an isolated UI test close to a real deadline. Neither the
            // wall clock nor the production interval or reminder code changes.
            if model.live.idle, let fixture = args.firstIndex(of: "-TomaDeadlineFixture"),
               fixture + 1 < args.count, ["focus", "rest"].contains(args[fixture + 1]) {
                var seeded = model
                seeded.draft = "Deadline"
                let resting = args[fixture + 1] == "rest"
                let boundary = Date.now.addingTimeInterval(9 - (resting ? 300 : 0))
                seeded.startSession(at: boundary.addingTimeInterval(-1500))
                if resting { seeded.live.takeBreak(at: boundary) }
                replace(seeded)
            }
            return
        }
        if NSClassFromString("XCTestCase") != nil || NSClassFromString("XCTest.XCTestCase") != nil {
            self.init(disk: DiskStore(url: URL.temporaryDirectory.appendingPathComponent("unit-\(UUID()).plist")))
            return
        }
        #endif
        self.init(disk: DiskStore(url: root.appendingPathComponent("sessions.plist")),
                  service: PrivateCloud(), reminders: Reminders())
        #if os(iOS)
        liveTimer = LiveTimer()
        watchLink = PhoneWatchLink(store: self)
        #endif
    }

    init(disk: DiskStore, service: (any CloudService)? = nil, reminders: Reminders? = nil) {
        self.disk = disk
        self.service = service
        self.reminders = reminders
        do {
            file = try disk.load()
        } catch {
            readable = false
            model.storageWarning = tr("读取记录失败，已保护原文件。当前操作暂时只保留在内存中。", "Couldn’t read your records. The original file is safe. Changes are only in memory.")
        }
        if service == nil { file.cloudEnabled = false }
        model.cloud = file.cloudEnabled
        model.soundEnabled = file.soundEnabled ?? true
        model.showFeedback = file.showFeedback ?? true
        model.appearance = file.appearance.flatMap(AppAppearance.init(rawValue:)) ?? .system
        model.syncState = !readable ? .damaged : model.cloud ? .connecting : .local
        model.apply(file.archive)
    }

    /// Only the initiating window receives the presentation request. A synced
    /// finish only updates history, and an empty Session has nothing to rate.
    func finishSession(_ id: UUID, at date: Date = .now) -> Entry? {
        guard !model.live.idle, model.live.id == id else { return nil }
        var next = model
        next.endSession(at: date)
        replace(next, now: date)
        #if os(iOS)
        if model.saved?.id == id, model.storageWarning == nil, model.remind, model.soundEnabled {
            reminders?.playCompletion()
        }
        #endif
        return model.showFeedback && model.storageWarning == nil ? model.saved : nil
    }

    func replace(_ new: Model, now: Date = .now) {
        let previous = model
        let soundChanged = previous.soundEnabled != new.soundEnabled
        let sharedChange = previous.live != new.live || previous.minutes != new.minutes ||
            previous.remind != new.remind || previous.cloud != new.cloud || previous.organization != new.organization
        let localChange = soundChanged || previous.showFeedback != new.showFeedback ||
            previous.appearance != new.appearance
        guard sharedChange || localChange else {
            model = new
            return
        }
        file.archive.update(from: previous, to: new, now: now)
        var next = new
        // No history remains if a first attempt was pinned or renamed and
        // then discarded. Do not retain its name as orphaned metadata.
        if !previous.live.idle, previous.live.id != new.live.id,
           new.organization[previous.live.sessionID] != nil,
           !new.entries.contains(where: { $0.sessionID == previous.live.sessionID }) {
            file.archive.retireSession(previous.live.sessionID)
            next.organization[previous.live.sessionID] = nil
        }
        if new.showFeedback, !previous.live.idle, new.live.id != previous.live.id,
           let entry = new.saved, entry.id == previous.live.id,
           let initial = file.archive.seedFeedback(for: entry.id) {
            // Save the default with the Session so closing the sheet/window
            // (including a swipe or quitting the app) needs no submit action.
            next.feedback[entry.id] = initial
        }
        model = next
        #if os(iOS)
        if next.displayedSession != previous.displayedSession { liveTimer?.reconcile(next.displayedSession) }
        if new.live != previous.live || new.minutes != previous.minutes || new.remind != previous.remind || new.organization != previous.organization {
            watchLink?.publish()
        }
        #endif
        file.cloudEnabled = new.cloud
        file.soundEnabled = new.soundEnabled
        file.showFeedback = new.showFeedback
        file.appearance = new.appearance.rawValue
        if new.cloud != previous.cloud {
            resetSync()
            model.syncState = new.cloud ? .connecting : .local
        }
        if new.live != previous.live || new.remind != previous.remind || soundChanged {
            // A first local interaction can be a resume or break after handoff.
            // Passive refresh and cloud merges never ask for authorization.
            let startingTimer = new.live.ticking && previous.live.phase != new.live.phase
            updateAlarm(ask: new.remind && (!previous.remind || startingTimer ||
                                           (soundChanged && new.soundEnabled)))
        }
        guard persist(), new.cloud, sharedChange else { return }
        if model.syncState == .current { model.syncState = .connecting }
        requestSync()
    }

    #if os(macOS)
    func selectFeedback(_ id: UUID) {
        guard feedbackEntryID != id else { return }
        flushFeedback()
        feedbackEntryID = id
    }
    #endif

    /// Merge an individual field into the latest value, including edits that
    /// arrived from another window or device while this editor was open.
    func editFeedback(for id: UUID, typing: Bool = false, _ edit: (inout SessionFeedback) -> Void) {
        var value = model.feedback[id] ?? SessionFeedback()
        edit(&value)
        guard file.archive.setFeedback(value, for: id) else { return }
        model.feedback[id] = value == SessionFeedback() ? nil : value
        pendingNote?.cancel()
        if typing {
            pendingNote = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                self?.flushFeedback()
            }
        } else {
            saveFeedback()
        }
    }

    func flushFeedback() {
        guard pendingNote != nil else { return }
        pendingNote?.cancel()
        saveFeedback()
    }

    private func saveFeedback() {
        pendingNote = nil
        guard persist(), model.cloud else { return }
        if model.syncState == .current { model.syncState = .connecting }
        requestSync()
    }

    /// Match the exact record the user confirmed. Never infer deletions from
    /// a shorter history in a stale window, or publish a failed disk write.
    func deleteEntry(_ entry: Entry) throws {
        guard readable else { throw StoreError.unreadable }
        var updated = file
        guard updated.archive.deleteEntry(entry) else {
            if model.entries.contains(where: { $0.id == entry.id }) { throw StoreError.entryChanged }
            return // Already deleted in another window.
        }
        let id = entry.sessionID
        if !model.entries.contains(where: { $0.sessionID == id && $0.id != entry.id }),
           model.live.idle || model.live.sessionID != id {
            updated.archive.retireSession(id)
        }
        try commitDeletion(updated)
    }

    func deleteSession(_ item: SessionItem) throws {
        guard readable else { throw StoreError.unreadable }
        guard model.live.idle || model.live.sessionID != item.id,
              model.library.first(where: { $0.id == item.id }) == item else { throw StoreError.entryChanged }
        var updated = file
        for entry in item.entries {
            guard updated.archive.deleteEntry(entry) else { throw StoreError.entryChanged }
        }
        updated.archive.retireSession(item.id)
        try commitDeletion(updated)
    }

    private func commitDeletion(_ updated: DeviceFile) throws {
        try disk.save(updated)
        file = updated
        var next = model
        next.apply(updated.archive)
        next.storageWarning = nil
        if next.syncState == .current || next.syncState == .damaged {
            next.syncState = next.cloud ? .connecting : .local
        }
        model = next
        #if os(iOS)
        watchLink?.publish()
        #endif
        requestSync()
    }

    @discardableResult
    private func persist() -> Bool {
        guard readable else { return false }
        do {
            try disk.save(file)
            if model.storageWarning != nil { model.storageWarning = nil }
            return true
        } catch {
            model.storageWarning = tr("保存失败，请检查本机存储空间。本次更改暂时只保留在内存中。", "Couldn’t save changes. Check your available storage. Changes are only in memory.")
            model.syncState = .damaged
            return false
        }
    }

    #if os(macOS)
    func hasDesktopBanner(for deadline: Date) async -> Bool {
        await reminders?.hasDesktopBanner(for: deadline) == true
    }
    #endif

    func setLanguage(_ value: AppLanguage) {
        guard AppLanguage.preference != value else { return }
        AppLanguage.preference = value
        updateAlarm(ask: false)
        #if os(iOS)
        liveTimer?.reconcile(model.displayedSession)
        watchLink?.publish(force: true)
        #endif
    }

    private func updateAlarm(ask: Bool) {
        reminders?.reconcile(deadline: model.live.deadline, resting: model.live.resting,
                             enabled: model.remind, sound: model.soundEnabled, requestPermission: ask) { [weak self] note in
            if self?.model.notificationNote != note { self?.model.notificationNote = note }
        }
    }

    func setForeground(_ active: Bool) {
        if !active { flushFeedback() }
        #if os(iOS)
        liveTimer?.setForeground(active, session: model.displayedSession)
        if active { watchLink?.publish() }
        #endif
        refresh?.cancel()
        if model.storageWarning != nil && readable { persist() }
        guard active else { return }
        updateAlarm(ask: false)
        guard service != nil else { return }
        requestSync()
        refresh = Task { [weak self] in
            while !Task.isCancelled {
                let seconds = self?.model.live.idle == false ? 10 : 30
                do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
                guard let self else { return }
                self.requestSync()
            }
        }
    }

    private func resetSync() {
        generation += 1
        nextSync?.cancel()
        requested = false
        failureCount = 0
        retryAfter = .distantPast
    }

    func accountChanged() {
        resetSync()
        guard model.cloud else { return }
        model.syncState = .connecting
        requestSync()
    }

    private func requestSync() {
        guard model.cloud, service != nil, readable else { return }
        requested = true
        guard !syncing else { return }
        nextSync?.cancel()
        nextSync = Task { [weak self] in
            guard !Task.isCancelled else { return }
            await self?.synchronize()
        }
    }

    /// Coalesce changes during I/O. Always merge the reply into the *latest*
    /// local state so a delayed response cannot undo a pause, finish or new task.
    func synchronize() async {
        guard !syncing, let service, model.cloud, readable, retryAfter <= .now else { return }
        syncing = true
        requested = false
        defer {
            syncing = false
            if requested { requestSync() }
        }
        let ticket = generation
        do {
            let owner = try await service.account()
            guard ticket == generation, !Task.isCancelled else { return }
            if let existing = file.owner, existing != owner { throw StoreError.accountChanged }
            if file.owner == nil || model.storageWarning != nil {
                file.owner = owner
                guard persist() else { return }
            }
            let sent = file.archive
            let response = try await service.reconcile(sent, owner: owner)
            guard ticket == generation, !Task.isCancelled else { return }
            // The system account may change while CloudKit is reading, before
            // the account-change notification reaches this window. Never merge
            // an incoming archive into the previous account's file in that case.
            if response != sent {
                let currentOwner = try await service.account()
                guard ticket == generation, !Task.isCancelled else { return }
                guard currentOwner == owner else { throw StoreError.accountChanged }
            }
            failureCount = 0
            let merged = file.archive.merged(with: response)
            if file.archive != merged {
                file.archive = merged
                model.apply(merged)
                #if os(iOS)
                liveTimer?.reconcile(model.displayedSession)
                watchLink?.publish()
                #endif
                updateAlarm(ask: false)
                guard persist() else { return }
            }
            if merged != response { requested = true }
            let state: SyncState = requested ? .connecting : .current
            if model.syncState != state { model.syncState = state }
        } catch {
            guard ticket == generation, !Task.isCancelled else { return }
            let state = SyncState.failure(error)
            // Respect CloudKit retry guidance and avoid polling a rejected operation.
            if state == .serverError || (error as? CKError)?.retryAfterSeconds != nil {
                failureCount = min(6, failureCount + 1)
                let delay = max((error as? CKError)?.retryAfterSeconds ?? 0, Double(5 << failureCount))
                retryAfter = .now.addingTimeInterval(delay)
            }
            if model.syncState != state { model.syncState = state }
        }
    }
}

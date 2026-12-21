import Foundation
import CloudKit
import SwiftUI

/// One store is shared by the app, all windows and the Mac menu. Persist only
/// on a transition, never on a display tick or while typing a draft.
@MainActor
final class Store: ObservableObject {
    @Published private(set) var model = Model()
    private let disk: DiskStore
    private let service: (any CloudService)?
    private let reminders: Reminders?
    #if os(iOS)
    private var liveTimer: LiveTimer?
    #endif
    private var file = DeviceFile()
    private var readable = true
    private var refresh: Task<Void, Never>?
    private var nextSync: Task<Void, Never>?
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
            model.storageWarning = "读取记录失败，已保护原文件。当前操作暂时只保留在内存中。"
        }
        if service == nil { file.cloudEnabled = false }
        model.cloud = file.cloudEnabled
        model.syncState = !readable ? .damaged : model.cloud ? .connecting : .local
        model.apply(file.archive)
    }

    func replace(_ new: Model, now: Date = .now) {
        let previous = model
        model = new
        guard previous.live != new.live || previous.minutes != new.minutes ||
              previous.remind != new.remind || previous.cloud != new.cloud else { return }
        file.archive.update(from: previous, to: new, now: now)
        #if os(iOS)
        if new.live != previous.live { liveTimer?.reconcile(new.live) }
        #endif
        file.cloudEnabled = new.cloud
        if new.cloud != previous.cloud {
            resetSync()
            model.syncState = new.cloud ? .connecting : .local
        }
        if new.live != previous.live || new.remind != previous.remind {
            updateAlarm(ask: new.remind && (!previous.remind || (previous.live.idle && !new.live.idle)))
        }
        guard persist(), new.cloud else { return }
        if model.syncState == .current { model.syncState = .connecting }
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
            model.storageWarning = "保存失败，请检查本机存储空间。本次更改暂时只保留在内存中。"
            model.syncState = .damaged
            return false
        }
    }

    private func updateAlarm(ask: Bool) {
        reminders?.reconcile(deadline: model.live.deadline, resting: model.live.resting,
                             enabled: model.remind, requestPermission: ask) { [weak self] note in
            if self?.model.notificationNote != note { self?.model.notificationNote = note }
        }
    }

    func setForeground(_ active: Bool) {
        #if os(iOS)
        liveTimer?.setForeground(active, session: model.live)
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
                liveTimer?.reconcile(model.live)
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

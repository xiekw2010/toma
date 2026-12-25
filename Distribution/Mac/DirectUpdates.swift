import AppKit
import Combine
import Sparkle
import SwiftUI

/// One scheduler for the main window, application menu and menu bar. Only the
/// direct-download project links this file or Sparkle.
@MainActor
final class DirectUpdates: NSObject, ObservableObject, SPUUpdaterDelegate, @MainActor SPUStandardUserDriverDelegate {
    static let shared = DirectUpdates()
    private lazy var controller = SPUStandardUpdaterController(
        startingUpdater: false, updaterDelegate: self, userDriverDelegate: self
    )
    private var updater: SPUUpdater { controller.updater }
    private weak var store: Store?
    private var observers = Set<AnyCancellable>()
    private var reflection: UUID?
    @Published private var blocked = true
    @Published private var reminder = UpdateReminder()
    @Published private var available = false
    @Published private(set) var lastUpdateCheckDate: Date?
    @Published private(set) var displayVersion = ""

    var automaticallyChecksForUpdates: Bool {
        get { updater.automaticallyChecksForUpdates }
        set {
            objectWillChange.send()
            updater.automaticallyChecksForUpdates = newValue
            if !newValue { reminder.acknowledge() }
        }
    }

    var automaticallyDownloadsUpdates: Bool {
        get { updater.automaticallyDownloadsUpdates }
        set {
            objectWillChange.send()
            updater.automaticallyDownloadsUpdates = newValue
        }
    }

    var canCheckForUpdates: Bool { available && !blocked }
    var updateReady: Bool { reminder.ready }
    var showReminder: Bool { reminder.pending && canCheckForUpdates && automaticallyChecksForUpdates }

    func start(store: Store) {
        guard self.store == nil else { return }
        self.store = store
        #if DEBUG
        if NSClassFromString("XCTestCase") != nil || NSClassFromString("XCTest.XCTestCase") != nil ||
            CommandLine.arguments.contains("-TomaUITest") { return }
        #endif
        store.$model.map { [weak self] model in
            UpdateAvailability(model, editingReflection: self?.reflection != nil).busy
        }.removeDuplicates().sink { [weak self] busy in self?.setBusy(busy) }.store(in: &observers)
        updater.publisher(for: \.canCheckForUpdates).assign(to: &$available)
        updater.publisher(for: \.lastUpdateCheckDate).assign(to: &$lastUpdateCheckDate)
        controller.startUpdater()
        #if TOMA_REHEARSAL
        Rehearsal.start(self, updater: updater, store: store)
        #endif
    }

    // Keep the guard synchronous even when the primary window is closed.
    // On finish the store becomes idle just before SwiftUI opens the editor.
    private var busyNow: Bool {
        guard let store else { return true }
        return UpdateAvailability(store.model, editingReflection: reflection != nil).busy
    }

    private var settle: Task<Void, Never>?
    private func setBusy(_ busy: Bool) {
        settle?.cancel()
        if busy {
            blocked = true
        } else {
            settle = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                guard let self, !busyNow else { return }
                blocked = false
            }
        }
    }

    func reflecting(_ entry: UUID, visible: Bool) {
        // Selecting another reflection can dismiss the previous editor later.
        guard visible || reflection == entry else { return }
        reflection = visible ? entry : nil
        setBusy(busyNow)
    }

    func checkForUpdates() {
        guard canCheckForUpdates, !busyNow else { return }
        reminder.acknowledge()
        updater.checkForUpdates()
    }

    func remindLater() { reminder.acknowledge() }

    // A scheduled check never orders a window in front. Manual checks use
    // Sparkle's built-in progress, error, release notes and restart UI.
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool
    ) -> Bool { false }

    func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState
    ) {
        if handleShowingUpdate {
            reminder.acknowledge()
        } else {
            notice(update, ready: false)
        }
    }

    func standardUserDriverWillFinishUpdateSession() {
        reminder.clear()
    }

    private func notice(_ item: SUAppcastItem, ready: Bool) {
        displayVersion = item.displayVersionString
        reminder.received(build: item.versionString, ready: ready)
    }

    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        notice(item, ready: true)
        // Keep the scheduled checks alive and let Sparkle install on natural
        // termination. Taking its block would suspend the scheduler indefinitely.
        return false
    }

    func updaterShouldRelaunchApplication(_ updater: SPUUpdater) -> Bool {
        // A timer could have started from the tray while the update UI was open.
        guard !blocked, !busyNow else { return false }
        store?.flushFeedback()
        return !busyNow
    }

    #if TOMA_REHEARSAL
    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        print("Rehearsal update cycle ended:", error)
    }
    #endif
}

struct UpdateNotice: View {
    @ObservedObject private var updates = DirectUpdates.shared

    var body: some View {
        if updates.showReminder {
            HStack {
                let version = "Toma " + updates.displayVersion
                Label(updates.updateReady
                      ? tr("\(version) 已准备就绪", "\(version) is ready to install")
                      : tr("发现新版本 \(version)", "\(version) is available"),
                      systemImage: "arrow.down.circle")
                Spacer()
                Button(tr("稍后提醒", "Remind Me Later")) { updates.remindLater() }
                Button(tr("查看更新…", "View Update…")) { updates.checkForUpdates() }
                    .buttonStyle(.glassProminent)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(.bar)
        }
    }
}

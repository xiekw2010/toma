#if TOMA_REHEARSAL
import AppKit
import Sparkle

/// Only copied into the disposable Mac app, never into a distribution build.
@MainActor
enum Rehearsal {
    static func start(_ updates: DirectUpdates, updater: SPUUpdater, store: Store) {
        guard Bundle.main.bundleIdentifier?.hasPrefix("com.xiekw2010.toma.rehearsal") == true,
              updater.feedURL?.host == "127.0.0.1" else { exit(21) }
        _ = Task {
            if CommandLine.arguments.contains("-VerifyAfterUpgrade") {
                try await Task.sleep(for: .seconds(1))
                guard store.model.entries.count == 1, let entry = store.model.entries.first,
                      entry.name == "Toma fixture", store.model.live.idle,
                      store.model.feedback[entry.id]?.note == "Upgrade test" else { exit(22) }
                print("PASS reopened with original entry and reflection")
                NSApp.terminate(nil)
                return
            }
            guard updates.automaticallyChecksForUpdates && updates.automaticallyDownloadsUpdates
                  && store.model.entries.isEmpty else { exit(23) }
            var model = store.model
            model.draft = "Toma fixture"
            model.startSession(at: .now.addingTimeInterval(-20))
            store.replace(model)
            guard !updates.canCheckForUpdates && !updates.updaterShouldRelaunchApplication(updater) else { exit(24) }
            try await Task.sleep(for: .seconds(1))
            if !updater.sessionInProgress, updater.lastUpdateCheckDate == nil, !updates.updateReady {
                updater.checkForUpdatesInBackground()
            }
            for _ in 0..<180 {
                if updates.updateReady { break }
                try await Task.sleep(for: .milliseconds(500))
            }
            guard updates.updateReady, !updates.showReminder,
                  let entry = store.finishSession(model.live.id) else { exit(25) }
            updates.reflecting(entry.id, visible: true)
            store.editFeedback(for: entry.id, typing: true) { $0.note = "Upgrade test" }
            try await Task.sleep(for: .seconds(1))
            guard !updates.showReminder && !updates.updaterShouldRelaunchApplication(updater) else { exit(26) }
            store.flushFeedback()
            updates.reflecting(entry.id, visible: false)
            try await Task.sleep(for: .seconds(2))
            guard updates.showReminder, updates.lastUpdateCheckDate != nil else { exit(27) }
            updates.remindLater()
            guard !updates.showReminder else { exit(28) }
            print("PASS downloaded while busy, deferred through reflection, reminded once. Quitting.")
            NSApp.terminate(nil)
        }
    }
}
#endif

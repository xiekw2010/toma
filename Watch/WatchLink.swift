import Foundation
import SwiftUI
import WatchConnectivity

/// The phone persists and acknowledges each action. Never queue an offline
/// button press to run against a different round later.
@MainActor
final class WatchLink: NSObject, ObservableObject, WCSessionDelegate {
    @Published private(set) var snapshot: WatchSnapshot?
    @Published private(set) var additional: [WatchShortcut] = []
    @Published private(set) var connected = false
    @Published private(set) var busy = false
    @Published var issue: String?

    private let session = WCSession.default
    private var pending: (id: UUID, action: WatchAction)?
    private var timeout: Task<Void, Never>?
    private var active = false

    func showLess(pinned: Bool) {
        additional.removeAll { $0.pinned == pinned }
    }

    override init() {
        super.init()
        session.delegate = self
        session.activate()
    }

    func setActive(_ value: Bool) {
        active = value
        if value { refresh() }
    }

    // Give WatchConnectivity time to deliver the latest application context
    // on a cold background launch. Never send a command from a refresh task.
    func receiveBackgroundUpdate() async {
        if session.activationState == .notActivated { session.activate() }
        let limit = ContinuousClock.now.advanced(by: .seconds(5))
        while session.activationState != .activated || session.hasContentPending {
            guard ContinuousClock.now < limit else { return }
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
        }
        receive(session.receivedApplicationContext["timer"] as? Data)
    }

    func refresh() {
        guard session.activationState == .activated else {
            if session.activationState == .notActivated { session.activate() }
            return
        }
        receive(session.receivedApplicationContext["timer"] as? Data)
        guard session.isReachable else {
            if pending?.action == .refresh { clearPending() }
            connected = false
            return
        }
        if active && pending == nil { transmit(.refresh, revision: nil) }
    }

    func send(_ action: WatchAction, revision: UUID) {
        guard connected, !busy else { return }
        // A newer push can arrive between rendering a button and its tap.
        guard revision == snapshot?.revision else {
            issue = WatchIssue.stale.message
            return
        }
        if case .start(let name) = action,
           name.utf8.count > WatchSnapshot.titleByteLimit || name.count > WatchSnapshot.titleLimit {
            issue = WatchIssue.longTitle.message
            return
        }
        if pending?.action == .refresh { clearPending() }
        transmit(action, revision: revision)
    }

    private func transmit(_ action: WatchAction, revision: UUID?) {
        guard pending == nil else { return }
        guard session.activationState == .activated, session.isReachable else {
            connected = false
            return
        }
        let request = WatchRequest(action: action, revision: revision)
        guard let data = try? PropertyListEncoder().encode(request) else { return }
        let id = UUID()
        pending = (id, action)
        busy = action != .refresh || !connected
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            self?.complete(id, action: action, data: nil)
        }
        session.sendMessageData(data) { [weak self] reply in
            Task { @MainActor in self?.complete(id, action: action, data: reply) }
        } errorHandler: { [weak self] _ in
            Task { @MainActor in self?.complete(id, action: action, data: nil) }
        }
    }

    private func clearPending() {
        pending = nil
        timeout?.cancel()
        busy = false
    }

    private func complete(_ id: UUID, action: WatchAction, data: Data?) {
        guard pending?.id == id else { return }
        clearPending()
        guard let data, let result = try? PropertyListDecoder().decode(WatchReply.self, from: data) else {
            connected = false
            if action != .refresh {
                issue = tr("未收到 iPhone 确认，请重连后核对计时。", "No reply from your iPhone. Reconnect and check the timer.")
            }
            return
        }
        accept(result.snapshot)
        if case .more(let cursor) = action, let page = result.additional,
           snapshot?.revision == result.snapshot.revision, let pinned = page.first?.pinned,
           ((result.snapshot.shortcuts ?? []) + additional).last(where: { $0.pinned == pinned })?.id == cursor {
            additional += page
        }
        connected = session.isReachable
        if let error = result.error {
            issue = result.errorCode.flatMap(WatchIssue.init(rawValue:))?.message ?? error
        }
    }

    private func receive(_ data: Data?, live: Bool = false) {
        guard let data, let next = try? PropertyListDecoder().decode(WatchSnapshot.self, from: data) else { return }
        accept(next)
        if live && session.isReachable {
            if pending?.action == .refresh { clearPending() }
            connected = true
        }
    }

    private func accept(_ next: WatchSnapshot) {
        if let current = snapshot, current.timestamp >= next.timestamp { return }
        if let raw = next.language, let language = AppLanguage(rawValue: raw), language != AppLanguage.preference {
            AppLanguage.preference = language
            issue = nil
        }
        if snapshot?.revision != next.revision { additional = [] }
        snapshot = next
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState,
                             error: Error?) {
        guard state == .activated else { return }
        Task { @MainActor [weak self] in self?.refresh() }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor [weak self] in self?.refresh() }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        let data = context["timer"] as? Data
        Task { @MainActor [weak self] in self?.receive(data) }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessageData data: Data) {
        Task { @MainActor [weak self] in self?.receive(data, live: true) }
    }
}

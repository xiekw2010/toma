#if os(iOS)
import Foundation
import WatchConnectivity

/// Only the phone writes Session data. Send state on transitions, not on clock ticks.
@MainActor
final class PhoneWatchLink: NSObject, WCSessionDelegate {
    private let commands: WatchCommands
    private let session: WCSession
    private var lastPublished: UUID?

    init?(store: Store) {
        guard WCSession.isSupported() else { return nil }
        commands = WatchCommands(store: store)
        session = .default
        super.init()
        session.delegate = self
        session.activate()
    }

    func publish(force: Bool = false) {
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else { return }
        let state = commands.snapshot()
        guard force || lastPublished != state.revision,
              let data = try? PropertyListEncoder().encode(state) else { return }
        // Context replaces old snapshots even while the Watch isn't running.
        // A message also updates an open dial without waiting for background delivery.
        do {
            try session.updateApplicationContext(["timer": data])
            lastPublished = state.revision
        } catch {
            lastPublished = nil
        }
        if session.isReachable {
            session.sendMessageData(data, replyHandler: nil, errorHandler: nil)
        }
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState,
                             error: Error?) {
        if state == .activated { Task { @MainActor [weak self] in self?.publish(force: true) } }
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor [weak self] in self?.publish(force: true) }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        if session.isReachable { Task { @MainActor [weak self] in self?.publish(force: true) } }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }

    nonisolated func session(_ session: WCSession, didReceiveMessageData data: Data,
                             replyHandler: @escaping (Data) -> Void) {
        Task { @MainActor [weak self] in
            guard let self, self.session.activationState == .activated, data.count <= 16_384,
                  let request = try? PropertyListDecoder().decode(WatchRequest.self, from: data) else {
                replyHandler(Data())
                return
            }
            let reply = self.commands.respond(to: request)
            replyHandler((try? PropertyListEncoder().encode(reply)) ?? Data())
        }
    }
}
#endif

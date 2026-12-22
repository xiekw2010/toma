import SwiftUI

@main
struct TomaWatchApp: App {
    @StateObject private var link: WatchLink
    @Environment(\.scenePhase) private var phase

    init() {
        // A background delivery may arrive before WatchHome is on screen.
        let connection = WatchLink()
        _link = StateObject(wrappedValue: connection)
    }

    var body: some Scene {
        WindowGroup {
            WatchHome(link: link)
                .environment(\.locale, AppLanguage.current.locale)
                .onChange(of: phase, initial: true) { link.setActive(phase == .active) }
        }
        .backgroundTask(.watchConnectivity) {
            await link.receiveBackgroundUpdate()
        }
    }
}

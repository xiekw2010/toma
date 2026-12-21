import CloudKit
import SwiftUI
#if os(macOS)
import AppKit
#endif

@main
struct TomaApp: App {
    @StateObject private var store = Store()
    @Environment(\.scenePhase) private var phase

    init() {
        #if DEBUG && os(iOS)
        if CommandLine.arguments.contains("-TomaUITest") {
            // XCUITest waits for animations to stop before dispatching taps.
            // Keep the actual clock running, but skip UIKit transitions in tests.
            UIView.setAnimationsEnabled(false)
        }
        #endif
    }

    private var content: some View {
        Home(model: store.binding)
            .environmentObject(store)
            .onReceive(NotificationCenter.default.publisher(for: .CKAccountChanged)) { _ in
                store.accountChanged()
            }
    }

    var body: some Scene {
        #if os(macOS)
        Window("Toma", id: "toma") { content }
            .defaultSize(width: 1018, height: 674)
            .onChange(of: phase, initial: true) {
                // The timer remains in the menu bar after the last window closes.
                store.setForeground(true)
            }
        WindowGroup("Session 反馈", id: "feedback", for: UUID.self) { $entryID in
            if let entryID {
                FeedbackEditor(entryID: entryID)
                    .environmentObject(store)
            }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        .commandsRemoved()
        MenuBarExtra {
            Tray(model: store.binding)
                .environmentObject(store)
        } label: {
            TrayLabel(live: store.model.live)
        }.menuBarExtraStyle(.menu)
        #else
        WindowGroup { content }
            .onChange(of: phase, initial: true) { store.setForeground(phase == .active) }
        #endif
    }
}

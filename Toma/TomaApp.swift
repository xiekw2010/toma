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
        MenuBarExtra {
            Tray(model: store.binding)
        } label: {
            TrayLabel(live: store.model.live)
        }.menuBarExtraStyle(.menu)
        #else
        WindowGroup { content }
            .onChange(of: phase, initial: true) { store.setForeground(phase == .active) }
        #endif
    }
}

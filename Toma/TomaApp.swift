import CloudKit
import SwiftUI
#if os(macOS)
import AppKit
#endif

#if DEBUG
// Most UI tests use a quiet clock. Interaction tests opt into the same
// animations as a normal launch while keeping the isolated data store.
let isStaticUITest = CommandLine.arguments.contains("-TomaUITest")
    && !CommandLine.arguments.contains("-TomaTestMotion")
#endif

@main
struct TomaApp: App {
    @StateObject private var store: Store
    @Environment(\.scenePhase) private var phase
    #if os(macOS)
    @NSApplicationDelegateAdaptor(TrayDelegate.self) private var trayDelegate
    @Environment(\.openWindow) private var openWindow
    #endif

    init() {
        // A watch message can wake iOS before it creates a window. Install
        // the session delegate now instead of deferring Store to the first view.
        #if TOMA_REHEARSAL
        let initialStore = Store(disk: DiskStore(url: URL.applicationSupportDirectory
            .appendingPathComponent("upgrade-fixture.plist")))
        #else
        let initialStore = Store()
        #endif
        _store = StateObject(wrappedValue: initialStore)
        #if os(macOS)
        // The timer and the single feedback editor have different window roles.
        NSWindow.allowsAutomaticWindowTabbing = false
        #if DEBUG
        if CommandLine.arguments.contains("-TomaUITest") {
            // During on-device UI tests another desktop window may cover
            // the controls between focus and click. Only raise test windows.
            _ = NotificationCenter.default.addObserver(
                forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main
            ) { note in
                MainActor.assumeIsolated {
                    guard let window = note.object as? NSWindow, window.level == .normal,
                          window.styleMask.contains(.titled) else { return }
                    window.level = .floating
                }
            }
        }
        #endif
        #endif
        #if DEBUG && os(iOS)
        if isStaticUITest {
            // XCUITest waits for animations to stop before dispatching taps.
            // Keep the actual clock running, but skip UIKit transitions in tests.
            UIView.setAnimationsEnabled(false)
        }
        #endif
    }

    private var content: some View {
        Home(model: store.binding)
            #if os(macOS) && DEBUG
            // macOS can hide status items in overflow. Exercise the same
            // menu in the test window when the status item is unreachable.
            .overlay(alignment: .topLeading) {
                if CommandLine.arguments.contains("-TomaTestTray") && CommandLine.arguments.contains("-TomaUITest") {
                    Button("Toma") {
                        trayDelegate.tray?.menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
                    }
                    .accessibilityIdentifier("testTray")
                    .fixedSize()
                    .padding(12)
                }
            }
            #endif
            #if os(macOS) && TOMA_DIRECT
            .safeAreaInset(edge: .bottom, spacing: 0) { UpdateNotice() }
            #endif
            .environmentObject(store)
            #if os(macOS)
            .modifier(MacTextSizing())
            #endif
            .environment(\.locale, AppLanguage.current.locale)
            .onReceive(NotificationCenter.default.publisher(for: .CKAccountChanged)) { _ in
                store.accountChanged()
            }
    }

    var body: some Scene {
        #if os(macOS)
        Window("Toma", id: "toma") { content }
            .defaultSize(width: 1018, height: 674)
            .onChange(of: AppLanguage.current) { trayDelegate.tray?.refresh(at: .now) }
            .onChange(of: store.model.appearance, initial: true) {
                // Clear the app override when following macOS. Clearing a per-window
                // SwiftUI preference can leave the content in the previous scheme.
                switch store.model.appearance {
                case .light: NSApp.appearance = NSAppearance(named: .aqua)
                case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
                case .system: NSApp.appearance = nil
                }
            }
            .onChange(of: phase, initial: true) {
                // The timer remains in the menu bar after the last window closes.
                trayDelegate.install(store: store, openWindow: openWindow)
                store.setForeground(true)
                #if os(macOS) && TOMA_DIRECT
                DirectUpdates.shared.start(store: store)
                #endif
            }
            #if os(macOS) && TOMA_DIRECT
            .commands {
                CommandGroup(after: .appInfo) {
                    CheckForUpdatesButton()
                }
            }
            #endif
        Window(tr("专注回顾", "Reflection"), id: "feedback") {
            FeedbackWindow(store: store)
                .modifier(MacTextSizing())
                .environment(\.locale, AppLanguage.current.locale)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        .commandsRemoved()
        #else
        WindowGroup { content }
            .onChange(of: phase, initial: true) { store.setForeground(phase == .active) }
        #endif
    }
}

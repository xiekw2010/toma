import Foundation
import Observation
import Synchronization

/// Language is a presentation choice, never part of a synced focus record.
/// Each process reads its own preference. Watch and Live Activity receive
/// the phone preference separately in their existing snapshots.
nonisolated enum AppLanguage: String, CaseIterable, Codable, Sendable {
    case system, chinese, english

    var title: String {
        switch self {
        case .system: tr("跟随系统", "System")
        case .chinese: "简体中文"
        case .english: "English"
        }
    }

    static func resolve(_ languages: [String]) -> Self {
        for identifier in languages {
            switch Locale(identifier: identifier).language.languageCode?.identifier {
            case "zh": return .chinese
            case "en": return .english
            default: continue
            }
        }
        return .english
    }

    var resolved: Self {
        self == .system ? Self.resolve(Locale.preferredLanguages) : self
    }

    func text(_ chinese: String, _ english: String) -> String {
        resolved == .chinese ? chinese : english
    }

    var locale: Locale {
        let language = resolved == .chinese ? "zh-Hans" : "en"
        let region = Locale.autoupdatingCurrent.region?.identifier
        return Locale(identifier: language + (region.map { "-" + $0 } ?? ""))
    }

    static var preference: Self {
        get { LanguageSelection.shared.value }
        set { LanguageSelection.shared.value = newValue }
    }

    static var current: Self { preference.resolved }
}

/// Observe lookup directly, so switching a picker refreshes already-presented
/// windows without rebuilding their navigation or interrupting a timer.
private final class LanguageSelection: Observable, Sendable {
    static let shared = LanguageSelection()
    private let registrar = ObservationRegistrar()
    private let selection: Mutex<AppLanguage>
    private let key: String?

    private init() {
        #if DEBUG
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "-TomaUITest"), i + 1 < args.count,
           let run = UUID(uuidString: args[i + 1]) {
            let testKey = "testLanguage." + run.uuidString
            key = testKey
            selection = Mutex(UserDefaults.standard.string(forKey: testKey).flatMap(AppLanguage.init)
                              ?? (args.contains("-TomaSystemLanguage") ? .system : .chinese))
            return
        }
        if NSClassFromString("XCTestCase") != nil || NSClassFromString("XCTest.XCTestCase") != nil {
            key = nil
            selection = Mutex(.chinese)
            return
        }
        #endif
        key = "interfaceLanguage"
        selection = Mutex(UserDefaults.standard.string(forKey: "interfaceLanguage")
            .flatMap(AppLanguage.init) ?? .system)
    }

    var value: AppLanguage {
        get {
            registrar.access(self, keyPath: \.value)
            return selection.withLock { $0 }
        }
        set {
            guard value != newValue else { return }
            registrar.withMutation(of: self, keyPath: \.value) {
                selection.withLock {
                    $0 = newValue
                    if let key { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
                }
            }
        }
    }
}

nonisolated func tr(_ chinese: @autoclosure () -> String, _ english: @autoclosure () -> String) -> String {
    AppLanguage.current == .chinese ? chinese() : english()
}

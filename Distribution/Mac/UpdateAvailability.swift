import Foundation

/// Snapshot of things the user would lose or interrupt on a restart.
struct UpdateAvailability: Equatable {
    let busy: Bool

    init(_ model: Model, editingReflection: Bool) {
        busy = !model.live.idle || editingReflection || !model.draft.isEmpty || model.storageWarning != nil
    }
}

/// A scheduled check may finish several times for the same build. Present
/// at most once until a newer build arrives. Never remember a user session.
struct UpdateReminder: Equatable {
    private(set) var build: String?
    private(set) var ready = false
    private var acknowledged: String?

    mutating func received(build: String, ready: Bool) {
        self.ready = ready || (build == self.build && self.ready)
        self.build = build
    }

    mutating func acknowledge() {
        acknowledged = build
    }

    mutating func clear() {
        ready = false
        build = nil
    }

    var pending: Bool { build != nil && build != acknowledged }
}

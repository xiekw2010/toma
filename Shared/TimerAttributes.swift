import ActivityKit
import Foundation

/// Share timing and display language only. Names and reflections stay private.
struct TimerAttributes: ActivityAttributes {
    let sessionID: UUID

    struct ContentState: Codable, Hashable {
        enum Phase: String, Codable { case running, paused, resting, retry }

        let phase: Phase
        let round: Int
        let goal: TimeInterval
        let deadline: Date?
        let reachedGoal: Bool
        let frozenTime: String?
        let frozenProgress: Double?
        // Missing in cards created by versions before the language picker.
        var language: String?
    }
}

import ActivityKit
import Foundation

/// Only timing information crosses the lock screen boundary.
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
    }
}

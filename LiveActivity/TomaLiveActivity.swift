import SwiftUI
import WidgetKit
import ActivityKit

private typealias TimerContext = ActivityViewContext<TimerAttributes>

private extension ActivityViewContext where Attributes == TimerAttributes {
    // WidgetKit runs in a separate process. Each card carries its own preference.
    var language: AppLanguage {
        (state.language.flatMap(AppLanguage.init(rawValue:)) ?? .system).resolved
    }

    var overdue: Bool {
        guard let deadline = state.deadline else { return false }
        return state.reachedGoal || isStale || deadline <= .now
    }

    var title: String {
        switch state.phase {
        case .running: overdue ? language.text("倒计时结束", "Countdown ended") : language.text("专注中", "Focusing")
        case .paused: language.text("已暂停", "Paused")
        case .resting where overdue: language.text("继续休息中", "Still on break")
        case .resting: state.goal > 300 ? language.text("长休息", "Long break") : language.text("短休息", "Short break")
        case .retry: language.text("等待重新开始", "Ready to restart")
        }
    }

    var symbol: String {
        switch state.phase {
        case .running: "timer"
        case .paused: "pause.circle.fill"
        case .resting: "cup.and.saucer.fill"
        case .retry: "arrow.clockwise"
        }
    }

    var tint: Color {
        switch state.phase {
        case .resting: .mint
        case .running: Color(red: 1, green: 0.41, blue: 0.32)
        case .paused, .retry: .orange
        }
    }
}

private struct Clock: View {
    let context: TimerContext
    var compact = false

    var body: some View {
        Group {
            if let deadline = context.state.deadline {
                if context.overdue {
                    Text("+\(deadline, style: .timer)")
                } else {
                    // A dimmed lock screen can defer the stale transition. Never
                    // show a growing, unsigned number as if it were time left.
                    Text(timerInterval: deadline.addingTimeInterval(-context.state.goal)...deadline)
                }
            } else if let frozen = context.state.frozenTime {
                Text(verbatim: frozen)
            } else {
                Text(compact ? context.language.text("待开始", "Ready") : "—")
            }
        }
        .font(.system(size: compact ? 15 : 32, weight: .semibold, design: .rounded))
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.65)
        .multilineTextAlignment(.trailing)
        .frame(width: compact ? 66 : 144, alignment: .trailing)
        .environment(\.locale, context.language.locale)
    }
}

private struct Meter: View {
    let context: TimerContext

    var body: some View {
        Group {
            if let end = context.state.deadline {
                let start = end.addingTimeInterval(-context.state.goal)
                ProgressView(timerInterval: start...end, countsDown: false) {
                    EmptyView()
                } currentValueLabel: {
                    EmptyView()
                }
            } else if let progress = context.state.frozenProgress {
                ProgressView(value: progress)
            }
        }
        .progressViewStyle(.linear)
        .tint(context.tint)
        .accessibilityHidden(true)
    }
}

private struct Status: View {
    let context: TimerContext

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: context.symbol)
                .font(.title2.weight(.semibold))
                .foregroundStyle(context.tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(context.title).font(.headline)
                let round = context.state.round
                let minutes = Int(context.state.goal / 60)
                Text(context.language.text("第 \(round) 轮 · \(minutes) 分钟", "Round \(round) · \(minutes) min"))
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.82))
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.76)
    }
}

@main
struct TomaLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TimerAttributes.self) { context in
            VStack(spacing: 10) {
                HStack(spacing: 4) {
                    Status(context: context)
                    Spacer(minLength: 0)
                    Clock(context: context)
                }
                Meter(context: context)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .activityBackgroundTint(.black.opacity(0.78))
            .foregroundStyle(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Status(context: context).padding(.leading, 6)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Clock(context: context).padding(.trailing, 6)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Meter(context: context).padding(.horizontal, 8)
                }
            } compactLeading: {
                Image(systemName: context.symbol).foregroundStyle(context.tint)
            } compactTrailing: {
                Clock(context: context, compact: true).foregroundStyle(context.tint)
            } minimal: {
                Image(systemName: context.symbol).foregroundStyle(context.tint)
            }
            .keylineTint(context.tint)
        }
    }
}

import ActivityKit
import SwiftUI
import WidgetKit

struct AwakeCheckLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AwakeCheckAttributes.self) { context in
            let countdown = Countdown(context)
            VStack(spacing: 12) {
                HStack(spacing: 12) {
                    CountdownIcon(countdown: countdown).font(.title)
                    CountdownText(countdown: countdown)
                    Spacer(minLength: 0)
                    CountdownTimer(countdown: countdown, width: 100)
                        .font(.system(.largeTitle, design: .rounded, weight: .medium))
                }
                CountdownBar(countdown: countdown)
            }
            .padding()
        } dynamicIsland: { context in
            let countdown = Countdown(context)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    CountdownIcon(countdown: countdown).font(.title).padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    CountdownTimer(countdown: countdown, width: 80)
                        .font(.system(.title, design: .rounded, weight: .medium))
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        CountdownText(countdown: countdown)
                        CountdownBar(countdown: countdown)
                    }
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                CountdownIcon(countdown: countdown)
            } compactTrailing: {
                CountdownTimer(countdown: countdown, width: 44)
            } minimal: {
                CountdownIcon(countdown: countdown)
            }
            .keylineTint(countdown.tint)
        }
    }
}

/// What to show for the activity's countdown.
private struct Countdown {
    let isAnswering: Bool
    /// The answer countdown stays around until the app opens, so it must read well once over.
    let isOver: Bool
    let range: ClosedRange<Date>

    init(_ context: ActivityViewContext<AwakeCheckAttributes>) {
        let attributes = context.attributes
        isAnswering = attributes.phase == .answering
        isOver = context.isStale || .now >= attributes.endsAt
        range = attributes.startsAt...attributes.endsAt
    }

    var title: String { isAnswering ? "Are you awake?" : "Awake check" }
    var detail: String {
        if isAnswering { return isOver ? "Time's up." : "Tap to answer or the alarm rings again." }
        return "You'll be asked if you're awake."
    }
    var symbol: String { isAnswering ? "alarm.waves.left.and.right.fill" : "alarm.fill" }
    var tint: Color { isAnswering ? .orange : .alarmTint }
}

private struct CountdownIcon: View {
    let countdown: Countdown

    var body: some View {
        Image(systemName: countdown.symbol)
            .foregroundStyle(countdown.tint)
            .accessibilityLabel(countdown.title)
    }
}

private struct CountdownText: View {
    let countdown: Countdown

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(countdown.title).font(.headline)
            Text(countdown.detail).font(.subheadline).foregroundStyle(.secondary)
        }
    }
}

private struct CountdownTimer: View {
    let countdown: Countdown
    /// Timer text otherwise takes all the width it is offered.
    let width: CGFloat

    var body: some View {
        Text(timerInterval: countdown.range, countsDown: true)
            .monospacedDigit()
            .multilineTextAlignment(.trailing)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(width: width, alignment: .trailing)
            .foregroundStyle(countdown.tint)
    }
}

private struct CountdownBar: View {
    let countdown: Countdown

    var body: some View {
        ProgressView(timerInterval: countdown.range, countsDown: true) {
            EmptyView()
        } currentValueLabel: {
            EmptyView()
        }
        .tint(countdown.tint)
    }
}

#if os(iOS)
import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

struct CookTimerLiveActivityWidget: Widget {
    private static let link = URL(string: "calorietracker://open?dest=cooking")!
    private static let navy = Color(red: 0.10, green: 0.14, blue: 0.25)
    fileprivate static let blue = Color(red: 0.61, green: 0.75, blue: 1)
    fileprivate static let quiet = Color(red: 0.73, green: 0.78, blue: 0.90)

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: CookTimerAttributes.self) { context in
            CookTimerCard(state: context.state, isStale: context.isStale)
                .padding(16)
                .activityBackgroundTint(Self.navy)
                .activitySystemActionForegroundColor(.white)
                .widgetURL(Self.link)
        } dynamicIsland: { context in
            let next = context.state.rows.first { !context.state.isDone($0, isStale: context.isStale) }
            return DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) {
                    CookTimerCard(state: context.state, isStale: context.isStale).padding(.horizontal, 6)
                }
            } compactLeading: {
                Image(systemName: "frying.pan").foregroundStyle(Self.blue)
            } compactTrailing: {
                if let next {
                    CookTimerClock(row: next)
                        .multilineTextAlignment(.trailing)
                        .frame(width: next.end.timeIntervalSinceNow >= 3600 ? 60 : 46, alignment: .trailing)
                        .foregroundStyle(Self.blue)
                } else {
                    Text("Done").foregroundStyle(Self.blue)
                }
            } minimal: {
                Image(systemName: next == nil ? "checkmark" : "frying.pan").foregroundStyle(Self.blue)
            }
            .widgetURL(Self.link)
        }
    }
}

private struct CookTimerClock: View {
    let row: CookTimerAttributes.ContentState.Row

    var body: some View {
        Text(timerInterval: row.start...max(row.start, row.end), countsDown: true).monospacedDigit()
    }
}

private struct CookTimerCard: View {
    let state: CookTimerAttributes.ContentState
    let isStale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: "frying.pan").accessibilityHidden(true)
                Text(state.title).lineLimit(1)
                Spacer(minLength: 4)
                if state.others > 0 { Text("\(state.others) more") }
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(CookTimerLiveActivityWidget.quiet)
            ForEach(state.rows) { row in
                if row.id != state.rows.first?.id { Divider().overlay(.white.opacity(0.15)) }
                line(row)
            }
        }
        // The system allows this card only so much height.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private func line(_ row: CookTimerAttributes.ContentState.Row) -> some View {
        let isDone = state.isDone(row, isStale: isStale)
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                Group {
                    if isDone { Text("Done") } else { CookTimerClock(row: row) }
                }
                .font(.title2.weight(.semibold))
                .foregroundStyle(.white)
                Text(row.step)
                    .font(.caption)
                    .foregroundStyle(CookTimerLiveActivityWidget.quiet)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(intent: AddCookTimerMinuteIntent(row.id)) {
                Text("+ 1 min")
                    .font(.subheadline.weight(.semibold))
                    .fixedSize()
                    .padding(.horizontal, 13)
                    .frame(height: 38)
                    .background(.white.opacity(0.16), in: .capsule)
            }
            .accessibilityLabel("Add 1 minute")
            Button(intent: StopCookTimerIntent(row.id)) {
                Image(systemName: isDone ? "checkmark" : "xmark")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 38, height: 38)
                    .background(.white.opacity(0.16), in: .circle)
            }
            .accessibilityLabel(isDone ? "Clear timer" : "Stop timer")
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
    }
}
#endif

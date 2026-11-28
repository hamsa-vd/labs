import ActivityKit
import SwiftUI
import WidgetKit

struct ReminderLiveActivityView: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ReminderActivityAttributes.self) { context in
            ReminderActivityCard(context: context)
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(Theme.ink)
                .activityBackgroundTint(Theme.bg)
                .widgetURL(ReminderActivityAttributes.logURL(ml: context.state.amountML))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) {
                    ReminderActivityCard(context: context)
                        .foregroundStyle(Theme.ink)
                        .environment(\.colorScheme, .dark)
                        .padding(.horizontal, 8)
                        .padding(.bottom, 4)
                }
            } compactLeading: {
                whale(for: context, size: 24)
            } compactTrailing: {
                Group {
                    if context.isStale {
                        Text("Later")
                            .foregroundStyle(Theme.muted)
                    } else {
                        Text(Volume.format(context.state.amountML))
                            .foregroundStyle(Theme.waterTop)
                    }
                }
                .font(.system(.footnote, design: .rounded, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .environment(\.colorScheme, .dark)
            } minimal: {
                whale(for: context, size: 20)
            }
            .widgetURL(ReminderActivityAttributes.logURL(ml: context.state.amountML))
        }
    }

    private func whale(for context: ActivityViewContext<ReminderActivityAttributes>, size: CGFloat) -> some View {
        WhaleMascot(progress: context.state.progress, size: size, animated: false)
            .environment(\.colorScheme, .dark)
    }
}

private struct ReminderActivityCard: View {
    let context: ActivityViewContext<ReminderActivityAttributes>

    var body: some View {
        HStack(spacing: 12) {
            WhaleMascot(progress: context.state.progress, size: context.isStale ? 30 : 48, animated: false)
            if context.isStale {
                Text("A sip whenever you’re ready.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Time for a sip")
                        .font(.system(.headline, design: .rounded))
                    Text(Volume.format(context.state.amountML))
                        .font(.subheadline.weight(.semibold))
                    ProgressView(value: context.state.progress)
                        .tint(Theme.primary)
                        .accessibilityLabel("Today’s water")
                        .accessibilityValue("\(Volume.format(context.state.consumedML)) of \(Volume.format(context.state.goalML))")
                }
                Button(intent: ReminderDoneIntent(activityID: context.activityID)) {
                    Text("Done")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .foregroundStyle(Theme.primaryInk)
                        .background(Theme.primary, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Logs \(Volume.format(context.state.amountML)) of water")
            }
        }
    }
}

import ActivityKit
import SwiftUI
import WidgetKit

/// Dynamic Island / lock screen rendering for the Reloc location-status
/// Live Activity.
///
/// Color rule (single source of truth, see `dotColor`):
/// - green  = simulated location confirmed effective and state is fresh
/// - red = not yet effective, lost, or state is stale (heartbeat missed)
@main
struct RelocLiveActivityBundle: WidgetBundle {
    var body: some Widget {
        RelocLiveActivityWidget()
    }
}

struct RelocLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RelocActivityAttributes.self) { context in
            // Lock screen / banner presentation.
            LockScreenStatusView(context: context)
                .activityBackgroundTint(Color.black.opacity(0.85))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    StatusDot(isEffective: context.state.isEffective, isStale: context.isStale, size: 14)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.attributes.sessionName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(displayText(context))
                            .font(.headline)
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(updatedText(context))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                StatusDot(isEffective: context.state.isEffective, isStale: context.isStale, size: 12)
            } compactTrailing: {
                Text(context.state.shortText)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(dotColor(isEffective: context.state.isEffective, isStale: context.isStale))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            } minimal: {
                StatusDot(isEffective: context.state.isEffective, isStale: context.isStale, size: 12)
            }
            .keylineTint(dotColor(isEffective: context.state.isEffective, isStale: context.isStale))
        }
    }

    private func displayText(_ context: ActivityViewContext<RelocActivityAttributes>) -> String {
        context.isStale ? context.state.staleText : context.state.statusText
    }

    private func updatedText(_ context: ActivityViewContext<RelocActivityAttributes>) -> String {
        let formatter = DateFormatter()
        formatter.timeStyle = .medium
        formatter.dateStyle = .none
        return formatter.string(from: context.state.updatedAt)
    }
}

private func dotColor(isEffective: Bool, isStale: Bool) -> Color {
    // Stale always wins over a previously-green state: never show a
    // confident green for data we can no longer vouch for.
    if isStale { return .red }
    return isEffective ? .green : .red
}

private struct StatusDot: View {
    let isEffective: Bool
    let isStale: Bool
    var size: CGFloat = 12

    var body: some View {
        Circle()
            .fill(dotColor(isEffective: isEffective, isStale: isStale))
            .frame(width: size, height: size)
            .overlay(
                Circle()
                    .stroke(Color.white.opacity(0.35), lineWidth: 0.5)
            )
            .accessibilityLabel(isEffective && !isStale ? "effective" : "not effective")
    }
}

private struct LockScreenStatusView: View {
    let context: ActivityViewContext<RelocActivityAttributes>

    var body: some View {
        HStack(spacing: 12) {
            StatusDot(isEffective: context.state.isEffective, isStale: context.isStale, size: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(context.isStale ? context.state.staleText : context.state.statusText)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(context.attributes.sessionName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Text(context.state.shortText)
                .font(.caption.weight(.bold))
                .foregroundStyle(.black)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    Capsule().fill(dotColor(isEffective: context.state.isEffective, isStale: context.isStale))
                )
                .lineLimit(1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

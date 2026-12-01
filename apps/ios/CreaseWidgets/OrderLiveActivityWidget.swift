import ActivityKit
import SwiftUI
import WidgetKit

/// The courier trip on the Lock Screen and in the Dynamic Island.
struct OrderLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: OrderActivityAttributes.self) { context in
            TripLockScreenView(attributes: context.attributes, state: context.state)
                .activityBackgroundTint(Color.black.opacity(0.75))
                .activitySystemActionForegroundColor(.white)
                .widgetURL(OrderLink.order(context.attributes.orderId).url)
        } dynamicIsland: { context in
            island(context.attributes, context.state)
        }
    }

    private func island(_ a: OrderActivityAttributes, _ s: OrderActivityAttributes.ContentState) -> DynamicIsland {
        DynamicIsland {
            DynamicIslandExpandedRegion(.leading) {
                TripIcon(size: 44)
            }
            DynamicIslandExpandedRegion(.center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.title).font(.headline).lineLimit(1)
                    Text(s.detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // The order code sits beside the track: in the trailing region it
            // wrapped ("C1F53 / A") or was clipped by the island's corner.
            DynamicIslandExpandedRegion(.bottom) {
                HStack(spacing: 10) {
                    StepTrack(step: s.step, count: a.stepLabels.count, lit: WidgetStyle.accentOnDark,
                              unlit: .white.opacity(0.25))
                    Text(a.shortCode)
                        .font(.caption.weight(.semibold).monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize()
                }
                // Clear of the island's rounded corners on both sides.
                .padding(.horizontal, 10)
                .padding(.top, 4)
            }
        } compactLeading: {
            IslandWidth { limited in
                HStack(spacing: 4) {
                    TripIcon(size: 20)
                    if !limited {
                        Text(s.leg == .pickup ? "Pickup" : "Return")
                            .font(.caption2.weight(.semibold))
                            .lineLimit(1)
                    }
                }
            }
        } compactTrailing: {
            IslandWidth { limited in
                // Narrow island: just the step; otherwise the step out of how many.
                Text(limited ? "\(min(s.step + 1, a.stepLabels.count))" : StepText.of(s.step, a.stepLabels.count))
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(WidgetStyle.accentOnDark)
                    .lineLimit(1)
                    .accessibilityLabel(s.title)
            }
        } minimal: {
            TripIcon(size: 18)
        }
        .widgetURL(OrderLink.order(a.orderId).url)
        .keylineTint(WidgetStyle.accentOnDark)
    }
}

enum StepText {
    /// "2/4": steps are 0-based on the track, 1-based to read.
    static func of(_ step: Int, _ count: Int) -> String {
        "\(min(step + 1, count))/\(count)"
    }
}

/// The Crease app icon, wherever the trip shows: the island's compact and
/// minimal views, the expanded island and the Lock Screen card (owner,
/// 2026-11-30: "Instead of the car that icon should be our app icon"). A
/// bag or a car said which leg it was; the words beside it already do.
///
/// Its own small copy of the icon (BrandIcon, 44 pt at 3x): an extension
/// cannot read the app's AppIcon set, and a Live Activity that carries a
/// large image is not started by the system.
struct TripIcon: View {
    let size: CGFloat

    var body: some View {
        Image("BrandIcon")
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            // The Home Screen icon's corner, to scale.
            .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// Lock Screen and the banner on phones without a Dynamic Island.
struct TripLockScreenView: View {
    let attributes: OrderActivityAttributes
    let state: OrderActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                TripIcon(size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.title).font(.headline).foregroundStyle(.white).lineLimit(1)
                    Text(state.detail).font(.subheadline).foregroundStyle(.white.opacity(0.75)).lineLimit(2)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    Text("crease")
                        .font(.system(size: 15, weight: .bold, design: .serif).italic())
                        .foregroundStyle(WidgetStyle.accentOnDark)
                    Text(attributes.shortCode)
                        .font(.caption.weight(.semibold).monospaced())
                        .foregroundStyle(.white.opacity(0.75))
                }
            }
            StepTrack(step: state.step, count: attributes.stepLabels.count,
                      lit: WidgetStyle.accentOnDark, unlit: .white.opacity(0.25))
            HStack {
                ForEach(Array(attributes.stepLabels.enumerated()), id: \.offset) { i, label in
                    Text(label)
                        .font(.caption2.weight(i == state.step ? .bold : .regular))
                        .foregroundStyle(i == state.step ? .white : .white.opacity(0.6))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            .accessibilityHidden(true)
        }
        .padding(16)
        .accessibilityElement(children: .combine)
    }
}

/// Hands its content whether the Dynamic Island is drawing at a limited width
/// (iOS 27), so the compact views can shorten what they show. Below iOS 27 it
/// is never limited, which is today's behaviour.
struct IslandWidth<Content: View>: View {
    @ViewBuilder let content: (Bool) -> Content

    var body: some View {
        if #available(iOS 27.0, *) {
            LimitedAware(content: content)
        } else {
            content(false)
        }
    }

    @available(iOS 27.0, *)
    private struct LimitedAware: View {
        @Environment(\.isDynamicIslandLimitedInWidth) private var limited
        let content: (Bool) -> Content
        var body: some View { content(limited) }
    }
}

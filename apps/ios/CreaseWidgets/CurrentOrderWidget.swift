import SwiftUI
import WidgetKit

struct GlanceEntry: TimelineEntry {
    let date: Date
    /// Nil: nobody is signed in on this phone.
    let glance: OrderGlance?
}

/// Reads what the app last wrote. The app reloads this widget whenever the
/// order changes, so the timeline never schedules a refresh of its own.
struct GlanceProvider: TimelineProvider {
    func placeholder(in context: Context) -> GlanceEntry {
        GlanceEntry(date: Date(), glance: .sample)
    }

    func getSnapshot(in context: Context, completion: @escaping (GlanceEntry) -> Void) {
        // The gallery preview shows an example, never the customer's order.
        completion(GlanceEntry(date: Date(), glance: context.isPreview ? .sample : OrderGlanceStore.read()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<GlanceEntry>) -> Void) {
        completion(Timeline(entries: [GlanceEntry(date: Date(), glance: OrderGlanceStore.read())], policy: .never))
    }
}

extension OrderGlance {
    static let sample = OrderGlance(
        kind: .order, orderId: nil, shortCode: "A7C219", title: "Out for delivery", detail: "Almost there.",
        shopName: "Fulton Cleaners", step: 3, stepLabels: ["Pickup", "At cleaner", "Cleaning", "Return"],
        needsAction: false, othersInProgress: 0, updatedAt: Date()
    )
}

/// The customer's current order on the Home Screen (and Lock Screen).
struct CurrentOrderWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: OrderGlanceStore.widgetKind, provider: GlanceProvider()) { entry in
            CurrentOrderView(entry: entry)
                .containerBackground(WidgetStyle.canvas, for: .widget)
        }
        .configurationDisplayName("Current Order")
        .description("Where your Crease order is, at a glance.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}

struct CurrentOrderView: View {
    let entry: GlanceEntry
    @Environment(\.widgetFamily) private var family

    private var glance: OrderGlance {
        entry.glance ?? OrderGlance(kind: .locked, orderId: nil, shortCode: nil, title: "Crease",
                                    detail: "Sign in to see your orders.", shopName: nil, step: nil,
                                    stepLabels: [], needsAction: false, othersInProgress: 0, updatedAt: entry.date)
    }

    var body: some View {
        Group {
            switch family {
            case .accessoryRectangular: rectangular
            case .systemMedium: medium
            default: small
            }
        }
        .widgetURL(glance.link.url)
    }

    private var header: some View {
        HStack(spacing: 4) {
            Text("crease")
                .font(.system(size: 13, weight: .bold, design: .serif).italic())
                .foregroundStyle(WidgetStyle.accent)
            if let code = glance.shortCode {
                Text(code).font(.caption2.weight(.semibold)).foregroundStyle(WidgetStyle.muted)
            }
            Spacer(minLength: 0)
            if glance.needsAction {
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundStyle(WidgetStyle.accent)
                    .accessibilityLabel("Needs you")
            }
        }
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            Spacer(minLength: 0)
            Text(glance.title)
                .font(.headline)
                .foregroundStyle(WidgetStyle.ink)
                .lineLimit(3)
                .minimumScaleFactor(0.8)
            if glance.kind == .order {
                StepTrack(step: glance.step, count: glance.stepLabels.count)
                if let shop = glance.shopName {
                    Text(shop).font(.caption2).foregroundStyle(WidgetStyle.muted).lineLimit(1)
                }
            } else {
                Text(glance.detail).font(.caption2).foregroundStyle(WidgetStyle.muted).lineLimit(3)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var medium: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            Spacer(minLength: 0)
            Text(glance.title).font(.title3.weight(.semibold)).foregroundStyle(WidgetStyle.ink).lineLimit(1)
            Text(glance.detail).font(.caption).foregroundStyle(WidgetStyle.muted).lineLimit(2)
            if glance.kind == .order {
                StepTrack(step: glance.step, count: glance.stepLabels.count)
                HStack {
                    ForEach(Array(glance.stepLabels.enumerated()), id: \.offset) { i, label in
                        Text(label)
                            .font(.caption2.weight(i == glance.step ? .bold : .regular))
                            .foregroundStyle(i == glance.step ? WidgetStyle.ink : WidgetStyle.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
                .accessibilityHidden(true)
                footer
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var footer: some View {
        let shop = glance.shopName ?? ""
        let more = glance.othersInProgress > 0 ? "+\(glance.othersInProgress) more in progress" : ""
        if !(shop.isEmpty && more.isEmpty) {
            HStack {
                Text(shop).lineLimit(1)
                Spacer(minLength: 4)
                Text(more).lineLimit(1)
            }
            .font(.caption2)
            .foregroundStyle(WidgetStyle.muted)
        }
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(glance.shortCode.map { "Crease · \($0)" } ?? "Crease")
                .font(.caption2.weight(.semibold))
            Text(glance.title).font(.headline).lineLimit(1)
            if glance.kind == .order {
                StepTrack(step: glance.step, count: glance.stepLabels.count, lit: .primary,
                          unlit: .primary.opacity(0.25), height: 4)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

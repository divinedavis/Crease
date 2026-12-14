import SwiftUI

// MARK: - The slots

/// The times a pickup can be scheduled for, as three wheels: a day, a time on
/// a twelve-hour clock and AM or PM. Half-hour steps, from the first half hour
/// at least `earliest`, for a week.
///
/// The wheels are independent, the way they look, so a combination can land
/// before the earliest slot (today, 6:00 AM). It is pulled up to the earliest
/// slot when the wheel closes rather than while it spins, which would fight
/// the thumb.
struct ScheduleSlots {
    static let step: TimeInterval = 30 * 60
    static let days = 8

    let earliest: Date
    let latest: Date
    let calendar: Calendar

    init(earliest: Date, calendar: Calendar = .current) {
        let rounded = (earliest.timeIntervalSinceReferenceDate / Self.step).rounded(.up) * Self.step
        self.earliest = Date(timeIntervalSinceReferenceDate: rounded)
        self.calendar = calendar
        let lastDay = calendar.date(byAdding: .day, value: Self.days - 1, to: calendar.startOfDay(for: self.earliest))!
        latest = calendar.date(byAdding: .minute, value: 23 * 60 + 30, to: lastDay)!
    }

    /// The first moment of each day on the day wheel, today first.
    var days: [Date] {
        let first = calendar.startOfDay(for: earliest)
        return (0..<Self.days).map { calendar.date(byAdding: .day, value: $0, to: first)! }
    }

    /// "12:00", "12:30", "1:00" … "11:30": the time wheel, the same morning and evening.
    static let times: [String] = (0..<24).map { i in
        let hour = i / 2 == 0 ? 12 : i / 2
        return "\(hour):\(i % 2 == 0 ? "00" : "30")"
    }
    static let periods = ["AM", "PM"]

    struct Parts: Equatable {
        var day: Int
        var time: Int
        var period: Int
    }

    func parts(of date: Date) -> Parts {
        let day = calendar.dateComponents([.day], from: calendar.startOfDay(for: earliest), to: calendar.startOfDay(for: date)).day ?? 0
        let c = calendar.dateComponents([.hour, .minute], from: date)
        let hour = c.hour ?? 0, minute = c.minute ?? 0
        return Parts(day: min(max(day, 0), Self.days - 1), time: (hour % 12) * 2 + (minute >= 30 ? 1 : 0), period: hour >= 12 ? 1 : 0)
    }

    /// The moment the three wheels name, unclamped.
    func date(_ p: Parts) -> Date {
        let minutes = (p.period * 12 + p.time / 2) * 60 + (p.time % 2) * 30
        return calendar.date(byAdding: .minute, value: minutes, to: days[min(max(p.day, 0), Self.days - 1)])!
    }

    func clamped(_ date: Date) -> Date { min(max(date, earliest), latest) }

    /// "Mon 14" on the day wheel and field.
    func dayLabel(_ index: Int) -> String {
        days[index].formatted(.dateTime.weekday(.abbreviated).day())
    }

    /// Under the fields, the way the video's "26 years old" reads: what the
    /// three wheels add up to, in words. "Today, in 2 hours" / "Tomorrow, in 26 hours".
    func caption(for date: Date, now: Date = Date()) -> String {
        let day: String
        if calendar.isDate(date, inSameDayAs: now) {
            day = "Today"
        } else if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
            day = "Tomorrow"
        } else {
            day = date.formatted(.dateTime.weekday(.wide))
        }
        let hours = Int((date.timeIntervalSince(now) / 3600).rounded())
        let away = hours < 1 ? "within the hour" : hours < 48 ? "in \(hours) hour\(hours == 1 ? "" : "s")" : "in \(Int((Double(hours) / 24).rounded())) days"
        return "\(day), \(away)"
    }
}

// MARK: - The sheet

/// Pick a slot instead of taking the next driver (owner, 2026-12-14, with a
/// screen recording of a date-of-birth picker: "I touch on schedule can we
/// have exactly this when picking a day and time?").
///
/// The day, the time and AM/PM stand in large type, one under another. Tap one
/// and the others fade back while a curved wheel of its values rolls out beside
/// it; spin it and the field changes as it turns; tap a value, the field, or
/// anywhere else and the wheel goes away. No typing, one thing at a time.
///
/// Bounded at both ends: sooner than an hour is what Now already does, and a
/// week out is further than any courier quote survives.
struct SchedulePickupView: View {
    @Environment(\.dismiss) private var dismiss

    let title: String
    let earliest: Date
    @Binding var chosen: Date?

    enum Field: CaseIterable { case day, time, period }

    @State private var parts = ScheduleSlots.Parts(day: 0, time: 0, period: 0)
    @State private var editing: Field?
    @State private var fieldFrames: [Field: CGRect] = [:]

    private var slots: ScheduleSlots { ScheduleSlots(earliest: earliest) }
    private var draft: Date { slots.clamped(slots.date(parts)) }

    static let wheelWidth: CGFloat = 150

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                Eyebrow("Pickup at")
                    .padding(.bottom, 6)

                HStack(alignment: .top, spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Field.allCases, id: \.self) { field in
                            fieldButton(field)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    // The wheel's lane, kept clear so a long day never runs under it.
                    Color.clear.frame(width: Self.wheelWidth, height: 1)
                }
                .coordinateSpace(name: "fields")
                .overlay(alignment: .topTrailing) { wheelOverlay }

                Text(slots.caption(for: draft))
                    .font(.app(.subheadline))
                    .foregroundStyle(Theme.muted)
                    .padding(.top, 10)
                    .contentTransition(.numericText())
                    .animation(.easeOut(duration: 0.2), value: draft)
                    .accessibilityIdentifier("schedule-caption")

                Spacer(minLength: 24)

                Text("We'll send a courier to arrive within twenty minutes of this time.")
                    .font(.app(.footnote))
                    .foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .contentShape(Rectangle())
            // Anywhere else puts the wheel away.
            .onTapGesture { close() }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Set") {
                        chosen = draft
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear { parts = slots.parts(of: slots.clamped(chosen ?? earliest)) }
        }
    }

    // MARK: Fields

    private func value(_ field: Field) -> String {
        switch field {
        case .day: slots.dayLabel(parts.day)
        case .time: ScheduleSlots.times[parts.time]
        case .period: ScheduleSlots.periods[parts.period]
        }
    }

    private func name(_ field: Field) -> String {
        switch field {
        case .day: "Day"
        case .time: "Time"
        case .period: "AM or PM"
        }
    }

    private func fieldButton(_ field: Field) -> some View {
        Button {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                if editing == field { close() } else { editing = field }
            }
        } label: {
            Text(value(field))
                .font(.app(size: 58, relativeTo: .largeTitle).weight(.bold))
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .contentTransition(.numericText())
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // The fields not being changed step back, as in the recording.
        .opacity(editing == nil || editing == field ? 1 : 0.22)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("fields")) } action: { fieldFrames[field] = $0 }
        .accessibilityLabel(name(field))
        .accessibilityValue(value(field))
        .accessibilityHint("Swipe up or down to change.")
        // VoiceOver changes a field in place; the wheel is for sight.
        .accessibilityAdjustableAction { direction in
            step(field, by: direction == .increment ? 1 : -1)
            parts = slots.parts(of: draft)
        }
        .accessibilityIdentifier("schedule-\(field)")
    }

    private func count(_ field: Field) -> Int {
        switch field {
        case .day: ScheduleSlots.days
        case .time: ScheduleSlots.times.count
        case .period: ScheduleSlots.periods.count
        }
    }

    private func index(_ field: Field) -> Int {
        switch field {
        case .day: parts.day
        case .time: parts.time
        case .period: parts.period
        }
    }

    private func set(_ field: Field, to i: Int) {
        let i = min(max(i, 0), count(field) - 1)
        switch field {
        case .day: parts.day = i
        case .time: parts.time = i
        case .period: parts.period = i
        }
    }

    private func step(_ field: Field, by delta: Int) { set(field, to: index(field) + delta) }

    /// Puts the wheel away and pulls a time before the earliest slot up to it.
    private func close() {
        guard editing != nil else { return }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            editing = nil
            parts = slots.parts(of: draft)
        }
    }

    // MARK: Wheel

    @ViewBuilder private var wheelOverlay: some View {
        if let field = editing, let frame = fieldFrames[field] {
            ScheduleWheel(
                labels: labels(field),
                selection: Binding(get: { index(field) }, set: { set(field, to: $0) }),
                rowHeight: max(frame.height, 44)
            ) { close() }
            .id(field)
            .frame(width: Self.wheelWidth, height: max(frame.height, 44) * ScheduleWheel.rows)
            // Its middle row level with the field it changes.
            .offset(y: frame.midY - max(frame.height, 44) * ScheduleWheel.rows / 2)
            .transition(.opacity.combined(with: .offset(x: 24)))
        } else if !fieldFrames.isEmpty, let time = fieldFrames[.time] {
            Text("Tap a field to edit")
                .font(.app(.caption))
                .foregroundStyle(Theme.muted)
                .frame(width: Self.wheelWidth, alignment: .trailing)
                .offset(y: time.midY - 8)
                .transition(.opacity)
                .accessibilityHidden(true)
        }
    }

    private func labels(_ field: Field) -> [String] {
        switch field {
        case .day: (0..<ScheduleSlots.days).map(slots.dayLabel)
        case .time: ScheduleSlots.times
        case .period: ScheduleSlots.periods
        }
    }
}

/// A curved wheel: rows tilt away and fade the further they sit from the
/// middle, the way a drum turns. Snaps a row at a time.
struct ScheduleWheel: View {
    static let rows: CGFloat = 5

    let labels: [String]
    @Binding var selection: Int
    let rowHeight: CGFloat
    let onPick: () -> Void

    @State private var scrolled: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let height = rowHeight * Self.rows
        let rowHeight = rowHeight
        let tilt = !reduceMotion
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(labels.indices, id: \.self) { i in
                        Text(labels[i])
                            .font(.app(size: 44, relativeTo: .largeTitle).weight(.bold))
                            .foregroundStyle(i == selection ? Theme.ink : Theme.muted)
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                            .padding(.leading, 12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .frame(height: rowHeight)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                selection = i
                                onPick()
                            }
                            .visualEffect { content, geometry in
                                // The scroll view's space starts at its content
                                // margin, so the row in the middle of the wheel
                                // sits at half a row, not half the wheel.
                                let mid = geometry.frame(in: .scrollView(axis: .vertical)).midY
                                let d = (mid - rowHeight / 2) / rowHeight
                                return content
                                    .rotation3DEffect(
                                        .degrees(tilt ? Double(-d) * 20 : 0),
                                        axis: (x: 1, y: 0, z: 0),
                                        anchor: .center,
                                        perspective: 0.5
                                    )
                                    .scaleEffect(1 - min(abs(d), 3) * 0.07, anchor: .leading)
                                    .offset(x: tilt ? min(abs(d), 3) * 4 : 0)
                                    .opacity(1 - min(abs(d), 3) * 0.3)
                            }
                            .id(i)
                            .accessibilityAddTraits(.isButton)
                    }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.vertical, (height - rowHeight) / 2, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $scrolled, anchor: .center)
            .scrollIndicators(.hidden)
            .mask(
                LinearGradient(
                    stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.3),
                            .init(color: .black, location: 0.7), .init(color: .clear, location: 1)],
                    startPoint: .top, endPoint: .bottom
                )
            )
            .onAppear {
                proxy.scrollTo(selection, anchor: .center)
                scrolled = selection
            }
            // The field changes as the wheel turns.
            .onChange(of: scrolled) { _, new in
                if let new, new != selection { selection = new }
            }
            .sensoryFeedback(.selection, trigger: selection)
        }
    }
}

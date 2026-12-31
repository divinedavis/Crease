import MapKit
import SwiftUI

/// Address entry — the first step of booking a pickup.
///
/// Two things carry this screen. The home address is always one tap away: the
/// first row to begin with, and just above the keyboard once typing starts,
/// because the most common booking is "the usual place" and it should never
/// require finishing a word. And suggestions are biased to where the customer actually is, so
/// "Bedford" offers the one down the road rather than the one in Ohio.
struct AddressEntryView: View {
    @EnvironmentObject private var store: OrderStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var search = AddressSearch()
    @StateObject private var location = LocationProvider()
    @FocusState private var focused: Bool

    let onPicked: (ResolvedAddress) -> Void
    let onPickedSaved: (Address) -> Void

    @State private var resolving = false
    /// Drives the fade-in over Home: the cover itself is presented without a
    /// slide (see MainTabView), so this screen eases its own content in.
    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Home's search bar has just risen into this field's place ("Part",
    /// owner, 2026-11-23), so the page fades in around it without its usual
    /// rise: the field must be exactly where the bar landed.
    @State private var afterFlight = SearchFlight.shared.landedRecently

    @Environment(\.dynamicTypeSize) private var textSize
    @ScaledMetric(relativeTo: .body) private var fontSize = SearchColumn.baseSize
    /// Home's row above the keyboard, which grows with the text.
    @ScaledMetric(relativeTo: .body) private var homeRowHeight: CGFloat = 66
    /// What "4 matches" needs beside the typed text.
    @ScaledMetric(relativeTo: .footnote) private var matchesRoom: CGFloat = 90
    @State private var fieldFrame: CGRect = .zero
    /// Fewer on a small phone, so none hides behind the keyboard.
    @State private var rowsThatFit = Self.linedUpLimit

    /// The lined-up search (owner, 2026-12-30). At the accessibility text
    /// sizes streets do not fit beside the column, so those keep the plain list.
    private var linesUp: Bool { textSize <= SearchColumn.largestTextSize }
    private var isTyping: Bool { !search.query.isEmpty }
    private var column: SearchColumn { SearchColumn(fontSize: fontSize) }
    /// One line each, so five fit above the keyboard with Home under them.
    static let linedUpLimit = 5

    /// Rows for the plain list: accessibility text sizes, and typing that matches no
    /// suggestion letter for letter. Four, counting the pinned home address. The owner first asked for
    /// three (2026-11-22: "Only have 3 suggestions"), then saw a row's worth of
    /// empty space above the keyboard (2026-12-14: "We need to fit one more
    /// suggestion here"). Rows sit tight (`rowInsets`) so the fourth clears
    /// the keyboard. Still few enough to scan: a wall of near-identical
    /// streets is harder to read than a short list.
    static let rowLimit = 4
    /// Tighter than a plain list's default, so four rows fit above the keyboard.
    static let rowInsets = EdgeInsets(top: 5, leading: 20, bottom: 5, trailing: 20)
    private var suggestionLimit: Int { max(0, Self.rowLimit - (home == nil ? 0 : 1)) }

    /// How far the typed text may run before the clear button. Longer than
    /// this the field scrolls and nothing could line up with it.
    private var typedRoom: CGFloat { max(0, fieldFrame.maxX - 48 - SearchColumn.x - SearchColumn.inset) }

    private var linedUpRows: [LinedUpRow] {
        guard linesUp, isTyping, column.width(search.query) <= typedRoom else { return [] }
        return Array(search.linedUp.prefix(min(Self.linedUpLimit, rowsThatFit)))
    }

    /// The column shows with the first letter, before there is an answer, but
    /// not over suggestions it cannot line up.
    private var showsColumn: Bool {
        linesUp && isTyping && column.width(search.query) <= typedRoom
            && !search.nothingLinesUp
    }

    private var home: Address? {
        store.addresses.first { ($0.label ?? "").lowercased() == "home" }
            ?? store.addresses.first
    }

    private var otherSaved: [Address] {
        store.addresses.filter { $0.id != home?.id }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                NumberedStepper(current: 1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.top, 4)
                    .padding(.bottom, 16)
                field

                suggestions
            }
            .background(Theme.canvas)
            .navigationTitle("Pickup address")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.app(.body).weight(.semibold))
                    }
                    .accessibilityLabel("Cancel")
                }
            }
            .overlay { if resolving { ProgressView().controlSize(.large) } }
            .task {
                focused = true
                if store.addresses.isEmpty { await store.loadAddresses() }
                // Asked here rather than at launch: the prompt has an obvious
                // purpose at the moment someone is about to type an address.
                location.requestIfNeeded()
                search.setRegion(location.searchRegion)
            }
            .onChange(of: location.coordinate?.latitude) { _, _ in
                // Re-bias as soon as a fix arrives, so the first few keystrokes
                // are not ranked against a stale region.
                search.setRegion(location.searchRegion)
            }
        }
        .opacity(appeared || reduceMotion ? 1 : 0)
        .offset(y: appeared || reduceMotion || afterFlight ? 0 : 24)
        .onAppear { withAnimation(.easeOut(duration: afterFlight ? 0.14 : 0.22)) { appeared = true } }
    }

    private var suggestions: some View {
        let rows = linedUpRows
        return GeometryReader { geo in
            let homeHeight: CGFloat = home == nil ? 0 : homeRowHeight
            VStack(spacing: 0) {
                if showsColumn {
                    LinedUpList(rows: rows,
                                columnWidth: column.columnWidth(query: search.query, rows: rows),
                                column: column) { row in
                        guard let result = search.results.first(where: { $0.title == row.title && $0.subtitle == row.subtitle })
                        else { return }
                        Task { await pick(result, shown: rows) }
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                    .clipped()
                } else {
                    plainList
                        .transition(.opacity.animation(.easeOut(duration: 0.12)))
                }
                if let home, linesUp && isTyping {
                    homeBelow(home)
                        // Glides down from its place at the top. Not back up:
                        // the list returns with Home already there.
                        .transition(reduceMotion ? .opacity : .asymmetric(
                            insertion: .offset(y: homeHeight - geo.size.height),
                            removal: .opacity.animation(.easeOut(duration: 0.12))))
                }
            }
            .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.9), value: isTyping)
            .onChange(of: geo.size.height, initial: true) { _, height in
                rowsThatFit = max(1, Int((height - homeHeight - LinedUpList.topGap) / LinedUpList.rowHeight))
            }
        }
    }

    private func homeBelow(_ home: Address) -> some View {
        Button {
            onPickedSaved(home)
            dismiss()
        } label: {
            savedRow(home, pinned: true)
                .padding(.horizontal, 20)
                .padding(.vertical, 5)
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .background(alignment: .top) { Theme.line.frame(height: 1).padding(.horizontal, 20) }
        .background(Theme.canvas)
    }

    private var plainList: some View {
        List {
            // Pinned. While typing it moves to just above the keyboard,
            // out of the column's way, but it never leaves (`homeBelow`).
            if let home, !(linesUp && isTyping) {
                Button {
                    onPickedSaved(home)
                    dismiss()
                } label: {
                    savedRow(home, pinned: true)
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
                .listRowInsets(Self.rowInsets)
            }

            ForEach(search.results.prefix(suggestionLimit), id: \.self) { result in
                Button {
                    Task { await pick(result) }
                } label: {
                    suggestionRow(result)
                }
                .buttonStyle(.plain)
                .listRowInsets(Self.rowInsets)
                .accessibilityIdentifier("address-suggestion")
            }

            if search.query.isEmpty && !otherSaved.isEmpty {
                Section("Saved") {
                    ForEach(otherSaved) { address in
                        Button {
                            onPickedSaved(address)
                            dismiss()
                        } label: {
                            savedRow(address, pinned: false)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if search.query.isEmpty && home == nil && otherSaved.isEmpty {
                Text("Start typing your address.")
                    .foregroundStyle(Theme.muted)
                    .listRowSeparator(.hidden)
            }

            // Where the couriers actually reach, said before somebody
            // types a street we cannot serve. Three miles from Fulton
            // Street is most of brownstone Brooklyn and further than
            // people assume — naming only the two nearest
            // neighbourhoods sold the area short.
            if search.query.isEmpty {
                HStack(spacing: 14) {
                    IllustrationTile(art: .map, size: 64, fill: Theme.raised, inset: 0.1)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Where we collect")
                            .font(.app(.subheadline).weight(.semibold))
                        Text(ServiceArea.blurb)
                            .font(.app(.caption))
                            .foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .softCard(padding: 14)
                .padding(.vertical, 8)
                .listRowSeparator(.hidden)
                .accessibilityElement(children: .combine)
            }
        }
        .listStyle(.plain)
        .animation(.easeOut(duration: 0.18), value: search.results.count)
    }

    private var field: some View {
        HStack(spacing: 12) {
            // The start of a trip, as the booking map draws it.
            Circle()
                .fill(Theme.ink)
                .frame(width: 10, height: 10)
                .overlay(Circle().fill(Theme.canvas).frame(width: 4, height: 4))
                .accessibilityHidden(true)
            if linesUp && isTyping {
                // Puts the first typed letter at the column's edge.
                Text("From")
                    .font(.app(.subheadline).weight(.semibold))
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(width: SearchColumn.x + SearchColumn.inset - 72, alignment: .leading)
                    .accessibilityHidden(true)
            }
            TextField("Where from?", text: $search.query)
                .font(linesUp && isTyping ? column.font : .app(.body).weight(.semibold))
                .foregroundStyle(Theme.ink)
                // A text field being typed in keeps its first colour, so the
                // light letters are drawn over it. The dark ones underneath
                // cannot be seen against the column.
                .overlay(alignment: .leading) {
                    if showsColumn {
                        Text(search.query)
                            .font(column.font)
                            .foregroundStyle(Theme.onInk)
                            .fixedSize()
                            .transaction { $0.animation = nil }
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .focused($focused)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .accessibilityLabel("Street address")
            if !linedUpRows.isEmpty, column.width(search.query) + matchesRoom < typedRoom {
                Text(linedUpRows.count == 1 ? "1 match" : "\(linedUpRows.count) matches")
                    .font(.app(.footnote))
                    .foregroundStyle(Theme.muted)
                    .fixedSize()
                    .accessibilityHidden(true)   // VoiceOver counts the rows itself
            }
            if !search.query.isEmpty {
                Button { search.query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.muted)
                }
                .accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 18)
        .frame(minHeight: SearchFlight.fieldHeight)
        .background(alignment: .leading) {
            if showsColumn {
                // The field starts 20 pt in from the screen's edge.
                Theme.ink
                    .frame(width: column.columnWidth(query: search.query, rows: linedUpRows))
                    .offset(x: SearchColumn.x - 20)
            }
        }
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Theme.ink.opacity(focused ? 1 : 0), lineWidth: 2)
        )
        // Where Home's bar lands next time. Read once settled, not mid-rise.
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
            fieldFrame = frame
            if appeared || reduceMotion || afterFlight { SearchFlight.shared.rememberField(frame) }
        }
        .font(.app(.body).weight(.semibold))
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
        // The column crosses the gap between the field and the streets.
        .background(alignment: .bottomLeading) {
            if showsColumn, !linedUpRows.isEmpty {
                Theme.ink
                    .frame(width: column.columnWidth(query: search.query, rows: linedUpRows), height: 14)
                    .offset(x: SearchColumn.x)
            }
        }
        .animation(.easeOut(duration: 0.18), value: focused)
    }

    private func savedRow(_ address: Address, pinned: Bool) -> some View {
        HStack(spacing: 14) {
            Image(systemName: address.symbol)
                .font(.app(size: 22).weight(.semibold))
                .foregroundStyle(Theme.glyph)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(address.label ?? "Saved").font(.app(.body).weight(.semibold))
                Text(address.oneLine)
                    .font(.app(.footnote))
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)
            }
            Spacer()
            if pinned {
                Image(systemName: "arrow.up.left.circle.fill")
                    .foregroundStyle(Theme.muted)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func suggestionRow(_ result: MKLocalSearchCompletion) -> some View {
        HStack(spacing: 14) {
            Image(systemName: "mappin.circle.fill")
                .font(.app(size: 22).weight(.semibold))
                .foregroundStyle(Theme.glyph)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(result.title).font(.app(.body).weight(.semibold))
                if !result.subtitle.isEmpty {
                    Text(result.subtitle).font(.app(.footnote)).foregroundStyle(Theme.muted)
                }
            }
            Spacer()
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    private func pick(_ completion: MKLocalSearchCompletion, shown: [LinedUpRow] = []) async {
        guard !resolving else { return }
        resolving = true
        defer { resolving = false }
        guard let resolved = await search.resolve(completion) else { return }
        if !shown.isEmpty, !reduceMotion {
            focused = false   // the keyboard floats above the column
            let height = fieldFrame.height + 12 + LinedUpList.topGap + CGFloat(shown.count) * LinedUpList.rowHeight
            await ColumnCurtain.shared.raise(from: CGRect(
                x: SearchColumn.x, y: fieldFrame.minY,
                width: column.columnWidth(query: search.query, rows: shown), height: height))
        }
        // Used before? Open the pin where the customer put it last time.
        let saved = store.addresses.map { a in
            (line1: a.line1, postalCode: a.postalCode,
             coordinate: a.lat.flatMap { lat in a.lng.map { CLLocationCoordinate2D(latitude: lat, longitude: $0) } })
        }
        onPicked(PinMemory.applied(to: resolved, saved: saved))
        // Behind the column there is nothing to watch slide away.
        var quietly = Transaction()
        quietly.disablesAnimations = ColumnCurtain.shared.isUp
        withTransaction(quietly) { dismiss() }
    }
}

/// Where Home's search bar should land: this screen's field, as last measured
/// (kept across launches), or worked out from the screen's top inset the very
/// first time. And when it last landed, so this screen knows to open around
/// it rather than rise into place.
@MainActor
final class SearchFlight {
    static let shared = SearchFlight()
    static let fieldHeight: CGFloat = 60
    private static let key = "searchFieldFrame"

    var landedAt = Date.distantPast
    var landedRecently: Bool { Date.now.timeIntervalSince(landedAt) < 1 }

    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func rememberField(_ frame: CGRect) {
        guard frame.height > 0 else { return }
        defaults.set(NSCoder.string(for: frame), forKey: Self.key)
    }

    /// The field's frame on screen, lined up with the bar it starts from.
    /// `contentTop` is where Home's content starts under its navigation bar;
    /// this screen's starts at the same place, and its field sits the steps'
    /// height (52 pt) below it.
    func fieldFrame(below bar: CGRect, contentTop: CGFloat?) -> CGRect {
        if let saved = defaults.string(forKey: Self.key) {
            let frame = NSCoder.cgRect(for: saved)
            if frame.height > 0 { return frame }
        }
        let top = (contentTop ?? Self.windowTopInset + 54) + Self.stepsHeight
        return CGRect(x: bar.minX, y: top, width: bar.width, height: Self.fieldHeight)
    }

    /// The numbered steps above the field, padding included.
    static let stepsHeight: CGFloat = 52

    static var windowTopInset: CGFloat {
        UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }
            .first?.safeAreaInsets.top ?? 62
    }
}

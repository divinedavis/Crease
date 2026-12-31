import SwiftUI
import UIKit

/// The address search where the letters line up (owner, 2026-12-30): what has
/// been typed is a solid column running down from the field, and every
/// suggestion slides sideways until its matching letters sit inside it.
struct LinedUpRow: Equatable, Identifiable {
    let title: String
    let subtitle: String
    let pre: String
    let match: String
    let post: String

    var id: String { title + "|" + subtitle }

    /// "Brooklyn" for Brooklyn; further out the state matters too, since
    /// there is a Clinton St in most towns.
    var place: String {
        let parts = subtitle.components(separatedBy: ", ").filter { $0 != "United States" }
        guard let first = parts.first else { return "" }
        guard parts.count > 1, !parts.contains("NY") else { return first }
        return "\(first), \(parts[1])"
    }

    /// The suggestions that contain what was typed, split around it.
    ///
    /// Nothing at all when the best suggestion does not contain it ("Fulton
    /// Street" finds "Fulton St"): lining up only the others would hide the
    /// right answer, so the plain list shows instead.
    static func lining(up items: [(title: String, subtitle: String)], with query: String) -> [LinedUpRow] {
        let typed = query.trimmingCharacters(in: .whitespaces)
        guard !typed.isEmpty else { return [] }
        let rows = items.map { item -> LinedUpRow? in
            guard let range = match(typed, in: item.title) else { return nil }
            return LinedUpRow(title: item.title, subtitle: item.subtitle,
                              pre: String(item.title[..<range.lowerBound]),
                              match: String(item.title[range]),
                              post: String(item.title[range.upperBound...]))
        }
        guard let best = rows.first, best != nil else { return [] }
        var seen = Set<String>()
        return rows.compactMap { $0 }.filter { seen.insert($0.id).inserted }
    }

    /// The start of a word before the middle of one: "st" in "85 Dustin St".
    private static func match(_ typed: String, in title: String) -> Range<String.Index>? {
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        var from = title.startIndex
        var first: Range<String.Index>?
        while let found = title.range(of: typed, options: options, range: from..<title.endIndex) {
            if found.lowerBound == title.startIndex || title[title.index(before: found.lowerBound)] == " " { return found }
            first = first ?? found
            from = title.index(after: found.lowerBound)
        }
        return first
    }
}

/// The measurements the field and the suggestions share, so the column in one
/// runs straight into the column in the other.
struct SearchColumn: Equatable {
    static let fontName = "PlusJakartaSans-SemiBold"
    static let baseSize: CGFloat = 18
    /// The column's left edge, from the edge of the screen. Room before it for
    /// "Washing|ton" and "Prospect |Park".
    static let x: CGFloat = 112
    /// Between the column's edges and the letters in it.
    static let inset: CGFloat = 5
    /// Every size on the ordinary text-size slider lines up. Only the
    /// accessibility sizes, where a street needs more than one line, use the
    /// plain list. (It was `.xLarge`, which hid the column on the owner's own
    /// phone, 2026-12-30.)
    static let largestTextSize: DynamicTypeSize = .xxxLarge
    /// The letters stop growing here so long streets still fit beside the
    /// column; larger than the plain list's text at all but the top size.
    static let largestFontSize: CGFloat = 21

    let fontSize: CGFloat

    init(fontSize: CGFloat) { self.fontSize = min(fontSize, Self.largestFontSize) }

    var font: Font { .custom(Self.fontName, fixedSize: fontSize) }

    func width(_ text: String) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        let font = UIFont(name: Self.fontName, size: fontSize) ?? .systemFont(ofSize: fontSize, weight: .semibold)
        return ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    /// Wide enough for the typed letters and for the same letters as each
    /// street spells them ("green" and "Green").
    func columnWidth(query: String, rows: [LinedUpRow]) -> CGFloat {
        let widest = rows.map { width($0.match) }.max() ?? 0
        return max(width(query), widest) + Self.inset * 2
    }
}

/// The column's part under the field, and the streets lined up in it.
struct LinedUpList: View {
    let rows: [LinedUpRow]
    let columnWidth: CGFloat
    let column: SearchColumn
    let pick: (LinedUpRow) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    static let rowHeight: CGFloat = 44
    /// The gap between the field and the first street, which the column fills.
    static let topGap: CGFloat = 8

    var body: some View {
        ZStack(alignment: .topLeading) {
            UnevenRoundedRectangle(bottomLeadingRadius: 6, bottomTrailingRadius: 6)
                .fill(Theme.ink)
                .frame(width: columnWidth, height: rows.isEmpty ? 0 : Self.topGap + CGFloat(rows.count) * Self.rowHeight)
                .offset(x: SearchColumn.x)
                .accessibilityHidden(true)
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { position, row in
                    Button { pick(row) } label: {
                        LinedUpLine(row: row, isFirst: position == 0, columnWidth: columnWidth, column: column)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(row.subtitle.isEmpty ? row.title : "\(row.title), \(row.subtitle)")
                    .accessibilityIdentifier("address-suggestion")
                    .transition(.opacity)
                }
            }
            .padding(.top, Self.topGap)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86), value: rows)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: columnWidth)
    }
}

/// One street. Drawn twice, dark and light, the light copy showing only inside
/// the column, so letters change colour exactly at its edge as they slide.
private struct LinedUpLine: View {
    let row: LinedUpRow
    let isFirst: Bool
    let columnWidth: CGFloat
    let column: SearchColumn

    private static let margin: CGFloat = 20

    var body: some View {
        GeometryReader { geo in
            let pre = column.width(row.pre), match = column.width(row.match)
            let start = SearchColumn.x + SearchColumn.inset
            let preRoom = SearchColumn.x - 8
            let shownPre = min(pre, preRoom)
            // A following space is most of the gap already.
            let gap = SearchColumn.inset + (row.post.hasPrefix(" ") ? -2 : 1)
            let postStart = start + match + gap
            let postRoom = geo.size.width - Self.margin - postStart
            let placeFits = postStart + column.width(row.post) + 10 + placeWidth <= geo.size.width - Self.margin

            ZStack(alignment: .leading) {
                line(shownPre: shownPre, match: match, gap: gap, postRoom: postRoom)
                    .foregroundStyle(isFirst ? Theme.ink : Theme.muted)
                line(shownPre: shownPre, match: match, gap: gap, postRoom: postRoom)
                    .foregroundStyle(Theme.onInk)
                    .mask(alignment: .leading) {
                        Rectangle().frame(width: columnWidth).offset(x: SearchColumn.x)
                    }
                if placeFits {
                    Text(row.place)
                        .font(.app(.footnote))
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.trailing, Self.margin)
                }
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: LinedUpList.rowHeight)
        .contentShape(Rectangle())
    }

    private var placeWidth: CGFloat {
        ceil((row.place as NSString).size(withAttributes: [
            .font: AppFont.ui(AppFont.size(.footnote), weight: .regular, relativeTo: .footnote),
        ]).width)
    }

    private func line(shownPre: CGFloat, match: CGFloat, gap: CGFloat, postRoom: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            Text(row.pre)
                .truncationMode(.head)
                .frame(width: shownPre + 1, alignment: .trailing)
                .offset(x: -SearchColumn.inset)
            Text(row.match).fixedSize().offset(x: shownPre)
            Text(row.post)
                .frame(maxWidth: max(0, postRoom), alignment: .leading)
                .offset(x: shownPre + match + gap)
        }
        .font(column.font)
        .lineLimit(1)
        // The words change at once; only the slide is animated.
        .transaction { $0.animation = nil }
        .offset(x: SearchColumn.x + SearchColumn.inset - shownPre)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The column growing to fill the screen when a street is picked, and lifting
/// off the map step once that has arrived. It has its own window because the
/// two steps are separate full-screen covers with Home showing in between.
@MainActor
final class ColumnCurtain: ObservableObject {
    static let shared = ColumnCurtain()

    @Published fileprivate var grown = false
    @Published fileprivate var lifting = false
    fileprivate var from: CGRect = .zero
    private var window: UIWindow?

    static let growSeconds = 0.3
    /// The map step gets this long to draw itself before it is shown.
    static let arrival = 0.2

    var isUp: Bool { window != nil }

    /// Grows from the column (in screen coordinates) until it covers the
    /// screen, then returns.
    func raise(from column: CGRect) async {
        guard window == nil, let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState == .foregroundActive })
        else { return }
        from = column
        grown = false
        lifting = false
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .normal + 1
        window.isUserInteractionEnabled = false
        window.accessibilityElementsHidden = true
        let host = UIHostingController(rootView: ColumnCurtainView(curtain: self))
        host.view.backgroundColor = .clear
        window.rootViewController = host
        window.isHidden = false
        self.window = window
        // Drawn once as the column before it is told to grow, or it starts full.
        host.view.layoutIfNeeded()
        try? await Task.sleep(for: .milliseconds(40))
        withAnimation(.easeInOut(duration: Self.growSeconds)) { grown = true }
        try? await Task.sleep(for: .seconds(Self.growSeconds))
        // Never left up: if the next step does not come, neither does this stay.
        Task { [weak self, weak window] in
            try? await Task.sleep(for: .seconds(2))
            if let self, let window, self.window === window { await self.lift() }
        }
    }

    /// Presents the step after the search: once its cover has slid away, or at
    /// once and without a slide when the column is hiding the change.
    func present(_ next: @escaping () -> Void) {
        let hidden = isUp
        DispatchQueue.main.asyncAfter(deadline: .now() + (hidden ? 0.1 : 0.35)) {
            var transaction = Transaction()
            transaction.disablesAnimations = hidden
            withTransaction(transaction, next)
        }
    }

    /// Fades off whatever is behind it. Safe to call when it is not up.
    func lift(after delay: Double = 0) async {
        guard let window, !lifting else { return }
        lifting = true
        try? await Task.sleep(for: .seconds(delay))
        UIView.animate(withDuration: 0.25) { window.alpha = 0 }
        try? await Task.sleep(for: .seconds(0.25))
        if self.window === window {
            window.isHidden = true
            self.window = nil
        }
    }
}

private struct ColumnCurtainView: View {
    @ObservedObject var curtain: ColumnCurtain

    var body: some View {
        GeometryReader { geo in
            let rect = curtain.grown ? CGRect(origin: .zero, size: geo.size) : curtain.from
            Rectangle()
                .fill(Theme.ink)
                .frame(width: rect.width, height: rect.height)
                .offset(x: rect.minX, y: rect.minY)
        }
        .ignoresSafeArea()
    }
}

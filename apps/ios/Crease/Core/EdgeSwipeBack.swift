import SwiftUI

/// Back by swiping in from the left edge, on screens presented full screen,
/// where the system's swipe-back (a NavigationStack's) does not exist.
///
/// A thin strip on the left edge (so maps and lists keep their own drags) that
/// slides the screen with the thumb and goes back past a third of the way or on
/// a quick flick; otherwise the screen settles back. Off while `enabled` is
/// false, e.g. while a booking is being charged, same as the Back button.
/// The booking screen (owner, 2026-11-22) and checkout (owner, 2026-12-10: "If
/// I swipe left I should be able to go to the previous screen").
struct EdgeSwipeBack: ViewModifier {
    let enabled: Bool
    let action: () -> Void
    @State private var drag: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .offset(x: drag)
            .overlay(alignment: .leading) {
                Color.clear
                    .frame(width: 24)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 12, coordinateSpace: .global)
                            .onChanged { value in
                                guard enabled else { return }
                                drag = max(0, value.translation.width)
                            }
                            .onEnded { value in
                                let width = UIScreen.main.bounds.width
                                if enabled && Self.goesBack(
                                    dragged: value.translation.width,
                                    flungTo: value.predictedEndTranslation.width,
                                    width: width
                                ) {
                                    withAnimation(.easeOut(duration: 0.18)) { drag = width }
                                    // Stays slid off: the screen is on its way out.
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { action() }
                                } else {
                                    withAnimation(Motion.settle) { drag = 0 }
                                }
                            }
                    )
                    .accessibilityHidden(true)
            }
    }

    /// Past a third of the screen, or flung past half of it.
    static func goesBack(dragged: CGFloat, flungTo: CGFloat, width: CGFloat) -> Bool {
        dragged > width * 0.33 || flungTo > width * 0.5
    }
}

extension View {
    func edgeSwipeBack(enabled: Bool = true, action: @escaping () -> Void) -> some View {
        modifier(EdgeSwipeBack(enabled: enabled, action: action))
    }
}

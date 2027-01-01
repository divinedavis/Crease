import SwiftUI
import UIKit

@main
struct CreaseApp: App {
    // Push has two entry points SwiftUI does not offer: the device token, and
    // a notification tapped while the app was not running.
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var session = Session()
    @StateObject private var lock = AppLock()

    init() {
        // Navigation titles and tab labels are UIKit underneath; they take the
        // app's typeface only through appearance proxies, set before any bar.
        AppFont.applyToBars()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(session)
                .environmentObject(lock)
                .tint(Theme.accent)
                // Every Text, Button and field without its own font.
                .font(.app(.body))
        }
        // Foreground/background is watched inside RootView, from UIKit's own
        // notifications rather than `scenePhase` — see the comment there.
    }
}

/// Auth gate. `.loading` gets its own state rather than defaulting to the
/// signed-out screen, so a returning customer with a valid session never sees
/// a sign-in form flash before their orders appear.
struct RootView: View {
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var lock: AppLock

    /// Whether the app is frontmost, read from UIKit rather than SwiftUI's
    /// `scenePhase`.
    ///
    /// The privacy cover is an opaque window this app raises over itself, and
    /// `scenePhase` is not a safe input for taking it back down: it is derived
    /// per window group, and once another window in the scene is in front the
    /// phase this view sees can stay `.inactive` after the app is plainly
    /// active again. The cover then has nothing to lower it — an opaque black
    /// screen with a padlock and no way out but backgrounding the app, which
    /// is exactly what the field report showed.
    ///
    /// `didBecomeActive` / `willResignActive` come from UIApplication itself,
    /// fire regardless of which window is key, and cannot be starved by the
    /// very window they are meant to dismiss.
    @State private var appActive = UIApplication.shared.applicationState == .active

    /// The Pleat splash stays over `content` until the auth gate has resolved
    /// and the mark has drawn itself. `revealed` flips as soon as the screen
    /// underneath is the real one, while the opaque cream still hides it, so
    /// it has settled into place before the splash mark flies onto its
    /// logo. `interactive` flips as the splash starts lifting: until then
    /// the screen is hidden from touch, VoiceOver and UI tests.
    @State private var showSplash = true
    @State private var revealed = false
    @State private var interactive = false
    /// The day's first launch gets the courier scene (`CourierSplash`).
    /// Decided once: `markPlayed` flips the answer while it is still playing.
    @State private var courierSplash = CourierSplash.shouldPlay()
    /// Opened from a notification or a link, so nobody waits for the scene.
    @State private var hurry = false

    var body: some View {
        ZStack {
            content
                .modifier(SplashRevealModifier(revealed: revealed, interactive: interactive))
            if showSplash {
                SplashView(
                    ready: !isLoading,
                    courier: courierSplash,
                    hurry: hurry,
                    onPrepare: { revealed = true },
                    onReveal: { interactive = true },
                    onFinished: {
                        showSplash = false
                        // Only if someone could have seen it: the system also
                        // starts the app in the background.
                        if courierSplash, appActive { CourierSplash.markPlayed() }
                    }
                )
                .zIndex(1)
                .transition(.identity)
            }
        }
            // The lock and privacy cover live in a dedicated window above every
            // sheet and cover (see SecurityOverlayWindow), not in a ZStack here
            // where a presented modal would render on top of them.
            .onAppear { syncOverlay() }
            .onChange(of: lock.isLocked) { syncOverlay() }
            .onChange(of: isSignedIn) { syncOverlay() }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
                appActive = false
                syncOverlay()
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                appActive = true
                syncOverlay()
            }
            // Widget, Live Activity, control and other apps' crease:// links.
            // Recorded only; an order opens if it is this customer's own.
            .onReceive(PushRouter.shared.$pendingOrderId) { if $0 != nil { hurry = true } }
            .onOpenURL { url in
                hurry = true
                if let link = OrderLink(url: url) { PushRouter.shared.open(link) }
            }
            // Nobody signed in (sign-out, deletion, an expired session): the
            // widget, Spotlight, Live Activities and Siri forget the orders.
            .onChange(of: session.state) { _, state in
                if state == .signedOut {
                    OrderSurfaces.customerSignedOut()
                    ScreenStates.enter(.signedOut)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
                // Re-engage the biometric lock as the app leaves the foreground,
                // so returning requires Face ID again. Driven from the same
                // authoritative signal for the same reason: a lock that fails to
                // engage is a security hole, not a cosmetic bug.
                lock.lockIfEnabled()
                syncOverlay()
            }
    }

    /// Whether there is an authenticated session to guard. Only a signed-in
    /// customer has orders/address/PIN on screen worth covering.
    private var isSignedIn: Bool {
        if case .signedIn = session.state { return true }
        return false
    }

    private var isLoading: Bool {
        if case .loading = session.state { return true }
        return false
    }

    private func syncOverlay() {
        guard isSignedIn else { SecurityOverlayWindow.shared.hide(); return }
        if lock.isLocked {
            SecurityOverlayWindow.shared.showLock(LockView().environmentObject(lock))
        } else if !appActive {
            SecurityOverlayWindow.shared.showPrivacy(PrivacyCover())
        } else {
            SecurityOverlayWindow.shared.hide()
        }
    }

    @ViewBuilder private var content: some View {
        switch session.state {
        case .loading:
            ProgressView()
                .controlSize(.large)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.canvas)
        case .signedOut where !session.browsing:
            SignInView()
        case .signedOut, .signedIn:
            // Identity keyed on the customer so signing in as someone else
            // builds a new store rather than showing them the last account's
            // orders while the fetch is in flight.
            // The one exception is a guest signing in (Session.shellId).
            SignedInRoot(session: session, userId: session.userId)
                .id(session.shellId)
        }
    }
}

/// Owns the `OrderStore` for as long as one customer stays signed in, or for a
/// guest looking around.
///
/// This used to be `OrdersView().environmentObject(OrderStore(client:))`
/// written inline in `RootView.body`, which made a brand-new empty store on
/// every re-render — and `appActive` alone flips on the first
/// `didBecomeActive` after launch, so the very first render was reliably
/// followed by a second one. The fresh store was injected over the one
/// `OrdersView`'s `.task` had already filled, and that `.task` did not re-run
/// because the view's identity had not changed. The list then read "No orders
/// yet" for an account with three of them until a pull-to-refresh, and again
/// after every return from the background.
///
/// `@StateObject` evaluates its autoclosure once for the lifetime of the
/// view's identity, so the store now outlives a re-render.
private struct SignedInRoot: View {
    let session: Session
    /// Nil while someone browses without an account.
    let userId: UUID?
    @StateObject private var store: OrderStore
    @EnvironmentObject private var lock: AppLock

    init(session: Session, userId: UUID?) {
        self.session = session
        self.userId = userId
        _store = StateObject(wrappedValue: OrderStore(client: session.client, userId: userId))
    }

    var body: some View {
        MainTabView()
            .environmentObject(store)
            // Keyed on the customer, not on appearance: signing in as
            // someone else has to move this device's token to their row,
            // or the next "your clothes are ready" reaches the phone of
            // whoever used it before them.
            .task(id: userId) {
                guard let userId else { return }
                if store.isGuest { await store.signedIn(as: userId) }
                await PushRegistrar.shared.customerSignedIn(userId: userId, session: session)
            }
            // Siri, Shortcuts and Spotlight read this customer's orders.
            .onChange(of: userId, initial: true) {
                if let userId { OrderDirectory.customerSignedIn(store, userId: userId) }
            }
            // The widget, Live Activity and Spotlight follow the order list.
            .onChange(of: store.orders, initial: true) { syncSurfaces() }
            .onChange(of: lock.isEnabled) { syncSurfaces() }
    }

    private func syncSurfaces() {
        guard userId != nil else { return }   // a guest has no orders to show
        var orders = store.orders
        #if DEBUG
        // UI tests: the demo customer has no order with a courier on the road,
        // and only one can show the Live Activity. Compiled out of Release.
        if UITestTrip.isOn {
            orders = UITestTrip.puttingNewestOnTheRoad(orders)
        }
        #endif
        OrderSurfaces.sync(orders, appLockOn: lock.isEnabled)
    }
}

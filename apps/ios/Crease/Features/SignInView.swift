import AuthenticationServices
import CryptoKit
import SwiftUI

/// Sign-in.
///
/// Laid out the way people already expect a phone sign-in to look: the mark
/// centred, the choices at the bottom under the thumb, and no fields at all.
///
/// Browse first, or three ways in, and nothing that sends anyone to their inbox — no
/// confirmation link and no emailed code. A mail round trip between someone and
/// their first order loses a real share of them, and an emailed six-digit code
/// is barely better than the confirmation link it replaces: it is still a trip
/// to another app and back.
///
/// The two providers come first because they are one tap. Email is third and
/// deliberately present: with OAuth alone, a provider that is misconfigured or
/// simply not one the customer uses was a locked door with nothing behind it.
/// It opens a sheet rather than putting fields on this screen, so the common
/// case still reads as one decision — which button — and nobody is looking at
/// a keyboard they did not ask for.
struct SignInView: View {
    @EnvironmentObject private var session: Session

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @StateObject private var flow = SignInFlow()

    var body: some View {
        // A warm top half that says what Crease is in three numbers, and the
        // three doors on a sheet below it, the way ride apps open (owner's
        // pick, 2026-11-30, option 5 of five). Everything fits on one screen
        // at every normal text size; only the accessibility sizes scroll.
        // The fixed layout lets the hero's spacers take the spare height so
        // the sheet sits on the bottom edge; only when it cannot fit does the
        // page scroll.
        ViewThatFits(in: .vertical) {
            page
            ScrollView { page }
        }
        // Behind the safe areas: the hero's colour at the top, the sheet's at
        // the bottom (systemBackground left a black strip under the sheet).
        .background {
            VStack(spacing: 0) {
                Theme.surface
                Theme.canvas
            }
            .ignoresSafeArea()
        }
        .hostsSignIn(flow)
    }

    private var page: some View {
        VStack(spacing: 0) {
            hero
            doors
        }
        .frame(maxWidth: .infinity)
    }

    /// The logo, the promise, a picture, and the three facts. Some shops
    /// return wash & fold within hours (owner, 2026-11-30); not all do, so the
    /// claim carries an asterisk that the sheet spells out.
    private var hero: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 16)
            HStack(spacing: 0) {
                PleatMark()
                    .frame(width: 60, height: 60)
                    .frame(width: 38, height: 30)
                WordmarkText(size: 36, relativeTo: .largeTitle)
                    .foregroundStyle(Theme.ink)
                    .padding(.leading, 6)
            }
            // One element, "Crease": .accessibilityHidden on the drawn mark
            // still left its shapes as an unlabelled element in the audit.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Crease")
            .accessibilityAddTraits(.isStaticText)
            Text("Back in hours, not days.")
                .font(.app(size: 28, relativeTo: .title).weight(.bold))
                .foregroundStyle(Theme.ink)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 14)
            IllustrationTile(art: .folded, size: 110, corner: 30, fill: Theme.raised, inset: 0.08)
                .padding(.top, 16)
            // Three across; at the accessibility text sizes three columns
            // break words ("Hou rs"), so they stack.
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(spacing: 14) { stats }
                } else {
                    HStack(alignment: .top, spacing: 0) { stats }
                }
            }
            .padding(.top, 18)
            Spacer(minLength: 40)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.surface)
    }

    /// The sign-in doors on a sheet that overlaps the hero.
    private var doors: some View {
        VStack(spacing: 0) {
            browse
            SignInButtons(flow: flow)
            Text("*At select shops. Dry cleaning takes about 2 days.")
                .font(.app(.caption))
                .foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
        }
        .padding(.horizontal, 24)
        .padding(.top, 22)
        .padding(.bottom, 12)
        .background(Theme.canvas, in: UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous))
        .padding(.top, -24)
    }

    @ViewBuilder private var stats: some View {
        stat("Hours", "wash & fold*", spoken: "Back in hours: wash and fold, at select shops")
        stat("3 mi", "from Fulton St", spoken: "Picked up within 3 miles of Fulton Street")
        stat("$2", "a pound", spoken: "$2.00 a pound")
    }

    private func stat(_ figure: String, _ caption: String, spoken: String) -> some View {
        VStack(spacing: 2) {
            Text(figure)
                .font(.app(.title2).weight(.bold))
                .foregroundStyle(Theme.ink)
            Text(caption)
                .font(.app(.caption))
                .foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    /// The fourth door is no door at all: services and prices are open to
    /// anyone, and an account is asked for only at checkout.
    private var browse: some View {
        Button { session.browse() } label: {
            Text("Browse without an account")
                .font(.app(.body).weight(.semibold))
                .foregroundStyle(Theme.accent)
                .frame(maxWidth: .infinity, minHeight: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("See services and prices. You sign in only to place an order.")
    }
}

/// A sign-in under way: the nonce Apple has to echo, and the email sheet.
///
/// Owned by the screen, never by the buttons. The buttons sit inside a
/// ViewThatFits, which rebuilds its choice when the appearance or text size
/// changes, and state kept there went with it: the email sheet dropped back to
/// "Sign in" under someone filling in the sign-up form (caught by the
/// accessibility audit, 2026-12-27).
@MainActor
final class SignInFlow: ObservableObject {
    @Published var busy = false
    @Published var showEmailAuth = false
    var nonce = ""
}

extension View {
    /// The spinner and the email sheet for `SignInButtons`, on the screen that
    /// owns the flow.
    func hostsSignIn(_ flow: SignInFlow) -> some View { modifier(SignInHost(flow: flow)) }
}

private struct SignInHost: ViewModifier {
    @EnvironmentObject private var session: Session
    @ObservedObject var flow: SignInFlow

    func body(content: Content) -> some View {
        content
            .overlay { if flow.busy { ProgressView().controlSize(.large) } }
            .sheet(isPresented: $flow.showEmailAuth) {
                EmailAuthSheet()
                    .environmentObject(session)
                    .presentationCornerRadius(28)
            }
    }
}

/// The three sign-in doors and the no-inbox line under them. On the sign-in
/// screen, and in the sheet checkout raises for someone browsing.
struct SignInButtons: View {
    @EnvironmentObject private var session: Session
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var flow: SignInFlow

    var body: some View {
        VStack(spacing: 12) {
            SignInWithAppleButton(.continue) { request in
                let nonce = Self.randomNonce()
                flow.nonce = nonce
                request.requestedScopes = [.fullName, .email]
                request.nonce = Self.sha256(nonce)
            } onCompletion: { result in
                handleApple(result)
            }
            .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
            .frame(height: 54)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))

            Button {
                Task {
                    flow.busy = true
                    await session.signInWithGoogle()
                    flow.busy = false
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "g.circle.fill")
                        .font(.app(.title3))
                    Text("Continue with Google")
                        .font(.app(.body).weight(.semibold))
                }
                .frame(maxWidth: .infinity)
                .frame(height: 54)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color(.label))
            .background(Theme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Theme.line, lineWidth: 1.5)
            )
            .accessibilityLabel("Continue with Google")

            Button {
                session.errorMessage = nil
                flow.showEmailAuth = true
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "envelope.fill")
                        .font(.app(.title3))
                    Text("Continue with email")
                        .font(.app(.body).weight(.semibold))
                }
                .frame(maxWidth: .infinity)
                .frame(height: 54)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color(.label))
            .background(Theme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Theme.line, lineWidth: 1.5)
            )
            .accessibilityLabel("Continue with email")

            if let error = session.errorMessage {
                Text(error)
                    .font(.app(.footnote))
                    .foregroundStyle(Theme.danger)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.center)
                    .padding(.top, 4)
                    .textSelection(.enabled)   // so a support conversation can quote it
            }

            Text("Nothing to confirm in your inbox — you're in as soon as you sign up.")
                .font(.app(.footnote))
                .foregroundStyle(Theme.muted)   // .tertiary failed the contrast audit
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.center)
                .padding(.top, 6)
        }
    }

    private func handleApple(_ result: Result<ASAuthorization, Error>) {
        // Report what Apple actually said. Collapsing every failure into one
        // sentence made an on-device failure impossible to diagnose: Apple's
        // own sheet says "Sign Up Not Completed" and the app added nothing, so
        // there was no way to tell a cancelled tap from a misconfigured App ID
        // from a server-side rejection.
        if case let .failure(error) = result {
            let ns = error as NSError
            if let authError = error as? ASAuthorizationError, authError.code == .canceled {
                session.errorMessage = nil          // user tapped X; not an error
            } else {
                session.errorMessage =
                    "Apple sign-in failed — \(ns.domain) \(ns.code). \(ns.localizedDescription)"
            }
            return
        }

        guard case let .success(auth) = result,
              let cred = auth.credential as? ASAuthorizationAppleIDCredential
        else {
            session.errorMessage = "Apple returned an unexpected credential type."
            return
        }
        guard let tokenData = cred.identityToken,
              let token = String(data: tokenData, encoding: .utf8)
        else {
            session.errorMessage = "Apple returned no identity token."
            return
        }

        Task {
            flow.busy = true
            await session.signInWithApple(idToken: token, nonce: flow.nonce)
            flow.busy = false
        }
    }

    /// Apple requires the raw nonce at token exchange and its SHA-256 in the
    /// request; sending the same value for both defeats the replay protection.
    private static func randomNonce(length: Int = 32) -> String {
        let chars = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz-._")
        return String((0..<length).map { _ in chars[Int.random(in: 0..<chars.count)] })
    }

    private static func sha256(_ input: String) -> String {
        SHA256.hash(data: Data(input.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

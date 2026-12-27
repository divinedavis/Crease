import SwiftUI

/// Sign-in, asked for at the moment it is needed rather than at the door.
///
/// Anyone can look around: services, shop prices, a whole bill (Apple, guideline
/// 5.1.1(v), 2026-12-26). An account is needed only to place an order, so this
/// sheet goes up over the checkout and comes down on the same bag.
struct SignInSheet: View {
    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss
    @StateObject private var flow = SignInFlow()

    let title: String
    let reason: String

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(title)
                            .font(.app(.title2).weight(.bold))
                            .foregroundStyle(Theme.ink)
                            .accessibilityAddTraits(.isHeader)
                        Text(reason)
                            .font(.app(.subheadline))
                            .foregroundStyle(Theme.muted)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    SignInButtons(flow: flow)
                }
                .padding(24)
            }
            .background(Theme.canvas)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Not now") { dismiss() }
                }
            }
        }
        .hostsSignIn(flow)
        .onAppear { session.errorMessage = nil }
        .onChange(of: session.state) { _, state in
            if case .signedIn = state { dismiss() }
        }
    }
}

/// What Activity and Account show someone who has not signed in.
struct SignInCard: View {
    let title: String
    let detail: String
    let art: Illustration
    @State private var signingIn = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title)
                        .font(.app(.headline))
                        .foregroundStyle(Theme.ink)
                    Text(detail)
                        .font(.app(.subheadline))
                        .foregroundStyle(Theme.muted)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                IllustrationTile(art: art, size: 72, fill: Theme.raised, inset: 0.1)
            }
            Button("Sign in or create an account") { signingIn = true }
                .buttonStyle(InkButtonStyle())
        }
        .softCard()
        .sheet(isPresented: $signingIn) {
            SignInSheet(title: "Sign in", reason: "Your orders and saved places, on this phone.")
        }
    }
}

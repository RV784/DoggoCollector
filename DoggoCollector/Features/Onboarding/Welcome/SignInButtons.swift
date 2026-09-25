//
//  SignInButtons.swift
//  DoggoCollector
//
//  Sign in with Apple (native sheet) and Google (web sign-in via
//  ASWebAuthenticationSession), both landing on the Supabase account the
//  pack is backed up under (CLAUDE.md decision #36). Shown inside the
//  Welcome screen's glass panel.
//

import AuthenticationServices
import SwiftUI

struct SignInButtons: View {
    var buttonHeight: CGFloat = 54
    var spacing: CGFloat = 12
    /// Owned by the caller so it can make room for the line (the Welcome
    /// panel has a fixed height and grows by one row while it's showing).
    @Binding var errorMessage: String?

    @Environment(AccountAuthProvider.self) private var authProvider

    var body: some View {
        // Tinted Liquid Glass buttons rather than the stock white ones, at the
        // user's request. ⚠️ Branding: Apple's HIG only sanctions black /
        // white / white-outline Sign in with Apple buttons, and Google asks
        // for a neutral button — the dark-tinted glass is the closest match
        // to Apple's black style, but App Review could still flag it. To go
        // back, restore `SignInWithAppleButton(.continue) { … }` with
        // `.signInWithAppleButtonStyle(.white)` (see git history).
        VStack(spacing: spacing) {
        GlassEffectContainer(spacing: spacing) {
            VStack(spacing: spacing) {
                glassButton(tint: .black.opacity(0.55), label: {
                    Image(systemName: "apple.logo")
                        .font(.system(size: 19, weight: .semibold))
                    Text("Continue with Apple")
                }) {
                    try await authProvider.signInWithApple()
                }

                glassButton(tint: .white.opacity(0.22), label: {
                    Text("G")
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                    Text("Continue with Google")
                }) {
                    try await authProvider.signInWithGoogle()
                }
            }
        }

            if let errorMessage {
                Text(errorMessage)
                    .font(DoggoTextStyle.caption)
                    .foregroundStyle(.white.opacity(0.85))
                    .multilineTextAlignment(.center)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(height: SignInButtons.errorLineHeight)
                    .transition(.opacity)
            }
        }
        .disabled(authProvider.isSigningIn)
        .opacity(authProvider.isSigningIn ? 0.5 : 1)
        .overlay {
            if authProvider.isSigningIn { ProgressView().tint(.white) }
        }
    }

    static let errorLineHeight: CGFloat = 20

    private func glassButton<Label: View>(
        tint: Color,
        @ViewBuilder label: () -> Label,
        action: @escaping () async throws -> Void
    ) -> some View {
        Button {
            Task { await run(action) }
        } label: {
            HStack(spacing: DoggoSpacing.sm) { label() }
                .font(DoggoTextStyle.bodySemibold)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: buttonHeight)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.tint(tint).interactive(), in: Capsule())
    }

    private func run(_ work: () async throws -> Void) async {
        withAnimation { errorMessage = nil }
        do {
            try await work()
        } catch {
            // Backing out of either sheet isn't an error worth showing.
            if (error as? ASAuthorizationError)?.code == .canceled { return }
            if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin { return }
            withAnimation { errorMessage = "Couldn't sign you in. Please try again." }
        }
    }
}

//
//  SignInButtons.swift
//  DoggoCollector
//
//  Sign in with Apple (native sheet) and Google (Google's own
//  sign-in SDK), both landing on the Supabase account the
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
        // Black for Apple and white for Google, as their branding rules ask,
        // but on glass (the user's choice) rather than their stock buttons. If
        // App Review objects, `SignInWithAppleButton(.continue) { … }` with
        // `.signInWithAppleButtonStyle(.black)` is the stock one.
        VStack(spacing: spacing) {
        GlassEffectContainer(spacing: spacing) {
            VStack(spacing: spacing) {
                glassButton(tint: .black.opacity(0.9), text: .white, label: {
                    Image(systemName: "apple.logo")
                        .font(.system(size: 19, weight: .semibold))
                    Text("Continue with Apple")
                }) {
                    try await authProvider.signInWithApple()
                }

                glassButton(tint: .white.opacity(0.95), text: DoggoColor.ink, label: {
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
                    .foregroundStyle(DoggoColor.logInjuryFg)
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
            if authProvider.isSigningIn { ProgressView().tint(DoggoColor.ink) }
        }
    }

    static let errorLineHeight: CGFloat = 20

    private func glassButton<Label: View>(
        tint: Color, text: Color,
        @ViewBuilder label: () -> Label,
        action: @escaping () async throws -> Void
    ) -> some View {
        Button {
            Task { await run(action) }
        } label: {
            HStack(spacing: DoggoSpacing.sm) { label() }
                .font(DoggoTextStyle.bodySemibold)
                .foregroundStyle(text)
                .frame(maxWidth: .infinity)
                .frame(height: buttonHeight)
                // Or the white one is lost on the white panel. Drawn on the
                // label: over the glass, the container hides it.
                .overlay { Capsule().strokeBorder(DoggoColor.ink.opacity(0.16), lineWidth: 1.5) }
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
            if AccountAuthProvider.isCancellation(error) { return }
            withAnimation { errorMessage = "Couldn't sign you in. Please try again." }
        }
    }
}

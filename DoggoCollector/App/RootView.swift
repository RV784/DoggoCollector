//
//  RootView.swift
//  DoggoCollector
//

import SwiftUI

struct RootView: View {
    @Environment(AccountAuthProvider.self) private var authProvider
    /// Only used without a backend: the Welcome screen's button leads
    /// straight to the username step instead of to sign-in.
    @State private var passedWelcome = false
    /// The signed-in launch wall plays once per app launch, then gets out of
    /// the way for good.
    @State private var launchWallDone = false

    var body: some View {
        if authProvider.requiresSignIn && !authProvider.isSignedIn {
            // No account yet — new users and existing username-only users
            // alike sign in from the Welcome screen (their pack is kept).
            WelcomeView(onContinue: {})
        } else if authProvider.currentUsername != nil {
            // Signed in: the card wall flies in, then flies back out past the
            // viewer to reveal their Pack underneath.
            CollectionView(isCovered: !launchWallDone)
                .overlay {
                    if !launchWallDone {
                        LaunchWallOverlay { launchWallDone = true }
                            .transition(.identity)
                    }
                }
        } else if !authProvider.requiresSignIn && !passedWelcome {
            WelcomeView(onContinue: { passedWelcome = true })
        } else {
            // Signed in (or no backend) but no username yet.
            OnboardingView(onComplete: {})
        }
    }
}

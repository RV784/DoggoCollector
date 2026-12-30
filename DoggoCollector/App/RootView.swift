//
//  RootView.swift
//  DoggoCollector
//

import SwiftUI

/// The Pack, with one of two openings on top: the Welcome scene for anyone
/// who still has to sign in or give a name, or the short card wall for
/// everyone else. Each ends by uncovering the Pack, and only one ever plays.
struct RootView: View {
    @Environment(AccountAuthProvider.self) private var authProvider
    /// Stays true until Welcome has played its way out, which is a moment
    /// after there's nothing left to ask.
    @State private var isWelcoming = false
    /// The card wall plays once per launch, and not after Welcome: that's the
    /// same animation.
    @State private var launchWallDone = false

    private var needsWelcome: Bool {
        (authProvider.requiresSignIn && !authProvider.isSignedIn) || authProvider.currentUsername == nil
    }
    private var showsWelcome: Bool { needsWelcome || isWelcoming }

    var body: some View {
        ZStack {
            if !needsWelcome {
                CollectionView(isCovered: showsWelcome || !launchWallDone)
            }
            if showsWelcome {
                WelcomeView {
                    launchWallDone = true
                    isWelcoming = false
                }
                .transition(.opacity)
            } else if !launchWallDone {
                LaunchWallOverlay { launchWallDone = true }
                    .transition(.identity)
            }
        }
        // Signing out or deleting the account fades into Welcome.
        .animation(.easeInOut(duration: 0.4), value: needsWelcome)
        .onChange(of: needsWelcome, initial: true) { _, needed in
            if needed { isWelcoming = true }
        }
    }
}

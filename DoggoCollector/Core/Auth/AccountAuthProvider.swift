//
//  AccountAuthProvider.swift
//  DoggoCollector
//
//  The app's identity: a real Supabase account (Sign in with Apple, or
//  Google) in front of the existing local username. Replaces the earlier
//  Game Center layer — the account is now what the app's data is backed up
//  under, so it has to be a real sign-in, not an optional nickname.
//
//  The username itself stays exactly where it always lived (the local
//  UserProfile, via UsernameAuthProvider) and is mirrored to the
//  `profiles` table. After a reinstall, the server copy is adopted so the
//  user isn't asked for it again.
//
//  When Supabase isn't configured yet (SupabaseConfig empty), `requiresSignIn`
//  is false and the app behaves exactly as before — username-only.
//

import AuthenticationServices
import CryptoKit
import Foundation
import GoogleSignIn
import Supabase
import UIKit

@MainActor
@Observable
final class AccountAuthProvider: AuthProviding {
    private let local: UsernameAuthProvider

    /// The signed-in Supabase user, or nil.
    private(set) var userID: UUID?
    private(set) var email: String?
    /// "apple" / "google" — for Settings' "Signed in with …" row.
    private(set) var providerName: String?
    /// True while a sign-in round-trip is in flight (buttons show progress).
    private(set) var isSigningIn = false

    /// A name the identity provider gave us (Apple's full name on first
    /// sign-in, Google's profile name) — used to prefill the username step.
    private(set) var suggestedUsername: String?

    /// Set by a finished account deletion, for the Welcome screen to say so.
    var didDeleteAccount = false

    /// The nonce for the Apple request in flight; Supabase verifies its hash
    /// against the one embedded in Apple's ID token.
    private var currentAppleNonce: String?

    var currentUsername: String? { local.currentUsername }
    var isSignedIn: Bool { userID != nil }

    /// Whether the app gates on a real sign-in. Off until the backend exists,
    /// and off on the Simulator unless launched with `-requireSignIn` (see `bypassesSignIn`).
    var requiresSignIn: Bool { SupabaseService.client != nil && !Self.bypassesSignIn }

    /// The Simulator skips sign-in: the app runs as if no backend were
    /// configured — Welcome → username → Pack, nothing uploaded — so the rest
    /// of the app can be exercised without Apple/Google accounts. Launch with
    /// `-requireSignIn` (Xcode: Edit Scheme → Run → Arguments) to test the real
    /// flow there. Never on a device.
    static var bypassesSignIn: Bool {
        #if targetEnvironment(simulator)
        return !ProcessInfo.processInfo.arguments.contains("-requireSignIn")
        #else
        return false
        #endif
    }

    /// Stable identity for other systems (the Neighborhood map publisher):
    /// the account id, the same on every device the user signs in on.
    var accountID: String? { userID?.uuidString.lowercased() }

    init(local: UsernameAuthProvider) {
        self.local = local
        guard let client = SupabaseService.client else { return }
        // Restore synchronously from the keychain so a signed-in user goes
        // straight to their pack — no sign-in screen flash at launch.
        apply(client.auth.currentSession)
        Task { [weak self] in
            for await (_, session) in client.auth.authStateChanges {
                self?.apply(session)
            }
        }
    }

    private func apply(_ session: Session?) {
        let user = session?.user
        userID = user?.id
        email = user?.email
        providerName = user?.appMetadata["provider"]?.stringValue
    }

    // MARK: - Username (unchanged local flow, mirrored to the server)

    func signUp(username: String) throws {
        try local.signUp(username: username)
        EventTracker.track("username_set", ["from_provider_suggestion": .bool(username == suggestedUsername)])
        pushUsername()
    }

    func updateUsername(_ username: String) throws {
        try local.updateUsername(username)
        pushUsername()
    }

    private func pushUsername() {
        guard let client = SupabaseService.client, let userID, let name = currentUsername else { return }
        Task {
            _ = try? await client.from("profiles")
                .upsert(ProfileRow(id: userID, username: name), returning: .minimal)
                .execute()
        }
    }

    /// After sign-in on a fresh install there's no local username yet — if
    /// this account already chose one on another device, adopt it.
    private func adoptServerUsernameIfNeeded() async {
        guard let client = SupabaseService.client, let userID else { return }
        // A local username predates sign-in (an existing user signing in for
        // the first time) — the local one wins; make sure the server has it.
        if currentUsername != nil {
            pushUsername()
            return
        }
        let rows: [ProfileRow]? = try? await client.from("profiles")
            .select("id, username")
            .eq("id", value: userID)
            .limit(1)
            .execute()
            .value
        if let name = rows?.first?.username, !name.isEmpty {
            try? local.signUp(username: name)
        }
    }

    // MARK: - Sign in with Apple (native)

    /// Configures the Apple request: scopes plus the SHA-256 of a fresh nonce.
    func prepareAppleRequest(_ request: ASAuthorizationAppleIDRequest) {
        let nonce = Self.randomNonce()
        currentAppleNonce = nonce
        request.requestedScopes = [.fullName, .email]
        request.nonce = Self.sha256(nonce)
    }

    /// Runs the Apple sign-in sheet directly (for a custom-styled button —
    /// the system `SignInWithAppleButton` can't be restyled).
    func signInWithApple() async throws {
        EventTracker.track("sign_in_started", ["provider": "apple"])
        let request = ASAuthorizationAppleIDProvider().createRequest()
        prepareAppleRequest(request)
        let runner = AppleAuthorizationRunner()
        let result = await runner.run(request)
        do {
            try await completeAppleSignIn(result)
        } catch {
            Self.trackFailure(error, provider: "apple")
            throw error
        }
    }

    func completeAppleSignIn(_ result: Result<ASAuthorization, Error>) async throws {
        guard let client = SupabaseService.client else { return }
        let authorization = try result.get()
        guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
              let tokenData = credential.identityToken,
              let idToken = String(data: tokenData, encoding: .utf8) else {
            throw AccountError.missingToken
        }
        isSigningIn = true
        defer { isSigningIn = false }

        // Apple only returns the name on the very first authorization.
        if let name = credential.fullName?.givenName, !name.isEmpty {
            suggestedUsername = name
        }
        let session = try await client.auth.signInWithIdToken(
            credentials: OpenIDConnectCredentials(provider: .apple, idToken: idToken, nonce: currentAppleNonce)
        )
        apply(session)
        EventTracker.track("sign_in_succeeded", ["provider": "apple", "new_account": .bool(session.user.createdAt > Date.now.addingTimeInterval(-60))])
        await adoptServerUsernameIfNeeded()
    }

    // MARK: - Sign in with Google (Google's own iOS SDK)

    // The SDK, not Supabase's web flow: there the user signs in "to continue to
    // <project-ref>.supabase.co"; here Google names the app (decision #56). The
    // ID token goes to Supabase exactly like Apple's, nonce included.

    func signInWithGoogle() async throws {
        guard let client = SupabaseService.client,
              let presenter = Self.topViewController() else { return }
        EventTracker.track("sign_in_started", ["provider": "google"])
        isSigningIn = true
        defer { isSigningIn = false }
        let session: Session
        do {
            let nonce = Self.randomNonce()
            let google = GIDSignIn.sharedInstance
            google.configuration = GIDConfiguration(clientID: SupabaseConfig.googleClientID)
            // Forget any earlier Google account — every sign-in is an explicit choice.
            google.signOut()
            let result = try await google.signIn(
                withPresenting: presenter, hint: nil, additionalScopes: nil, nonce: Self.sha256(nonce)
            )
            guard let idToken = result.user.idToken?.tokenString else { throw AccountError.missingToken }
            session = try await client.auth.signInWithIdToken(
                credentials: OpenIDConnectCredentials(
                    provider: .google, idToken: idToken,
                    accessToken: result.user.accessToken.tokenString, nonce: nonce
                )
            )
        } catch {
            Self.trackFailure(error, provider: "google")
            throw error
        }
        apply(session)
        EventTracker.track("sign_in_succeeded", ["provider": "google", "new_account": .bool(session.user.createdAt > Date.now.addingTimeInterval(-60))])
        if let name = session.user.userMetadata["full_name"]?.stringValue?
            .split(separator: " ").first.map(String.init) {
            suggestedUsername = name
        }
        await adoptServerUsernameIfNeeded()
    }

    // MARK: - Sign out

    /// Signs out of the account. The local username/profile is left alone —
    /// signing back in with the same account picks up where it left off.
    func signOut() {
        if isSignedIn {
            EventTracker.track("signed_out", [:])
            EventTracker.shared.identify(accountID: nil)
        }
        userID = nil
        email = nil
        providerName = nil
        if let client = SupabaseService.client {
            Task { try? await client.auth.signOut() }
        } else {
            // No backend: the old behaviour — back to onboarding.
            local.signOut()
        }
    }

    /// Account deletion path: clears both the session and the local identity.
    func signOutAndForgetLocalIdentity() {
        didDeleteAccount = true
        local.signOut()
        signOut()
    }

    // MARK: - Helpers

    /// The user backed out of the Apple or Google sheet.
    static func isCancellation(_ error: Error) -> Bool {
        (error as? ASAuthorizationError)?.code == .canceled
            || (error as? GIDSignInError)?.code == .canceled
    }

    private static func topViewController() -> UIViewController? {
        var top = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }
            .first?.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }

    /// A user backing out of the sheet isn't a failure worth alarming on.
    private static func trackFailure(_ error: Error, provider: String) {
        EventTracker.track(isCancellation(error) ? "sign_in_cancelled" : "sign_in_failed",
                           ["provider": .string(provider), "error": .string(error.localizedDescription)])
    }

    private static func randomNonce(length: Int = 32) -> String {
        let charset = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._")
        var generator = SystemRandomNumberGenerator()
        return String((0..<length).map { _ in charset.randomElement(using: &generator)! })
    }

    private static func sha256(_ input: String) -> String {
        SHA256.hash(data: Data(input.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    enum AccountError: LocalizedError {
        case missingToken
        var errorDescription: String? { "No sign-in token came back. Please try again." }
    }
}

/// Drives an ASAuthorizationController and hands back its single result.
@MainActor
private final class AppleAuthorizationRunner: NSObject, ASAuthorizationControllerDelegate,
                                               ASAuthorizationControllerPresentationContextProviding {
    private var continuation: CheckedContinuation<Result<ASAuthorization, Error>, Never>?
    private var controller: ASAuthorizationController?

    func run(_ request: ASAuthorizationAppleIDRequest) async -> Result<ASAuthorization, Error> {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            let controller = ASAuthorizationController(authorizationRequests: [request])
            controller.delegate = self
            controller.presentationContextProvider = self
            self.controller = controller // retained until the delegate fires
            controller.performRequests()
        }
    }

    private func finish(_ result: Result<ASAuthorization, Error>) {
        continuation?.resume(returning: result)
        continuation = nil
        controller = nil
    }

    nonisolated func authorizationController(controller: ASAuthorizationController,
                                             didCompleteWithAuthorization authorization: ASAuthorization) {
        MainActor.assumeIsolated { finish(.success(authorization)) }
    }

    nonisolated func authorizationController(controller: ASAuthorizationController,
                                             didCompleteWithError error: Error) {
        MainActor.assumeIsolated { finish(.failure(error)) }
    }

    nonisolated func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            UIApplication.shared.connectedScenes
                .compactMap { ($0 as? UIWindowScene)?.keyWindow }
                .first ?? ASPresentationAnchor()
        }
    }
}

private struct ProfileRow: Codable {
    let id: UUID
    let username: String
}

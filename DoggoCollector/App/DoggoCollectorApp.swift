//
//  DoggoCollectorApp.swift
//  DoggoCollector
//

import GoogleSignIn
import SwiftUI
import SwiftData

@main
struct DoggoCollectorApp: App {
    // Only needed for the CKShare-accept callback (decision #18) — see
    // AppDelegate/SceneDelegate's own comments for why this can't be a
    // pure-SwiftUI hook on this SDK.
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let modelContainer: ModelContainer
    @State private var authProvider: AccountAuthProvider
    @State private var sync = SupabaseSync.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var shareCoordinator = CloudKitShareCoordinator.shared
    // Constructed at launch so its Transaction.updates listener is alive
    // from the start (refunds/Ask-to-Buy approvals can arrive any time),
    // per Apple's StoreKit 2 guidance — see GuardianEntitlementStore.
    @State private var entitlements: GuardianEntitlementStore
    /// The device display's corner radius, resolved once at the window root
    /// (must be read here, not inside a NavigationStack — see DisplayMetrics).
    @State private var displayMetrics = DisplayMetrics()

    init() {
        // Register the Poster Maker's bundled display fonts (Baloo 2 / Nunito
        // Sans / Caveat) once, before any view can ask for them.
        PosterFont.register()
        do {
            // CloudKit-backed private sync (decision #18). Every model
            // passed here needs a literal default (or optionality) on
            // every stored property for CloudKit-backed SwiftData — see
            // CaughtDog.swift/UserProfile.swift's matching comment.
            let config = ModelConfiguration(cloudKitDatabase: .private("iCloud.com.DoggoCollector"))
            modelContainer = try ModelContainer(
                for: CaughtDog.self, UserProfile.self, CareEntry.self,
                MedicationSchedule.self, MedicalRecord.self, MedicalAttachment.self,
                DogPhoto.self, Poster.self,
                configurations: config
            )
        } catch {
            fatalError("Failed to create ModelContainer: \(error)")
        }
        // A Supabase account (Apple/Google) in front of the local username.
        let auth = AccountAuthProvider(local: UsernameAuthProvider(modelContext: modelContainer.mainContext))
        _authProvider = State(initialValue: auth)
        let store = GuardianEntitlementStore()
        _entitlements = State(initialValue: store)
        // Backs up everything except dog pictures once the user is signed in,
        // and records what they do (EventTracker → the `events` table).
        SupabaseSync.shared.start(container: modelContainer, auth: auth, entitlements: store)
        TrainingShare.shared.start(container: modelContainer)
        // Firebase Analytics (decision #52) — a no-op until
        // GoogleService-Info.plist is in the bundle.
        EventTracker.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                // The Google sign-in page's way back into the app.
                .onOpenURL { GIDSignIn.sharedInstance.handle($0) }
                .environment(authProvider)
                .environment(sync)
                .environment(entitlements)
                // Upload on sign-in and whenever the app comes or goes.
                // A brand-new sign-in is always "due" (no previous sync for
                // that account); otherwise at most every 12h (decision #51).
                .task(id: authProvider.userID) {
                    EventTracker.shared.identify(accountID: authProvider.accountID)
                    TrainingShare.shared.accountChanged(to: authProvider.userID)
                    await sync.syncIfDue()
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase != .inactive { Task { await sync.syncIfDue() } }
                    if phase == .active { sync.refreshAnalyticsUserProperties() }
                }
                .environment(displayMetrics)
                // Resolve the display's corner radius at the window root, where
                // the concentric container IS the display. A background reader
                // so it never interferes with any view's layout/morphs.
                .background {
                    // Re-read on every change, not once on appear: iPhone Duo
                    // has TWO displays with different corner radii, and the
                    // app moves between them as the device folds. A value
                    // cached at launch is simply wrong on the other display.
                    Color.clear
                        .onGeometryChange(for: CGFloat?.self) { geo in
                            geo.concentricCornerRadii?.bottomLeading
                        } action: { radius in
                            displayMetrics.displayCornerRadius = radius
                        }
                        .ignoresSafeArea()
                }
                // The app has no designed dark theme anywhere — every
                // DoggoColor value is a hardcoded light-mode hex. Without
                // this, native system-styled text (TextField input/
                // placeholder color, navigationTitle) silently follows the
                // system Dark Mode setting while those backgrounds don't,
                // producing invisible white-on-white/cream text (seen in
                // AddMedicationSheet's fields and TodaysCareView's title).
                // Pinning the whole app to light closes this out for good
                // rather than patching each affected screen individually.
                .preferredColorScheme(.light)
                .sheet(isPresented: Binding(
                    get: { shareCoordinator.pendingMetadata != nil },
                    set: { if !$0 { shareCoordinator.pendingMetadata = nil } }
                )) {
                    if let metadata = shareCoordinator.pendingMetadata {
                        HandoverAcceptSheet(metadata: metadata) {
                            shareCoordinator.pendingMetadata = nil
                        }
                    }
                }
        }
        .modelContainer(modelContainer)
    }
}

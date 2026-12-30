//
//  SettingsView.swift
//  DoggoCollector
//

import SwiftUI
import SwiftData
import UserNotifications

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(AccountAuthProvider.self) private var authProvider
    @Environment(SupabaseSync.self) private var sync
    @AppStorage(PhotoLibrarySaver.enabledKey) private var saveToPhotos = true

    @Environment(\.scenePhase) private var scenePhase
    @State private var locationProvider = LocationProvider()
    @State private var notificationStatus: UNAuthorizationStatus = .notDetermined
    @State private var showEditUsername = false
    @State private var editedUsername = ""
    @State private var showDeleteConfirmation = false
    @State private var isDeletingAccount = false
    @State private var showDeleteFailed = false
    @State private var showTrainingConsent = false
    @AppStorage(NeighborhoodPublisher.consentKey) private var neighborhoodShare = false
    @AppStorage(NeighborhoodPublisher.consentSeenKey) private var hasSeenNeighborhoodConsent = false

    var body: some View {
        page
            .background { LivingBackground() }
            .trackScreen("settings")
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(true)
            .toolbar {
                // No .glassCircleChrome() — the native bar already supplies
                // its own glass circle per toolbar item.
                ToolbarItem(placement: .topBarLeading) {
                    Button(action: { dismiss() }) {
                        Label("Back", systemImage: "chevron.left")
                            .labelStyle(.iconOnly)
                            .foregroundStyle(DoggoColor.marigold)
                    }
                }
            }
            .alert("Edit username", isPresented: $showEditUsername) {
                TextField("Username", text: $editedUsername)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                Button("Save") {
                    try? authProvider.updateUsername(editedUsername)
                    EventTracker.track("username_changed", [:])
                }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Delete account?", isPresented: $showDeleteConfirmation) {
                Button("Delete", role: .destructive, action: deleteAccount)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This permanently deletes your pack and profile from this device and removes your account's backup. This can't be undone.")
            }
            .alert("Couldn't delete your account", isPresented: $showDeleteFailed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Your account and pack are still here. Check your connection and try again.")
            }
            .sheet(isPresented: $showTrainingConsent) { TrainingConsentSheet() }
            .task {
                notificationStatus = await MedicationReminder.authorizationStatus()
            }
            // The toggle-off/denied path deep-links to system Settings —
            // without this, granting permission there and returning would
            // leave the toggle stuck showing "off" until this screen is
            // dismissed and reopened (unlike CareView's location status,
            // which is genuinely live via LocationProvider's delegate).
            .onChange(of: scenePhase) { _, newPhase in
                guard newPhase == .active else { return }
                Task { notificationStatus = await MedicationReminder.authorizationStatus() }
            }
    }

    // MARK: - The page

    private var page: some View {
        ScrollView {
            VStack(spacing: DoggoSpacing.xl) {
                profileCard
                if authProvider.isSignedIn { backupCard }
                preferencesCard
                if AppConfig.showsDeveloperTools { developerCard }
                supportCard
                accountCard
                Text(versionText)
                    .font(DoggoTextStyle.caption)
                    .foregroundStyle(DoggoColor.inkMuted)
            }
            .padding(DoggoSpacing.lg)
            .doggoReadableWidth()
        }
    }

    private var profileCard: some View {
        SettingsCard {
            Button {
                editedUsername = authProvider.currentUsername ?? ""
                showEditUsername = true
            } label: {
                HStack(spacing: DoggoSpacing.lg) {
                    ScoutMascot(expression: .happy, size: 46)
                        .frame(width: 68, height: 68)
                        .background(DoggoColor.logFedBg, in: Circle())
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(authProvider.currentUsername ?? "friend")
                            .font(DoggoTextStyle.headline)
                            .foregroundStyle(DoggoColor.ink)
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .contentTransition(.interpolate)
                        HStack(spacing: 5) {
                            if authProvider.providerName == "apple" { Image(systemName: "apple.logo") }
                            // A private-relay address is long: shrink a little, then
                            // cut the middle, since both ends of it matter.
                            Text(accountLine).lineLimit(1).truncationMode(.middle).minimumScaleFactor(0.8)
                        }
                        .font(DoggoTextStyle.caption)
                        .foregroundStyle(DoggoColor.inkMuted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "pencil")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(DoggoColor.marigoldDark)
                        .frame(width: 36, height: 36)
                        .background(DoggoColor.logFedBg, in: Circle())
                }
                .padding(DoggoSpacing.lg)
                .contentShape(Rectangle())
            }
            .buttonStyle(SettingsRowButtonStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Username, \(authProvider.currentUsername ?? "")")
            .accessibilityValue(accountLine)
            .accessibilityHint("Edits your username")
            .accessibilityAddTraits(.isButton)
        }
        .animation(.snappy, value: authProvider.currentUsername)
    }

    private var accountLine: String {
        guard authProvider.isSignedIn else { return "On this iPhone only" }
        if let email = authProvider.email, !email.isEmpty { return email }
        switch authProvider.providerName {
        case "apple": return "Signed in with Apple"
        case "google": return "Signed in with Google"
        default: return "Signed in"
        }
    }

    // MARK: Backup

    /// Honest backup status: when it last succeeded, or that it's failing.
    private var backupCard: some View {
        let failed = sync.lastError != nil && !sync.isSyncing
        let done = sync.lastSyncedAt != nil && !failed
        return SettingsCard(title: "Backup", footer: backupFooter) {
            // Keeps "2 minutes ago" true while the screen is open.
            TimelineView(.everyMinute) { _ in
                SettingsRow(
                    icon: SettingsIcon(name: failed ? "exclamationmark.icloud.fill" : (done ? "checkmark.icloud.fill" : "icloud.fill"),
                                       fg: failed ? DoggoColor.statusAttnAccent : DoggoColor.statusDoneAccent,
                                       bg: failed ? DoggoColor.statusAttnBg : DoggoColor.statusDoneBg),
                    title: sync.isSyncing ? "Backing up\u{2026}" : (failed ? "Not backed up" : (done ? "Backed up" : "Waiting to back up")),
                    caption: backupCaption(failed: failed)
                ) {
                    Button { Task { await sync.syncNow() } } label: {
                        ZStack {
                            Text("Back up now").opacity(sync.isSyncing ? 0 : 1)
                            if sync.isSyncing { ProgressView() }
                        }
                        .font(DoggoFont.body(13, weight: .bold))
                        .foregroundStyle(DoggoColor.ink)
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .background(DoggoColor.chipCream, in: Capsule())
                    }
                    .buttonStyle(ScalePressButtonStyle())
                    .disabled(sync.isSyncing)
                }
            }
        }
        .animation(.snappy, value: sync.isSyncing)
    }

    private func backupCaption(failed: Bool) -> String? {
        if failed { return "It will try again by itself." }
        guard let last = sync.lastSyncedAt else { return nil }
        // Newer than a minute reads as "in 0 seconds" or "now".
        return Date.now.timeIntervalSince(last) < 60 ? "Just now" : last.formatted(.relative(presentation: .named))
    }

    private var backupFooter: String {
        let backup = "Keeps your dogs\u{2019} details, care logs and medical records safe in your account."
        return TrainingShare.isAvailable
            ? backup + " Dog photos stay on your devices and in your Photos library, apart from the ones you choose to share under Help Scout learn."
            : backup + " Dog photos stay on your devices and in your Photos library."
    }

    // MARK: Preferences

    private var preferencesCard: some View {
        SettingsCard(title: "Preferences") {
            SettingsToggleRow(
                icon: SettingsIcon(name: "photo.on.rectangle.angled", fg: DoggoColor.recordPhotoFg, bg: DoggoColor.recordPhotoBg),
                title: "Save to Photos",
                caption: "Keeps a copy of every dog photo you take in your Photos library.",
                isOn: $saveToPhotos)
            SettingsToggleRow(
                icon: SettingsIcon(name: "bell.fill", fg: DoggoColor.logFedFg, bg: DoggoColor.logFedBg),
                title: "Notifications",
                caption: "Medicine reminders.",
                isOn: Binding(get: { notificationsEnabled }, set: handleNotificationToggle))
            SettingsToggleRow(
                icon: SettingsIcon(name: "map.fill", fg: DoggoColor.logMedFg, bg: DoggoColor.logMedBg),
                title: "Neighborhood map",
                caption: "Shows your name and pack totals by area, never exact spots.",
                isOn: Binding(get: { neighborhoodShare }, set: handleNeighborhoodToggle))
            if TrainingShare.isAvailable && authProvider.isSignedIn {
                trainingShareRow
            }
            Button(action: openLocationPermission) {
                SettingsRow(
                    icon: SettingsIcon(name: "location.fill", fg: DoggoColor.logVaxFg, bg: DoggoColor.logVaxBg),
                    title: "Location",
                    caption: "Finds vets near you and remembers where you met each dog."
                ) {
                    SettingsDisclosure(value: locationStatusText)
                }
            }
            .buttonStyle(SettingsRowButtonStyle())
        }
    }

    /// On asks the full question first (TrainingConsentSheet) and only a yes
    /// there turns it on. Off deletes what was shared.
    private var trainingShareRow: some View {
        SettingsToggleRow(
            icon: SettingsIcon(name: "sparkles", fg: DoggoColor.marigoldDark, bg: DoggoColor.chipCream),
            title: "Help Scout learn",
            caption: TrainingShare.shared.isDeletionPending
                ? "Deleting the photos you shared. If you're offline, this finishes when you're back online."
                : "Share up to 4 photos of each dog, and how you describe it, to improve how the app describes dogs. Turning this off deletes what you shared.",
            isOn: Binding(get: { TrainingShare.shared.isOn }, set: { on in
                if on { showTrainingConsent = true } else { Task { await TrainingShare.shared.turnOff() } }
            }))
    }

    // MARK: The rest

    private var developerCard: some View {
        SettingsCard(title: "Developer") {
            Button { DummyDogSeeder.seed(in: modelContext) } label: {
                SettingsRow(icon: SettingsIcon(name: "plus", fg: DoggoColor.inkMuted, bg: DoggoColor.statusUnknownBg), title: "Add dummy dogs")
            }
            Button { DummyDogSeeder.removeAll(in: modelContext) } label: {
                SettingsRow(icon: SettingsIcon(name: "minus", fg: DoggoColor.inkMuted, bg: DoggoColor.statusUnknownBg), title: "Remove dummy dogs")
            }
        }
        .buttonStyle(SettingsRowButtonStyle())
    }

    private var supportCard: some View {
        SettingsCard(title: "Support") {
            Link(destination: URL(string: "mailto:hello@doggocollector.app")!) {
                SettingsRow(icon: SettingsIcon(name: "envelope.fill", fg: DoggoColor.recordPhotoFg, bg: DoggoColor.recordPhotoBg),
                            title: "Help & contact") { SettingsDisclosure() }
            }
            // The App Store wants it reachable from inside the app.
            if let policy = AppConfig.privacyPolicyURL {
                Link(destination: policy) {
                    SettingsRow(icon: SettingsIcon(name: "hand.raised.fill", fg: DoggoColor.logMedFg, bg: DoggoColor.logMedBg),
                                title: "Privacy policy") { SettingsDisclosure() }
                }
            }
        }
        .buttonStyle(SettingsRowButtonStyle())
    }

    private var accountCard: some View {
        SettingsCard(title: "Account") {
            if authProvider.isSignedIn {
                Button { authProvider.signOut() } label: {
                    SettingsRow(icon: SettingsIcon(name: "rectangle.portrait.and.arrow.right", fg: DoggoColor.inkMuted, bg: DoggoColor.statusUnknownBg),
                                title: "Sign out")
                }
            }
            Button { showDeleteConfirmation = true } label: {
                SettingsRow(icon: SettingsIcon(name: "trash.fill", fg: DoggoColor.logInjuryFg, bg: DoggoColor.logInjuryBg),
                            title: "Delete account", titleColor: DoggoColor.logInjuryFg) {
                    if isDeletingAccount { ProgressView() }
                }
            }
            .disabled(isDeletingAccount)
        }
        .buttonStyle(SettingsRowButtonStyle())
    }

    private var versionText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "", build = info?["CFBundleVersion"] as? String ?? ""
        return "MyDoggos \(version) (\(build))"
    }

    // MARK: - Actions

    private var notificationsEnabled: Bool {
        notificationStatus == .authorized || notificationStatus == .provisional || notificationStatus == .ephemeral
    }

    /// Toggling on from `.notDetermined` requests permission directly;
    /// otherwise (already denied, or turning "off") apps can't change their
    /// own notification permission, so this deep-links to system Settings
    /// instead of faking a local off-state — same pattern as CareView's
    /// location row.
    private func handleNotificationToggle(_ newValue: Bool) {
        EventTracker.track("setting_changed", ["setting": "notifications", "value": .bool(newValue)])
        if newValue && notificationStatus == .notDetermined {
            Task {
                _ = await MedicationReminder.requestAuthorization()
                notificationStatus = await MedicationReminder.authorizationStatus()
            }
        } else {
            if let url = URL(string: UIApplication.openSettingsURLString) {
                UIApplication.shared.open(url)
            }
        }
    }

    /// On → publish current aggregates; off → delete everything this
    /// person ever published (deterministic record names make withdrawal a
    /// real delete, not a soft hide). Either way this counts as having
    /// answered the map's one-time consent ask.
    private func handleNeighborhoodToggle(_ newValue: Bool) {
        EventTracker.track("setting_changed", ["setting": "neighborhood_share", "value": .bool(newValue)])
        neighborhoodShare = newValue
        hasSeenNeighborhoodConsent = true
        let allCatches = (try? modelContext.fetch(FetchDescriptor<CaughtDog>())) ?? []
        Task {
            if newValue {
                await NeighborhoodPublisher.publishIfNeeded(
                    catches: allCatches,
                    displayName: authProvider.currentUsername,
                    accountID: authProvider.accountID
                )
            } else {
                await NeighborhoodPublisher.withdrawAll(accountID: authProvider.accountID)
            }
        }
    }

    private var locationStatusText: String {
        switch locationProvider.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways: "On"
        case .denied, .restricted: "Off"
        default: "Not set"
        }
    }

    /// Asks the first time; after that only the iPhone's own Settings can
    /// change it.
    private func openLocationPermission() {
        if locationProvider.authorizationStatus == .notDetermined {
            locationProvider.requestAuthorization()
        } else if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    /// The server first: it needs the session, and if it can't be reached
    /// nothing is deleted here either, so there's something to try again with.
    private func deleteAccount() {
        isDeletingAccount = true
        let accountID = authProvider.accountID
        Task {
            // Also withdraws this person's public neighborhood-map records;
            // nothing waits on that one.
            Task { await NeighborhoodPublisher.withdrawAll(accountID: accountID) }
            guard await sync.deleteAllRemoteData() else {
                isDeletingAccount = false
                showDeleteFailed = true
                return
            }
            neighborhoodShare = false
            // Cancel every dog's reminders before the cascade-delete — without
            // this, stray "Time for {name}'s {drug}" notifications could still
            // fire for dogs that no longer exist until the next CollectionView
            // sweep happens to run.
            for dog in (try? modelContext.fetch(FetchDescriptor<CaughtDog>())) ?? [] {
                MedicationReminder.cancelAll(for: dog)
            }
            try? modelContext.delete(model: CaughtDog.self)
            try? modelContext.delete(model: UserProfile.self)
            authProvider.signOutAndForgetLocalIdentity()
            dismiss()
        }
    }
}

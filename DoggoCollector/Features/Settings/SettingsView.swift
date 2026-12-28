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
        settingsList
            .scrollContentBackground(.hidden)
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
                            .foregroundStyle(DoggoColor.ink)
                    }
                }
            }
            .alert("Edit username", isPresented: $showEditUsername) {
                TextField("Username", text: $editedUsername)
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

    private var settingsList: some View {
        List {
            Section("Profile") {
                Button {
                    editedUsername = authProvider.currentUsername ?? ""
                    showEditUsername = true
                } label: {
                    row(icon: "person.fill", title: "Username", value: authProvider.currentUsername ?? "")
                }
            }

            if authProvider.isSignedIn {
                Section {
                    row(icon: accountIcon, title: "Account", value: authProvider.email ?? accountProviderTitle)
                    backupRow
                    Button(role: .destructive) {
                        authProvider.signOut()
                    } label: {
                        Label("Sign out", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                } header: {
                    Text("Account")
                } footer: {
                    Text(accountFooter)
                }
            }

            Section("Preferences") {
                VStack(alignment: .leading, spacing: DoggoSpacing.xs) {
                    Toggle(isOn: $saveToPhotos) {
                        Label("Save to Photos", systemImage: "photo.on.rectangle.angled")
                    }
                    Text("Every photo you take of a dog is also saved to your Photos library, as a Live Photo when Live is on.")
                        .font(DoggoTextStyle.caption)
                        .foregroundStyle(DoggoColor.inkMuted)
                }
                Toggle(isOn: Binding(get: { notificationsEnabled }, set: handleNotificationToggle)) {
                    Label("Notifications", systemImage: "bell.fill")
                }
                HStack {
                    Label("Location", systemImage: "location.fill")
                    Spacer()
                    Text(locationStatusText)
                        .foregroundStyle(DoggoColor.inkMuted)
                }
                VStack(alignment: .leading, spacing: DoggoSpacing.xs) {
                    Toggle(isOn: Binding(get: { neighborhoodShare }, set: handleNeighborhoodToggle)) {
                        Label("Neighborhood map", systemImage: "map.fill")
                    }
                    Text("Show your name and pack totals by neighborhood — never exact spots.")
                        .font(DoggoTextStyle.caption)
                        .foregroundStyle(DoggoColor.inkMuted)
                }
                if TrainingShare.isAvailable && authProvider.isSignedIn {
                    trainingShareRow
                }
            }

            if AppConfig.showsDeveloperTools {
                Section("Developer") {
                    Button {
                        DummyDogSeeder.seed(in: modelContext)
                    } label: {
                        Label("Add dummy dogs", systemImage: "plus.square.on.square")
                    }
                    Button(role: .destructive) {
                        DummyDogSeeder.removeAll(in: modelContext)
                    } label: {
                        Label("Remove dummy dogs", systemImage: "minus.square")
                    }
                }
            }

            Section("Support") {
                Link(destination: URL(string: "mailto:hello@doggocollector.app")!) {
                    Label("Help & contact", systemImage: "questionmark.circle.fill")
                }
            }

            Section {
                Button(role: .destructive) {
                    showDeleteConfirmation = true
                } label: {
                    HStack {
                        Label("Delete account", systemImage: "trash.fill")
                        if isDeletingAccount {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(isDeletingAccount)
            }
        }
    }

    private var accountFooter: String {
        let backup = "Your pack's details, care logs and medical records are backed up to your account."
        return TrainingShare.isAvailable
            ? backup + " Dog photos stay on your devices and in your Photos library, apart from the ones you choose to share under Help Scout learn."
            : backup + " Dog photos stay on your devices and in your Photos library."
    }

    /// On asks the full question first (TrainingConsentSheet) and only a yes
    /// there turns it on. Off deletes what was shared.
    private var trainingShareRow: some View {
        VStack(alignment: .leading, spacing: DoggoSpacing.xs) {
            Toggle(isOn: Binding(get: { TrainingShare.shared.isOn }, set: { on in
                if on { showTrainingConsent = true } else { Task { await TrainingShare.shared.turnOff() } }
            })) {
                Label("Help Scout learn", systemImage: "sparkles")
            }
            Text(TrainingShare.shared.isDeletionPending
                 ? "Deleting the photos you shared. If you're offline, this finishes when you're back online."
                 : "Share up to 4 photos of each dog, and how you describe it, to improve how the app describes dogs. Turning this off deletes what you shared.")
                .font(DoggoTextStyle.caption)
                .foregroundStyle(DoggoColor.inkMuted)
        }
    }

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
        case .authorizedWhenInUse, .authorizedAlways: "Allowed"
        case .denied, .restricted: "Denied"
        default: "Not set"
        }
    }

    private var accountProviderTitle: String {
        switch authProvider.providerName {
        case "apple": "Apple"
        case "google": "Google"
        default: "Signed in"
        }
    }

    private var accountIcon: String {
        authProvider.providerName == "apple" ? "apple.logo" : "person.crop.circle.fill"
    }

    /// Honest backup status: when it last succeeded, or that it's failing.
    private var backupRow: some View {
        HStack {
            Label("Backup", systemImage: "arrow.triangle.2.circlepath.icloud")
            Spacer()
            Group {
                if sync.isSyncing {
                    ProgressView()
                } else if sync.lastError != nil {
                    Text("Not backed up — will retry")
                } else if let last = sync.lastSyncedAt {
                    Text(last, format: .relative(presentation: .named))
                } else {
                    Text("Waiting")
                }
            }
            .foregroundStyle(DoggoColor.inkMuted)
        }
        .contentShape(Rectangle())
        .onTapGesture { Task { await sync.syncNow() } }
    }

    private func row(icon: String, title: String, value: String) -> some View {
        HStack {
            Label(title, systemImage: icon)
            Spacer()
            Text(value).foregroundStyle(DoggoColor.inkMuted)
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

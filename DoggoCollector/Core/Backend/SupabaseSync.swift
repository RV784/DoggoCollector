//
//  SupabaseSync.swift
//  DoggoCollector
//
//  One-way, LEAN backup of the signed-in user's pack to Supabase: dogs, care
//  logs, medications and medical records (+ their files, to the private
//  `medical-records` bucket), and the profile row. Never dog pictures, photo
//  details, posters or Live Photo movies — those stay on-device, in the
//  user's iCloud via CloudKit, and in their Photos library. (People can choose
//  to share some dog photos for training; that's TrainingShare, which only
//  borrows this file's weekly moment.)
//
//  Lean because the free plan has to carry ~50k monthly users for a year
//  (decision #51): 500 MB of database for everyone who ever signs up, and
//  ~1 GB/month of request logs. So every byte and every request counts.
//
//  Local-first, same as the rest of the app: SwiftData stays the source of
//  truth and this never blocks the UI. A sync walks the store, encodes each
//  row, and compares a content hash with the last one it successfully
//  uploaded — only changed rows go out, and rows that vanished locally are
//  deleted remotely. Hashes are kept per account, so signing in with a
//  different account uploads everything fresh for that account.
//
//  Triggers: app launch/foreground/background — but at most once a WEEK —
//  plus signing in and a manual retry, which always run. A sync with nothing
//  changed makes zero requests. Trade-off, accepted (decision #53): an edit
//  can wait up to 7 days for its server copy (CloudKit still has it within
//  seconds for iCloud users).
//
//  Medical-record FILES upload only when the device has no iCloud account —
//  for iCloud users they're already in iCloud via CloudKit. The record rows
//  themselves always upload (they're tiny).
//
//  The server clears the backup of any account unused for 6 months
//  (purge_inactive_backups in supabase/schema.sql). A device whose last sync
//  is older than ~5 months therefore forgets its upload hashes and sends
//  everything again, so a returning user's backup is rebuilt in full.
//
//  Deliberately NOT here yet: restoring FROM Supabase onto a new device.
//  CloudKit already restores the pack for anyone with iCloud space; pulling
//  the same records from a second source at the same time would create
//  duplicates (SwiftData+CloudKit doesn't dedupe by our `id`). A restore
//  path for iCloud-less users is the follow-up this makes possible.
//

import CloudKit
import CoreLocation
import CryptoKit
import Foundation
import SwiftData
import Supabase
import UserNotifications

@MainActor
@Observable
final class SupabaseSync {
    static let shared = SupabaseSync()

    private(set) var isSyncing = false
    private(set) var lastSyncedAt: Date?
    private(set) var lastError: String?

    private var container: ModelContainer?
    private weak var auth: AccountAuthProvider?
    private weak var entitlements: GuardianEntitlementStore?
    private static let minimumInterval: TimeInterval = 7 * 24 * 3600
    private static let profileInterval: TimeInterval = 7 * 24 * 3600
    /// Comfortably inside the server's 6-month purge, so a cleared backup is
    /// always noticed.
    private static let fullResendAfter: TimeInterval = 150 * 24 * 3600
    /// Rows belong to an account AND an id: two accounts used on one phone
    /// each keep their own copy of the same dogs (decision #56).
    private static let rowKey = "user_id,id"

    private init() {}

    func start(container: ModelContainer, auth: AccountAuthProvider, entitlements: GuardianEntitlementStore) {
        self.container = container
        self.auth = auth
        self.entitlements = entitlements
    }

    /// The automatic trigger (launch, foreground, background): runs only if
    /// the last successful sync is more than 12 hours old.
    func syncIfDue() async {
        guard let userID = auth?.userID else { return }
        let last = UserDefaults.standard.object(forKey: lastSyncKey(for: userID)) as? Date ?? .distantPast
        if Date().timeIntervalSince(last) > Self.minimumInterval { await backUp() }
        await TrainingShare.shared.runIfDue()
    }

    /// Always runs — sign-in, the Settings "Backup" row, before deleting.
    func syncNow() async {
        await backUp()
        await TrainingShare.shared.run()
    }

    private func backUp() async {
        guard let client = SupabaseService.client,
              let context = container?.mainContext,
              let userID = auth?.userID,
              !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }

        var hashes = loadHashes(for: userID)
        let last = UserDefaults.standard.object(forKey: lastSyncKey(for: userID)) as? Date ?? .distantPast
        if Date().timeIntervalSince(last) > Self.fullResendAfter {
            // The server may have cleared this backup — rebuild it. No date at
            // all counts too: builds before decision #53 never recorded one.
            // Blank the row hashes rather than drop them, so rows deleted
            // locally are still removed remotely; `file/` markers stay, since
            // the server never clears files.
            for key in hashes.keys where !key.hasPrefix("file/") { hashes[key] = "" }
        }
        let uploadFiles = await !Self.hasICloudAccount()
        do {
            let snapshot = try Snapshot(context: context, userID: userID, uploadFiles: uploadFiles)
            try await pushProfile(snapshot: snapshot, client: client, userID: userID, hashes: &hashes)
            // Parents before children: foreign keys need the dog row first.
            try await push(snapshot.dogs, table: "dogs", client: client, hashes: &hashes)
            try await push(snapshot.careEntries, table: "care_entries", client: client, hashes: &hashes)
            try await push(snapshot.schedules, table: "medication_schedules", client: client, hashes: &hashes)
            try await push(snapshot.records, table: "medical_records", client: client, hashes: &hashes)
            try await pushAttachments(snapshot.attachments, client: client, userID: userID, hashes: &hashes)

            // Children before parents for deletes (cascade covers most of it,
            // but an orphaned child — its dog still alive — needs its own).
            let liveKeys = snapshot.allKeys
            for table in ["medical_attachments", "medical_records",
                          "medication_schedules", "care_entries", "dogs"] {
                try await deleteMissing(table: table, liveKeys: liveKeys, client: client,
                                        userID: userID, hashes: &hashes)
            }
            lastSyncedAt = .now
            lastError = nil
            UserDefaults.standard.set(Date.now, forKey: lastSyncKey(for: userID))
        } catch {
            lastError = error.localizedDescription
        }
        saveHashes(hashes, for: userID)
    }

    /// Account deletion: removes everything this user ever uploaded. False when
    /// the server still has the account; then nothing on the phone should be
    /// deleted either.
    func deleteAllRemoteData() async -> Bool {
        guard let client = SupabaseService.client, let userID = auth?.userID else { return true }
        // A backup still running could put files back after they're deleted.
        while isSyncing { try? await Task.sleep(for: .milliseconds(200)) }
        isSyncing = true
        defer { isSyncing = false }
        do {
            // Storage files first: they can't be deleted from SQL, and once
            // the account is gone nobody could find them again.
            try await TrainingShare.shared.deleteEverything(client: client, userID: userID)
            forgetUploadedFiles(for: userID)
            try await SupabaseService.deleteAllFiles(in: SupabaseConfig.medicalBucket, of: userID, client: client)
            // Then the account itself, which cascades to every table. See
            // delete_my_account() in supabase/schema.sql.
            try await client.rpc("delete_my_account").execute()
        } catch {
            return false
        }
        UserDefaults.standard.removeObject(forKey: hashesKey(for: userID))
        UserDefaults.standard.removeObject(forKey: lastSyncKey(for: userID))
        EventTracker.track("account_deleted", [:])
        EventTracker.shared.reset()
        return true
    }

    // MARK: - Profile

    /// Who the user is, on what device, with which settings. Re-sent when
    /// anything changes, else weekly so `last_seen_at` stays roughly fresh.
    private func pushProfile(snapshot: Snapshot, client: SupabaseClient, userID: UUID,
                             hashes: inout [String: String]) async throws {
        let defaults = UserDefaults.standard
        let locationManager = CLLocationManager()
        let permission = locationManager.authorizationStatus
        let coordinate = Self.coarse(permission.isAuthorized ? locationManager.location?.coordinate : nil)
        let notifications: String = switch await MedicationReminder.authorizationStatus() {
        case .authorized: "authorized"
        case .denied: "denied"
        case .provisional: "provisional"
        case .ephemeral: "ephemeral"
        case .notDetermined: "not_determined"
        @unknown default: "unknown"
        }
        let row = ProfileDetailsRow(
            id: userID,
            username: auth?.currentUsername,
            email: auth?.email,
            authProvider: auth?.providerName,
            appVersion: DeviceInfo.appVersion,
            appBuild: DeviceInfo.appBuild,
            osVersion: DeviceInfo.osVersion,
            deviceModel: DeviceInfo.model,
            locale: Locale.current.identifier,
            timezone: TimeZone.current.identifier,
            lastLatitude: coordinate?.latitude,
            lastLongitude: coordinate?.longitude,
            locationPermission: permission.label,
            notifications: notifications,
            neighborhoodShare: defaults.bool(forKey: NeighborhoodPublisher.consentKey),
            saveToPhotos: PhotoLibrarySaver.isEnabled,
            livePhotos: defaults.object(forKey: "livePhotoCaptureEnabled") as? Bool ?? true,
            guardianUnlocked: entitlements?.isUnlocked ?? false,
            dogCount: snapshot.dogs.count,
            wardCount: snapshot.dogs.filter(\.isWard).count,
            photoCount: (try? container?.mainContext.fetchCount(FetchDescriptor<DogPhoto>())) ?? 0,
            lastSeenAt: .now
        )
        let hashKey = "profiles/self"
        let stampKey = "supabase.sync.profileStamp.\(userID.uuidString)"
        let lastPush = defaults.object(forKey: stampKey) as? Date ?? .distantPast
        guard hashes[hashKey] != row.contentHash || Date().timeIntervalSince(lastPush) > Self.profileInterval else { return }
        try await client.from("profiles").upsert(row, returning: .minimal).execute()
        hashes[hashKey] = row.contentHash
        defaults.set(Date.now, forKey: stampKey)
    }

    /// ~100m, the same coarsening the app applies to every stored location.
    private static func coarse(_ coordinate: CLLocationCoordinate2D?) -> CLLocationCoordinate2D? {
        guard let c = coordinate, CLLocationCoordinate2DIsValid(c), !(c.latitude == 0 && c.longitude == 0) else { return nil }
        return CLLocationCoordinate2D(latitude: (c.latitude * 1000).rounded() / 1000,
                                      longitude: (c.longitude * 1000).rounded() / 1000)
    }

    // MARK: - Analytics user properties

    /// Cheap (counts only, no network) — run on every foreground so Firebase
    /// can slice events by these. Never names, emails or locations.
    func refreshAnalyticsUserProperties() {
        guard let context = container?.mainContext else { return }
        let dogs = (try? context.fetchCount(FetchDescriptor<CaughtDog>())) ?? 0
        let wards = (try? context.fetchCount(FetchDescriptor<CaughtDog>(predicate: #Predicate { $0.isWard }))) ?? 0
        EventTracker.shared.setUserProperties([
            "auth_provider": auth?.providerName,
            "guardian_unlocked": (entitlements?.isUnlocked ?? false) ? "yes" : "no",
            "dog_count_bucket": Self.bucket(dogs),
            "ward_count_bucket": Self.bucket(wards),
            "location_permission": CLLocationManager().authorizationStatus.label,
        ])
    }

    /// Buckets keep the property's set of values small and readable.
    private static func bucket(_ n: Int) -> String {
        switch n {
        case 0: "0"
        case 1...2: "1-2"
        case 3...5: "3-5"
        case 6...10: "6-10"
        case 11...25: "11-25"
        default: "26+"
        }
    }

    // MARK: - Push

    private func push<Row: SyncRow>(_ rows: [Row], table: String, client: SupabaseClient,
                                    hashes: inout [String: String]) async throws {
        let changed = rows.filter { hashes[key(table, $0.id)] != $0.contentHash }
        guard !changed.isEmpty else { return }
        for chunk in changed.chunked(into: 200) {
            try await client.from(table)
                .upsert(chunk, onConflict: Self.rowKey, returning: .minimal).execute()
            for row in chunk { hashes[key(table, row.id)] = row.contentHash }
        }
    }

    /// The file goes up before its row, so a row never points at a missing
    /// file. Files are immutable once attached; `file/<id>` in the hashes
    /// marks one already in Storage. When the device gains an iCloud account
    /// the row's path is cleared and the server copy of the file removed.
    private func pushAttachments(_ rows: [AttachmentRow], client: SupabaseClient, userID: UUID,
                                 hashes: inout [String: String]) async throws {
        let table = "medical_attachments"
        let bucket = client.storage.from(SupabaseConfig.medicalBucket)
        for row in rows where hashes[key(table, row.id)] != row.contentHash {
            let fileKey = key("file", row.id)
            if let path = row.storagePath, hashes[fileKey] == nil, let data = row.fileData {
                try await bucket.upload(path, data: data,
                                        options: FileOptions(contentType: row.isPDF ? "application/pdf" : "image/jpeg", upsert: true))
                hashes[fileKey] = path
            } else if row.storagePath == nil, let uploaded = hashes[fileKey] {
                _ = try? await bucket.remove(paths: [uploaded])
                hashes.removeValue(forKey: fileKey)
            }
            try await client.from(table)
                .upsert(row, onConflict: Self.rowKey, returning: .minimal).execute()
            hashes[key(table, row.id)] = row.contentHash
        }
    }

    /// Signed in to iCloud ⇒ CloudKit already holds the medical files.
    /// (Whether that iCloud is FULL can't be detected, so a full account
    /// counts as having iCloud.) Unknown ⇒ upload, the safe side.
    private static func hasICloudAccount() async -> Bool {
        let status = try? await CKContainer(identifier: "iCloud.com.DoggoCollector").accountStatus()
        return status == .available
    }

    private func deleteMissing(table: String, liveKeys: Set<String>, client: SupabaseClient,
                               userID: UUID, hashes: inout [String: String]) async throws {
        let prefix = "\(table)/"
        let gone = hashes.keys.filter { $0.hasPrefix(prefix) && !liveKeys.contains($0) }
        guard !gone.isEmpty else { return }
        let ids = gone.map { String($0.dropFirst(prefix.count)) }
        for chunk in ids.chunked(into: 200) {
            try await client.from(table).delete()
                .eq("user_id", value: userID).in("id", values: chunk).execute()
            if table == "medical_attachments" {
                // Storage paths are derived from the id, extension unknown
                // here — remove both candidates; a missing path is a no-op.
                let folder = userID.uuidString.lowercased()
                let paths = chunk.flatMap { ["\(folder)/\($0).pdf", "\(folder)/\($0).jpg"] }
                _ = try? await client.storage.from(SupabaseConfig.medicalBucket).remove(paths: paths)
            }
        }
        for key in gone {
            hashes.removeValue(forKey: key)
            if table == "medical_attachments" {
                hashes.removeValue(forKey: "file/" + key.dropFirst(prefix.count))
            }
        }
    }

    // MARK: - Hash bookkeeping

    private func key(_ table: String, _ id: UUID) -> String { "\(table)/\(id.uuidString.lowercased())" }
    private func hashesKey(for userID: UUID) -> String { "supabase.sync.hashes.\(userID.uuidString)" }
    private func lastSyncKey(for userID: UUID) -> String { "supabase.sync.last.\(userID.uuidString)" }

    private func loadHashes(for userID: UUID) -> [String: String] {
        let stored = UserDefaults.standard.dictionary(forKey: hashesKey(for: userID)) as? [String: String] ?? [:]
        // Tables no longer backed up (decision #51) — their rows are gone
        // server-side, so forget them rather than try to delete them.
        return stored.filter { !$0.key.hasPrefix("dog_photos/") && !$0.key.hasPrefix("posters/") }
    }

    private func saveHashes(_ hashes: [String: String], for userID: UUID) {
        UserDefaults.standard.set(hashes, forKey: hashesKey(for: userID))
    }

    /// Before deleting files. If the deletion stops halfway, the next backup
    /// sends everything again instead of trusting files that may be gone.
    private func forgetUploadedFiles(for userID: UUID) {
        saveHashes(loadHashes(for: userID).filter { !$0.key.hasPrefix("file/") }, for: userID)
        UserDefaults.standard.removeObject(forKey: lastSyncKey(for: userID))
    }
}

// MARK: - Snapshot of the local store

private struct Snapshot {
    var dogs: [DogRow] = []
    var careEntries: [CareEntryRow] = []
    var schedules: [ScheduleRow] = []
    var records: [RecordRow] = []
    var attachments: [AttachmentRow] = []

    @MainActor
    init(context: ModelContext, userID: UUID, uploadFiles: Bool) throws {
        let dogModels = try context.fetch(FetchDescriptor<CaughtDog>())
        let dogIDs = Set(dogModels.map(\.id))
        dogs = dogModels.map { DogRow($0, userID: userID) }

        // Children are only uploaded while their dog exists locally — an
        // orphan (dog deleted, child not yet cascaded) would fail its FK.
        careEntries = try context.fetch(FetchDescriptor<CareEntry>()).compactMap { entry in
            guard let dogID = entry.dog?.id, dogIDs.contains(dogID) else { return nil }
            return CareEntryRow(entry, dogID: dogID, userID: userID)
        }
        schedules = try context.fetch(FetchDescriptor<MedicationSchedule>()).compactMap { schedule in
            guard let dogID = schedule.dog?.id, dogIDs.contains(dogID) else { return nil }
            return ScheduleRow(schedule, dogID: dogID, userID: userID)
        }
        let recordModels = try context.fetch(FetchDescriptor<MedicalRecord>())
        records = recordModels.compactMap { record in
            guard let dogID = record.dog?.id, dogIDs.contains(dogID) else { return nil }
            return RecordRow(record, dogID: dogID, userID: userID)
        }
        let recordIDs = Set(records.map(\.id))
        attachments = try context.fetch(FetchDescriptor<MedicalAttachment>()).compactMap { attachment in
            guard let recordID = attachment.record?.id, recordIDs.contains(recordID) else { return nil }
            return AttachmentRow(attachment, recordID: recordID, userID: userID, uploadFile: uploadFiles)
        }
    }

    var allKeys: Set<String> {
        func keys<R: SyncRow>(_ table: String, _ rows: [R]) -> [String] {
            rows.map { "\(table)/\($0.id.uuidString.lowercased())" }
        }
        return Set(keys("dogs", dogs) + keys("care_entries", careEntries)
                   + keys("medication_schedules", schedules) + keys("medical_records", records)
                   + keys("medical_attachments", attachments))
    }
}

// MARK: - Rows (snake_case columns; see supabase/schema.sql)

nonisolated private protocol SyncRow: Encodable, Sendable {
    var id: UUID { get }
}

nonisolated private extension SyncRow {
    /// Stable content hash of exactly what would be uploaded.
    var contentHash: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        encoder.userInfo[.forContentHash] = true
        let data = (try? encoder.encode(self)) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

nonisolated private struct DogRow: SyncRow {
    let id: UUID
    let userID: UUID
    let name: String
    let breedLabel: String
    let traits: [String]
    let caughtAt: Date
    let locationLabel: String
    let latitude: Double
    let longitude: Double
    let serialNumber: Int
    let isFavorite: Bool
    let isWard: Bool
    let pledgedAt: Date?
    let wardStatus: String
    let sterilization: String
    let dietaryProfile: String?
    let behavioralQuirks: String?
    let sex: String?
    let shelterPassIssuedAt: Date?
    let clinicName: String?
    let clinicPhone: String?
    let clinicAddress: String?
    let clinicDistance: Double?
    let clinicLatitude: Double?
    let clinicLongitude: Double?
    let classifiedBreedRaw: String?
    let breedConfidence: Double?
    let breedUserEdited: Bool
    let receivedViaHandover: Bool
    let handoverOfferURL: String?

    @MainActor
    init(_ dog: CaughtDog, userID: UUID) {
        id = dog.id
        self.userID = userID
        name = dog.name
        breedLabel = dog.breedLabel
        traits = dog.traits
        caughtAt = dog.caughtAt
        locationLabel = dog.locationLabel
        latitude = dog.latitude
        longitude = dog.longitude
        serialNumber = dog.serialNumber
        isFavorite = dog.isFavorite
        isWard = dog.isWard
        pledgedAt = dog.pledgedAt
        wardStatus = dog.wardStatusRaw
        sterilization = dog.sterilizationRaw
        dietaryProfile = dog.dietaryProfile
        behavioralQuirks = dog.behavioralQuirks
        sex = dog.sex
        shelterPassIssuedAt = dog.shelterPassIssuedAt
        clinicName = dog.assignedClinicName
        clinicPhone = dog.assignedClinicPhone
        clinicAddress = dog.assignedClinicAddress
        clinicDistance = dog.assignedClinicDistanceMeters
        clinicLatitude = dog.assignedClinicLatitude
        clinicLongitude = dog.assignedClinicLongitude
        classifiedBreedRaw = dog.classifiedBreedRaw
        breedConfidence = dog.breedConfidence
        breedUserEdited = dog.breedUserEdited
        receivedViaHandover = dog.receivedViaHandover
        handoverOfferURL = dog.handoverOfferURLString
    }

    enum CodingKeys: String, CodingKey {
        case id, name, traits, latitude, longitude, sex, sterilization
        case userID = "user_id"
        case breedLabel = "breed_label"
        case caughtAt = "caught_at"
        case locationLabel = "location_label"
        case serialNumber = "serial_number"
        case isFavorite = "is_favorite"
        case isWard = "is_ward"
        case pledgedAt = "pledged_at"
        case wardStatus = "ward_status"
        case dietaryProfile = "dietary_profile"
        case behavioralQuirks = "behavioral_quirks"
        case shelterPassIssuedAt = "shelter_pass_issued_at"
        case clinicName = "assigned_clinic_name"
        case clinicPhone = "assigned_clinic_phone"
        case clinicAddress = "assigned_clinic_address"
        case clinicDistance = "assigned_clinic_distance_m"
        case clinicLatitude = "assigned_clinic_latitude"
        case clinicLongitude = "assigned_clinic_longitude"
        case classifiedBreedRaw = "classified_breed_raw"
        case breedConfidence = "breed_confidence"
        case breedUserEdited = "breed_user_edited"
        case receivedViaHandover = "received_via_handover"
        case handoverOfferURL = "handover_offer_url"
    }

    // Explicit so nil optionals encode as JSON null — an edit that clears a
    // field (e.g. removing a clinic) must clear it on the server too, not
    // be skipped by the default encodeIfPresent.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(userID, forKey: .userID)
        try c.encode(name, forKey: .name); try c.encode(breedLabel, forKey: .breedLabel)
        try c.encode(traits, forKey: .traits); try c.encode(caughtAt, forKey: .caughtAt)
        try c.encode(locationLabel, forKey: .locationLabel)
        try c.encode(latitude, forKey: .latitude); try c.encode(longitude, forKey: .longitude)
        try c.encode(serialNumber, forKey: .serialNumber); try c.encode(isFavorite, forKey: .isFavorite)
        try c.encode(isWard, forKey: .isWard); try c.encode(pledgedAt, forKey: .pledgedAt)
        try c.encode(wardStatus, forKey: .wardStatus); try c.encode(sterilization, forKey: .sterilization)
        try c.encode(dietaryProfile, forKey: .dietaryProfile)
        try c.encode(behavioralQuirks, forKey: .behavioralQuirks)
        try c.encode(sex, forKey: .sex); try c.encode(shelterPassIssuedAt, forKey: .shelterPassIssuedAt)
        try c.encode(clinicName, forKey: .clinicName); try c.encode(clinicPhone, forKey: .clinicPhone)
        try c.encode(clinicAddress, forKey: .clinicAddress); try c.encode(clinicDistance, forKey: .clinicDistance)
        try c.encode(clinicLatitude, forKey: .clinicLatitude); try c.encode(clinicLongitude, forKey: .clinicLongitude)
        try c.encode(classifiedBreedRaw, forKey: .classifiedBreedRaw)
        try c.encode(breedConfidence, forKey: .breedConfidence)
        try c.encode(breedUserEdited, forKey: .breedUserEdited)
        try c.encode(receivedViaHandover, forKey: .receivedViaHandover)
        try c.encode(handoverOfferURL, forKey: .handoverOfferURL)
    }
}

nonisolated private struct CareEntryRow: SyncRow {
    let id: UUID
    let userID: UUID
    let dogID: UUID
    let type: String
    let note: String
    let timestamp: Date
    let scheduleID: UUID?

    @MainActor
    init(_ entry: CareEntry, dogID: UUID, userID: UUID) {
        id = entry.id
        self.userID = userID
        self.dogID = dogID
        type = entry.typeRaw
        note = entry.note
        timestamp = entry.timestamp
        scheduleID = entry.scheduleId
    }

    enum CodingKeys: String, CodingKey {
        case id, type, note, timestamp
        case userID = "user_id", dogID = "dog_id", scheduleID = "schedule_id"
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(userID, forKey: .userID)
        try c.encode(dogID, forKey: .dogID); try c.encode(type, forKey: .type)
        try c.encode(note, forKey: .note); try c.encode(timestamp, forKey: .timestamp)
        try c.encode(scheduleID, forKey: .scheduleID)
    }
}

nonisolated private struct ScheduleRow: SyncRow {
    let id: UUID
    let userID: UUID
    let dogID: UUID
    let drugName: String
    let dosage: String
    let frequencyHours: Int
    let startDate: Date
    let endDate: Date?
    let notes: String?

    @MainActor
    init(_ schedule: MedicationSchedule, dogID: UUID, userID: UUID) {
        id = schedule.id
        self.userID = userID
        self.dogID = dogID
        drugName = schedule.drugName
        dosage = schedule.dosage
        frequencyHours = schedule.frequencyHours
        startDate = schedule.startDate
        endDate = schedule.endDate
        notes = schedule.notes
    }

    enum CodingKeys: String, CodingKey {
        case id, dosage, notes
        case userID = "user_id", dogID = "dog_id", drugName = "drug_name"
        case frequencyHours = "frequency_hours", startDate = "start_date", endDate = "end_date"
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(userID, forKey: .userID)
        try c.encode(dogID, forKey: .dogID); try c.encode(drugName, forKey: .drugName)
        try c.encode(dosage, forKey: .dosage); try c.encode(frequencyHours, forKey: .frequencyHours)
        try c.encode(startDate, forKey: .startDate); try c.encode(endDate, forKey: .endDate)
        try c.encode(notes, forKey: .notes)
    }
}

nonisolated private struct RecordRow: SyncRow {
    let id: UUID
    let userID: UUID
    let dogID: UUID
    let recordType: String
    let date: Date
    let notes: String?
    let linkedCareEntryID: UUID?

    @MainActor
    init(_ record: MedicalRecord, dogID: UUID, userID: UUID) {
        id = record.id
        self.userID = userID
        self.dogID = dogID
        recordType = record.recordType
        date = record.date
        notes = record.notes
        linkedCareEntryID = record.linkedCareEntryId
    }

    enum CodingKeys: String, CodingKey {
        case id, date, notes
        case userID = "user_id", dogID = "dog_id", recordType = "record_type"
        case linkedCareEntryID = "linked_care_entry_id"
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(userID, forKey: .userID)
        try c.encode(dogID, forKey: .dogID); try c.encode(recordType, forKey: .recordType)
        try c.encode(date, forKey: .date); try c.encode(notes, forKey: .notes)
        try c.encode(linkedCareEntryID, forKey: .linkedCareEntryID)
    }
}

nonisolated private struct AttachmentRow: SyncRow {
    let id: UUID
    let userID: UUID
    let recordID: UUID
    let filename: String
    let isPDF: Bool
    let sortIndex: Int
    /// nil when the file stays in iCloud only (see `hasICloudAccount`).
    let storagePath: String?
    /// Carried for the upload only — never encoded into the row.
    let fileData: Data?

    @MainActor
    init(_ attachment: MedicalAttachment, recordID: UUID, userID: UUID, uploadFile: Bool) {
        id = attachment.id
        self.userID = userID
        self.recordID = recordID
        filename = attachment.filename
        isPDF = attachment.isPDF
        sortIndex = attachment.sortIndex
        storagePath = uploadFile
            ? "\(userID.uuidString.lowercased())/\(attachment.id.uuidString.lowercased()).\(attachment.isPDF ? "pdf" : "jpg")"
            : nil
        fileData = uploadFile && !attachment.data.isEmpty ? attachment.data : nil
    }

    enum CodingKeys: String, CodingKey {
        case id, filename
        case userID = "user_id", recordID = "record_id", isPDF = "is_pdf"
        case sortIndex = "sort_index", storagePath = "storage_path"
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(userID, forKey: .userID)
        try c.encode(recordID, forKey: .recordID); try c.encode(filename, forKey: .filename)
        try c.encode(isPDF, forKey: .isPDF); try c.encode(sortIndex, forKey: .sortIndex)
        try c.encode(storagePath, forKey: .storagePath)
    }
}

nonisolated private struct ProfileDetailsRow: SyncRow {
    let id: UUID
    let username: String?
    let email: String?
    let authProvider: String?
    let appVersion: String
    let appBuild: String
    let osVersion: String
    let deviceModel: String
    let locale: String
    let timezone: String
    let lastLatitude: Double?
    let lastLongitude: Double?
    let locationPermission: String
    let notifications: String
    let neighborhoodShare: Bool
    let saveToPhotos: Bool
    let livePhotos: Bool
    let guardianUnlocked: Bool
    let dogCount: Int
    let wardCount: Int
    let photoCount: Int
    /// Excluded from the content hash (see `encode(to:)`).
    let lastSeenAt: Date

    enum CodingKeys: String, CodingKey {
        case id, username, email, locale, timezone, notifications
        case authProvider = "auth_provider", appVersion = "app_version", appBuild = "app_build"
        case osVersion = "os_version", deviceModel = "device_model"
        case lastLatitude = "last_latitude", lastLongitude = "last_longitude"
        case locationPermission = "location_permission", neighborhoodShare = "neighborhood_share"
        case saveToPhotos = "save_to_photos", livePhotos = "live_photos"
        case guardianUnlocked = "guardian_unlocked", dogCount = "dog_count"
        case wardCount = "ward_count", photoCount = "photo_count", lastSeenAt = "last_seen_at"
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        // Only when known: never blank out a username chosen on another device.
        try c.encodeIfPresent(username, forKey: .username)
        try c.encode(email, forKey: .email); try c.encode(authProvider, forKey: .authProvider)
        try c.encode(appVersion, forKey: .appVersion); try c.encode(appBuild, forKey: .appBuild)
        try c.encode(osVersion, forKey: .osVersion); try c.encode(deviceModel, forKey: .deviceModel)
        try c.encode(locale, forKey: .locale); try c.encode(timezone, forKey: .timezone)
        // Keep the last known spot when location is unavailable this time.
        try c.encodeIfPresent(lastLatitude, forKey: .lastLatitude)
        try c.encodeIfPresent(lastLongitude, forKey: .lastLongitude)
        try c.encode(locationPermission, forKey: .locationPermission)
        try c.encode(notifications, forKey: .notifications)
        try c.encode(neighborhoodShare, forKey: .neighborhoodShare)
        try c.encode(saveToPhotos, forKey: .saveToPhotos); try c.encode(livePhotos, forKey: .livePhotos)
        try c.encode(guardianUnlocked, forKey: .guardianUnlocked)
        try c.encode(dogCount, forKey: .dogCount); try c.encode(wardCount, forKey: .wardCount)
        try c.encode(photoCount, forKey: .photoCount)
        // Left out of the content hash, or every sync would look like a change.
        if encoder.userInfo[.forContentHash] as? Bool != true {
            try c.encode(lastSeenAt, forKey: .lastSeenAt)
        }
    }
}

nonisolated private extension CodingUserInfoKey {
    static let forContentHash = CodingUserInfoKey(rawValue: "forContentHash")!
}

private extension Array {
    func chunked(into size: Int) -> [[Element]] {
        stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) }
    }
}

extension CLAuthorizationStatus {
    var isAuthorized: Bool { self == .authorizedWhenInUse || self == .authorizedAlways }

    var label: String {
        switch self {
        case .authorizedAlways: "always"
        case .authorizedWhenInUse: "when_in_use"
        case .denied: "denied"
        case .restricted: "restricted"
        case .notDetermined: "not_determined"
        @unknown default: "unknown"
        }
    }
}

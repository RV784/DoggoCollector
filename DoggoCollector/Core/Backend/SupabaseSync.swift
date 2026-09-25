//
//  SupabaseSync.swift
//  DoggoCollector
//
//  One-way backup of the signed-in user's pack to Supabase: every record
//  EXCEPT dog pictures and Live Photo movies (those stay on-device, in the
//  user's iCloud via CloudKit, and in their Photos library). Medical-record
//  attachments do upload, to the private `medical-records` bucket.
//
//  Local-first, same as the rest of the app: SwiftData stays the source of
//  truth and this never blocks the UI. A sync walks the store, encodes each
//  row, and compares a content hash with the last one it successfully
//  uploaded — only changed rows go out, and rows that vanished locally are
//  deleted remotely. Hashes are kept per account, so signing in with a
//  different account uploads everything fresh for that account.
//
//  Triggers: any ModelContext save (debounced), app foreground/background,
//  and signing in. Every trigger is cheap when nothing changed.
//
//  Deliberately NOT here yet: restoring FROM Supabase onto a new device.
//  CloudKit already restores the pack for anyone with iCloud space; pulling
//  the same records from a second source at the same time would create
//  duplicates (SwiftData+CloudKit doesn't dedupe by our `id`). A restore
//  path for iCloud-less users is the follow-up this makes possible.
//

import CryptoKit
import Foundation
import SwiftData
import Supabase

@MainActor
@Observable
final class SupabaseSync {
    static let shared = SupabaseSync()

    private(set) var isSyncing = false
    private(set) var lastSyncedAt: Date?
    private(set) var lastError: String?

    private var container: ModelContainer?
    private weak var auth: AccountAuthProvider?
    private var pending: Task<Void, Never>?
    private var saveObserver: NSObjectProtocol?
    private var needsAnotherPass = false

    private init() {}

    /// Wires up the save observer. Safe to call more than once.
    func start(container: ModelContainer, auth: AccountAuthProvider) {
        self.container = container
        self.auth = auth
        guard saveObserver == nil else { return }
        saveObserver = NotificationCenter.default.addObserver(
            forName: ModelContext.didSave, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.schedule() }
        }
    }

    /// Debounced: a burst of saves (a catch writes the dog, then its photo,
    /// then the location and movie patches) becomes one upload.
    func schedule(after delay: Duration = .seconds(2)) {
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.syncNow()
        }
    }

    func syncNow() async {
        guard let client = SupabaseService.client,
              let context = container?.mainContext,
              let userID = auth?.userID else { return }
        if isSyncing {
            needsAnotherPass = true
            return
        }
        isSyncing = true
        defer {
            isSyncing = false
            if needsAnotherPass {
                needsAnotherPass = false
                schedule(after: .milliseconds(300))
            }
        }

        var hashes = loadHashes(for: userID)
        do {
            let snapshot = try Snapshot(context: context, userID: userID)
            // Parents before children: foreign keys need the dog row first.
            try await push(snapshot.dogs, table: "dogs", client: client, hashes: &hashes)
            try await push(snapshot.photos, table: "dog_photos", client: client, hashes: &hashes)
            try await push(snapshot.careEntries, table: "care_entries", client: client, hashes: &hashes)
            try await push(snapshot.schedules, table: "medication_schedules", client: client, hashes: &hashes)
            try await push(snapshot.records, table: "medical_records", client: client, hashes: &hashes)
            try await pushAttachments(snapshot.attachments, client: client, userID: userID, hashes: &hashes)
            try await push(snapshot.posters, table: "posters", client: client, hashes: &hashes)

            // Children before parents for deletes (cascade covers most of it,
            // but an orphaned child — its dog still alive — needs its own).
            let liveKeys = snapshot.allKeys
            for table in ["posters", "medical_attachments", "medical_records",
                          "medication_schedules", "care_entries", "dog_photos", "dogs"] {
                try await deleteMissing(table: table, liveKeys: liveKeys, client: client,
                                        userID: userID, hashes: &hashes)
            }
            lastSyncedAt = .now
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
        saveHashes(hashes, for: userID)
    }

    /// Account deletion: removes everything this user ever uploaded.
    func deleteAllRemoteData() async {
        guard let client = SupabaseService.client, let userID = auth?.userID else { return }
        // Dogs cascade to every child table server-side.
        _ = try? await client.from("dogs").delete().eq("user_id", value: userID).execute()
        _ = try? await client.from("profiles").delete().eq("id", value: userID).execute()
        let folder = userID.uuidString.lowercased()
        if let files = try? await client.storage.from(SupabaseConfig.medicalBucket).list(path: folder) {
            let paths = files.map { "\(folder)/\($0.name)" }
            if !paths.isEmpty {
                _ = try? await client.storage.from(SupabaseConfig.medicalBucket).remove(paths: paths)
            }
        }
        UserDefaults.standard.removeObject(forKey: hashesKey(for: userID))
    }

    // MARK: - Push

    private func push<Row: SyncRow>(_ rows: [Row], table: String, client: SupabaseClient,
                                    hashes: inout [String: String]) async throws {
        let changed = rows.filter { hashes[key(table, $0.id)] != $0.contentHash }
        guard !changed.isEmpty else { return }
        for chunk in changed.chunked(into: 200) {
            try await client.from(table).upsert(chunk, returning: .minimal).execute()
            for row in chunk { hashes[key(table, row.id)] = row.contentHash }
        }
    }

    /// The file goes up before its row, so a row never points at a missing
    /// file. Files are immutable once attached, so a re-upload only happens
    /// for a brand-new attachment (its row hash was never recorded).
    private func pushAttachments(_ rows: [AttachmentRow], client: SupabaseClient, userID: UUID,
                                 hashes: inout [String: String]) async throws {
        let table = "medical_attachments"
        for row in rows where hashes[key(table, row.id)] != row.contentHash {
            if hashes[key(table, row.id)] == nil, let data = row.fileData {
                try await client.storage.from(SupabaseConfig.medicalBucket).upload(
                    row.storagePath,
                    data: data,
                    options: FileOptions(contentType: row.isPDF ? "application/pdf" : "image/jpeg", upsert: true)
                )
            }
            try await client.from(table).upsert(row, returning: .minimal).execute()
            hashes[key(table, row.id)] = row.contentHash
        }
    }

    private func deleteMissing(table: String, liveKeys: Set<String>, client: SupabaseClient,
                               userID: UUID, hashes: inout [String: String]) async throws {
        let prefix = "\(table)/"
        let gone = hashes.keys.filter { $0.hasPrefix(prefix) && !liveKeys.contains($0) }
        guard !gone.isEmpty else { return }
        let ids = gone.map { String($0.dropFirst(prefix.count)) }
        for chunk in ids.chunked(into: 200) {
            try await client.from(table).delete().in("id", values: chunk).execute()
            if table == "medical_attachments" {
                // Storage paths are derived from the id, extension unknown
                // here — remove both candidates; a missing path is a no-op.
                let folder = userID.uuidString.lowercased()
                let paths = chunk.flatMap { ["\(folder)/\($0).pdf", "\(folder)/\($0).jpg"] }
                _ = try? await client.storage.from(SupabaseConfig.medicalBucket).remove(paths: paths)
            }
        }
        for key in gone { hashes.removeValue(forKey: key) }
    }

    // MARK: - Hash bookkeeping

    private func key(_ table: String, _ id: UUID) -> String { "\(table)/\(id.uuidString.lowercased())" }
    private func hashesKey(for userID: UUID) -> String { "supabase.sync.hashes.\(userID.uuidString)" }

    private func loadHashes(for userID: UUID) -> [String: String] {
        UserDefaults.standard.dictionary(forKey: hashesKey(for: userID)) as? [String: String] ?? [:]
    }

    private func saveHashes(_ hashes: [String: String], for userID: UUID) {
        UserDefaults.standard.set(hashes, forKey: hashesKey(for: userID))
    }
}

// MARK: - Snapshot of the local store

private struct Snapshot {
    var dogs: [DogRow] = []
    var photos: [PhotoRow] = []
    var careEntries: [CareEntryRow] = []
    var schedules: [ScheduleRow] = []
    var records: [RecordRow] = []
    var attachments: [AttachmentRow] = []
    var posters: [PosterRow] = []

    @MainActor
    init(context: ModelContext, userID: UUID) throws {
        let dogModels = try context.fetch(FetchDescriptor<CaughtDog>())
        let dogIDs = Set(dogModels.map(\.id))
        dogs = dogModels.map { DogRow($0, userID: userID) }

        // Children are only uploaded while their dog exists locally — an
        // orphan (dog deleted, child not yet cascaded) would fail its FK.
        photos = try context.fetch(FetchDescriptor<DogPhoto>()).compactMap { photo in
            guard let dogID = photo.dog?.id, dogIDs.contains(dogID) else { return nil }
            return PhotoRow(photo, dogID: dogID, userID: userID)
        }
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
            return AttachmentRow(attachment, recordID: recordID, userID: userID)
        }
        posters = try context.fetch(FetchDescriptor<Poster>()).compactMap { poster in
            guard let dogID = poster.dog?.id, dogIDs.contains(dogID) else { return nil }
            return PosterRow(poster, dogID: dogID, userID: userID)
        }
    }

    var allKeys: Set<String> {
        func keys<R: SyncRow>(_ table: String, _ rows: [R]) -> [String] {
            rows.map { "\(table)/\($0.id.uuidString.lowercased())" }
        }
        return Set(keys("dogs", dogs) + keys("dog_photos", photos) + keys("care_entries", careEntries)
                   + keys("medication_schedules", schedules) + keys("medical_records", records)
                   + keys("medical_attachments", attachments) + keys("posters", posters))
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

nonisolated private struct PhotoRow: SyncRow {
    let id: UUID
    let userID: UUID
    let dogID: UUID
    let dateTaken: Date
    let caption: String?
    let isCover: Bool
    let sortIndex: Int
    let hasLivePhoto: Bool

    @MainActor
    init(_ photo: DogPhoto, dogID: UUID, userID: UUID) {
        id = photo.id
        self.userID = userID
        self.dogID = dogID
        dateTaken = photo.dateTaken
        caption = photo.caption
        isCover = photo.isCover
        sortIndex = photo.sortIndex
        hasLivePhoto = photo.livePhotoMovieData != nil
    }

    enum CodingKeys: String, CodingKey {
        case id, caption
        case userID = "user_id", dogID = "dog_id", dateTaken = "date_taken"
        case isCover = "is_cover", sortIndex = "sort_index", hasLivePhoto = "has_live_photo"
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(userID, forKey: .userID)
        try c.encode(dogID, forKey: .dogID); try c.encode(dateTaken, forKey: .dateTaken)
        try c.encode(caption, forKey: .caption); try c.encode(isCover, forKey: .isCover)
        try c.encode(sortIndex, forKey: .sortIndex); try c.encode(hasLivePhoto, forKey: .hasLivePhoto)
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
    let storagePath: String
    /// Carried for the upload only — never encoded into the row.
    let fileData: Data?

    @MainActor
    init(_ attachment: MedicalAttachment, recordID: UUID, userID: UUID) {
        id = attachment.id
        self.userID = userID
        self.recordID = recordID
        filename = attachment.filename
        isPDF = attachment.isPDF
        sortIndex = attachment.sortIndex
        storagePath = "\(userID.uuidString.lowercased())/\(attachment.id.uuidString.lowercased()).\(attachment.isPDF ? "pdf" : "jpg")"
        fileData = attachment.data.isEmpty ? nil : attachment.data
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

nonisolated private struct PosterRow: SyncRow {
    let id: UUID
    let userID: UUID
    let dogID: UUID
    let createdAt: Date
    let purpose: String
    let accentIndex: Int
    let layout: String
    let heroPhotoID: UUID?
    let numberVisible: Bool
    let chips: AnyJSON?
    let content: AnyJSON?

    @MainActor
    init(_ poster: Poster, dogID: UUID, userID: UUID) {
        id = poster.id
        self.userID = userID
        self.dogID = dogID
        createdAt = poster.createdAt
        purpose = poster.purposeRaw
        accentIndex = poster.accentIndex
        layout = poster.layoutRaw
        heroPhotoID = poster.heroPhotoID
        numberVisible = poster.numberVisible
        // Stored locally as encoded JSON blobs; uploaded as real jsonb.
        chips = poster.chipsData.flatMap { try? JSONDecoder().decode(AnyJSON.self, from: $0) }
        content = poster.contentData.flatMap { try? JSONDecoder().decode(AnyJSON.self, from: $0) }
    }

    enum CodingKeys: String, CodingKey {
        case id, purpose, layout, chips, content
        case userID = "user_id", dogID = "dog_id", createdAt = "created_at"
        case accentIndex = "accent_index", heroPhotoID = "hero_photo_id", numberVisible = "number_visible"
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(userID, forKey: .userID)
        try c.encode(dogID, forKey: .dogID); try c.encode(createdAt, forKey: .createdAt)
        try c.encode(purpose, forKey: .purpose); try c.encode(accentIndex, forKey: .accentIndex)
        try c.encode(layout, forKey: .layout); try c.encode(heroPhotoID, forKey: .heroPhotoID)
        try c.encode(numberVisible, forKey: .numberVisible)
        try c.encode(chips, forKey: .chips); try c.encode(content, forKey: .content)
    }
}

private extension Array {
    func chunked(into size: Int) -> [[Element]] {
        stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) }
    }
}

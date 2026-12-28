//
//  TrainingShare.swift
//  DoggoCollector
//
//  Lets people choose to share their dogs' photos and descriptions, so we can
//  train our own model to describe dogs. Off until they say yes; the app works
//  the same either way.
//
//  What goes out, only after a yes: up to 4 photos per dog, cropped to the dog
//  and stripped of metadata (TrainingPhoto), the owner's own words cleaned of
//  names, numbers and places (TrainingText), and, kept apart from those, what
//  the phone guessed. Never a name, a phone number or a location.
//
//  When: with SupabaseSync's weekly backup, never on every change. Each photo
//  goes once. A photo or dog deleted in the app is deleted on the server at
//  the next run.
//
//  Turning it off deletes everything this person shared, right away; if the
//  phone is offline, at the next chance. The yes itself also lives on the
//  server (training_consent), which refuses uploads without it, so turning it
//  off on one phone stops the person's other phones too.
//

import CryptoKit
import Foundation
import Supabase
import SwiftData
import UIKit

@MainActor
@Observable
final class TrainingShare {
    static let shared = TrainingShare()

    static let bucket = "training-photos"
    /// Stored with the answer, to know which question a yes was given to.
    static let wordingVersion = 1
    static let photosPerDog = 4

    private static let interval: TimeInterval = 7 * 24 * 3600
    private static let retryAfter: TimeInterval = 24 * 3600
    /// One run stays small on mobile data (about 6 MB); the rest goes with the
    /// next weekly runs.
    private static let photosPerRun = 40

    /// Nothing is asked or offered until the privacy policy that covers this
    /// is published. `-offerTrainingShare` (a launch argument, so never in a
    /// store build) shows it for testing.
    static var isAvailable: Bool {
        AppConfig.privacyPolicyURL != nil || ProcessInfo.processInfo.arguments.contains("-offerTrainingShare")
    }

    /// What this phone knows about one account's choice.
    private struct State: Codable {
        var asked = false
        var isOn = false
        /// The answer hasn't reached the server yet.
        var answerPending = false
        /// Turned off, but not everything is deleted from the server yet.
        var deletionPending = false
        var lastRun: Date?
        var lastAttempt: Date?
        /// By dog id.
        var sent: [String: SentDog] = [:]
        /// Photos with no dog in them (or a person's face): never tried again.
        var unusable: Set<String> = []
    }

    private struct SentDog: Codable {
        var photos: [SentPhoto] = []
        var rowHash = ""
    }

    private struct SentPhoto: Codable {
        let id: String
        let width: Int
        let height: Int
    }

    private var state = State()
    private var userID: UUID?
    private var container: ModelContainer?
    /// Runs one after another, so a deletion never overlaps an upload.
    private var work: Task<Void, Never>?

    var isOn: Bool { state.isOn }
    var isDeletionPending: Bool { state.deletionPending }
    /// The question is still open for the signed-in account.
    var shouldAsk: Bool { Self.isAvailable && userID != nil && !state.asked }

    private init() {}

    func start(container: ModelContainer) { self.container = container }

    func accountChanged(to id: UUID?) {
        guard id != userID else { return }
        userID = id
        state = id.flatMap { UserDefaults.standard.data(forKey: Self.stateKey($0)) }
            .flatMap { try? JSONDecoder().decode(State.self, from: $0) } ?? State()
    }

    // MARK: - The answer

    /// The same person may have answered on another phone, or before a
    /// reinstall: then that answer counts and nobody is asked twice. False
    /// also when the server can't be reached; the question waits.
    func confirmShouldAsk() async -> Bool {
        guard shouldAsk, let client = SupabaseService.client,
              let server = try? await Self.serverState(client), shouldAsk else { return false }
        guard server != .unset else { return true }
        state.asked = true
        state.isOn = server != .off
        save()
        return false
    }

    /// Once shown it counts as asked. Leaving without an answer is a no.
    func questionShown() {
        state.asked = true
        save()
    }

    func answer(_ yes: Bool) {
        EventTracker.track("training_share_answered", ["accepted": .bool(yes)])
        state.asked = true
        state.isOn = yes
        state.answerPending = true
        save()
        enqueue { try await $0.finishPending(client: $1, userID: $2) }
    }

    func turnOff() async {
        EventTracker.track("setting_changed", ["setting": "training_share", "value": false])
        state.isOn = false
        state.answerPending = false
        state.deletionPending = true
        save()
        await enqueue { try await $0.finishPending(client: $1, userID: $2) }.value
    }

    // MARK: - Running

    /// With the weekly backup. Also finishes an answer or a deletion that
    /// couldn't reach the server, whatever the day.
    func runIfDue() async {
        if state.answerPending || state.deletionPending {
            await enqueue { try await $0.finishPending(client: $1, userID: $2) }.value
        }
        let now = Date.now
        guard now.timeIntervalSince(state.lastRun ?? .distantPast) > Self.interval,
              now.timeIntervalSince(state.lastAttempt ?? .distantPast) > Self.retryAfter else { return }
        await run()
    }

    func run() async {
        guard Self.isAvailable, state.isOn, UIApplication.shared.applicationState != .background else { return }
        await enqueue { share, client, userID in
            try await share.finishPending(client: client, userID: userID)
            guard share.state.isOn else { return }
            share.state.lastAttempt = .now
            share.save()
            try await share.sendNew(client: client, userID: userID)
            share.state.lastRun = .now
            share.save()
        }.value
    }

    /// Account deletion: the same as turning it off, whatever this phone
    /// thinks was shared (another one may have). Throws when the server still
    /// holds something: once the account is gone nobody could find it again.
    func deleteEverything(client: SupabaseClient, userID: UUID) async throws {
        guard Self.isAvailable || state.asked else { return }
        state.isOn = false
        state.answerPending = false
        state.deletionPending = true
        save()
        await work?.value
        try await finishPending(client: client, userID: userID)
        UserDefaults.standard.removeObject(forKey: Self.stateKey(userID))
        state = State()
    }

    /// Failures are quiet: whatever didn't happen is still marked as pending
    /// (or due) and is tried again later.
    @discardableResult
    private func enqueue(
        _ operation: @escaping @MainActor (TrainingShare, SupabaseClient, UUID) async throws -> Void
    ) -> Task<Void, Never> {
        let previous = work
        let account = userID
        let task = Task {
            await previous?.value
            guard let client = SupabaseService.client, let account, account == userID else { return }
            try? await operation(self, client, account)
        }
        work = task
        return task
    }

    // MARK: - Server

    private enum ServerState: String, Decodable { case unset, off, full, open }

    private struct Consent: Encodable, Sendable {
        let is_on: Bool
        let wording: Int
    }

    private static func serverState(_ client: SupabaseClient) async throws -> ServerState {
        try await client.rpc("training_share_state").execute().value
    }

    private func finishPending(client: SupabaseClient, userID: UUID) async throws {
        if state.deletionPending {
            // First the no, so nothing new can arrive from another phone.
            try await client.rpc("set_training_consent", params: Consent(is_on: false, wording: Self.wordingVersion)).execute()
            try await SupabaseService.deleteAllFiles(in: Self.bucket, of: userID, client: client)
            try await client.from("training_dogs").delete().eq("user_id", value: userID).execute()
            state.sent = [:]
            state.lastRun = nil
            state.lastAttempt = nil
            state.deletionPending = false
            save()
        }
        if state.answerPending {
            let answer = state.isOn
            try await client.rpc("set_training_consent", params: Consent(is_on: answer, wording: Self.wordingVersion)).execute()
            if state.isOn == answer { state.answerPending = false }
            save()
        }
    }

    // MARK: - Sending

    private func sendNew(client: SupabaseClient, userID: UUID) async throws {
        guard let context = container?.mainContext else { return }
        let server = try await Self.serverState(client)
        guard server == .open || server == .full else {
            // Turned off on another phone, which also deleted everything.
            state.isOn = false
            state.sent = [:]
            save()
            return
        }

        var room = server == .open ? Self.photosPerRun : 0
        let dogs = try context.fetch(FetchDescriptor<CaughtDog>(sortBy: [SortDescriptor(\.caughtAt)]))
            // A handed-over dog's photos are someone else's, who wasn't asked.
            .filter { !$0.receivedViaHandover && !DummyDogSeeder.isDummy($0) }
        try await deleteGone(dogs: dogs, client: client, userID: userID)

        let names = dogs.map(\.name) + [(try? context.fetch(FetchDescriptor<UserProfile>()))?.first?.username].compactMap { $0 }
        for dog in dogs where dog.modelContext != nil {
            let key = dog.id.uuidString.lowercased()
            var sent = state.sent[key] ?? SentDog()

            for photo in candidates(for: dog, alreadySent: sent.photos) {
                guard room > 0, sent.photos.count < Self.photosPerDog, state.isOn else { break }
                guard photo.modelContext != nil else { continue }
                let id = photo.id.uuidString.lowercased()
                let data = photo.imageData
                let prepared = await Task.detached(priority: .utility) { TrainingPhoto.prepare(data) }.value
                guard let prepared else {
                    state.unusable.insert(id)
                    save()
                    continue
                }
                guard state.isOn else { return }
                do {
                    try await client.storage.from(Self.bucket).upload(
                        Self.path(id, userID), data: prepared.jpeg, options: FileOptions(contentType: "image/jpeg", upsert: true))
                } catch let error as StorageError where error.statusCode == "403" {
                    // Filled up, or turned off elsewhere, since the check above.
                    room = 0
                    break
                }
                room -= 1
                sent.photos.append(SentPhoto(id: id, width: prepared.width, height: prepared.height))
                state.sent[key] = sent
                save()
            }

            guard !sent.photos.isEmpty, dog.modelContext != nil, state.isOn else { continue }
            let row = TrainingDogRow(dog: dog, photos: sent.photos.map { photo in
                let stored = dog.photos?.first { $0.id.uuidString.lowercased() == photo.id }?.appearanceData
                return .init(id: photo.id, path: Self.path(photo.id, userID), width: photo.width, height: photo.height,
                             guess: stored.flatMap { try? JSONDecoder().decode(PhotoAppearance.self, from: $0) })
            }, names: names, userID: userID)
            let hash = row.contentHash
            guard hash != sent.rowHash else { continue }
            try await client.from("training_dogs").upsert(row, onConflict: "user_id,dog_id", returning: .minimal).execute()
            sent.rowHash = hash
            state.sent[key] = sent
            save()
        }
    }

    /// The cover first, then gallery order. Nothing already sent is ever
    /// swapped for another photo.
    private func candidates(for dog: CaughtDog, alreadySent: [SentPhoto]) -> [DogPhoto] {
        guard alreadySent.count < Self.photosPerDog else { return [] }
        let done = Set(alreadySent.map(\.id)).union(state.unusable)
        let cover = dog.coverPhoto
        return ([cover].compactMap { $0 } + dog.sortedPhotos.filter { $0.id != cover?.id })
            .filter { !done.contains($0.id.uuidString.lowercased()) }
    }

    /// Photos and dogs deleted in the app since they were shared.
    private func deleteGone(dogs: [CaughtDog], client: SupabaseClient, userID: UUID) async throws {
        // iCloud can deliver the same dog twice, so ids aren't unique here.
        let photoIDs = Dictionary(dogs.map { dog in
            (dog.id.uuidString.lowercased(), Set((dog.photos ?? []).map { $0.id.uuidString.lowercased() }))
        }, uniquingKeysWith: { $0.union($1) })
        for (key, sent) in state.sent {
            let alive = photoIDs[key] ?? []
            let gone = sent.photos.filter { !alive.contains($0.id) }
            guard !gone.isEmpty || photoIDs[key] == nil else { continue }
            if !gone.isEmpty { try await client.storage.from(Self.bucket).remove(paths: gone.map { Self.path($0.id, userID) }) }
            let left = sent.photos.filter { alive.contains($0.id) }
            if left.isEmpty {
                try await client.from("training_dogs").delete()
                    .eq("user_id", value: userID).eq("dog_id", value: key).execute()
                state.sent[key] = nil
            } else {
                // The changed photo list changes the row's hash, so it's
                // re-sent below.
                state.sent[key] = SentDog(photos: left, rowHash: "")
            }
            save()
        }
    }

    private static func path(_ photoID: String, _ userID: UUID) -> String {
        "\(userID.uuidString.lowercased())/\(photoID).jpg"
    }

    // MARK: - Remembering

    private static func stateKey(_ userID: UUID) -> String { "training.share.\(userID.uuidString)" }

    private func save() {
        guard let userID, let data = try? JSONEncoder().encode(state) else { return }
        UserDefaults.standard.set(data, forKey: Self.stateKey(userID))
    }
}

/// One dog on the server (`training_dogs` in supabase/schema.sql).
nonisolated struct TrainingDogRow: Encodable, Sendable {
    struct Photo: Encodable, Sendable {
        let id: String
        let path: String
        let width: Int
        let height: Int
        /// What the phone read off this photo.
        var guess: PhotoAppearance?
    }

    /// What the phone came up with by itself.
    struct Guess: Encodable, Sendable {
        var description: String?
        var collar: String?
        var suggestions: [String]?
        /// Which reader it came from (PosterReading.source).
        var source: String?
        var breed: String?
        var breedConfidence: Double?
        enum CodingKeys: String, CodingKey {
            case description, collar, suggestions, source, breed, breedConfidence = "breed_confidence"
        }
    }

    let userID: UUID
    let dogID: UUID
    let photos: [Photo]
    let ownerDescription: String?
    /// Empty when they removed a collar the phone had claimed.
    let ownerCollar: String?
    let ownerBreed: String?
    let guess: Guess

    @MainActor
    init(dog: CaughtDog, photos: [Photo], names: [String], userID: UUID) {
        self.userID = userID
        dogID = dog.id
        self.photos = photos.map { photo in
            // The model's own sentence stays on the phone. It's free text
            // about the whole photo, so it can mention what's around the dog;
            // everything else in the guess comes from fixed lists.
            var photo = photo
            photo.guess?.model?.seen = ""
            return photo
        }
        func clean(_ text: String, _ limit: Int) -> String? {
            TrainingText.clean(text, names: names).map { String($0.prefix(limit)) }
        }

        // Missing posters keep the app's own reading beside the words on the
        // poster, so whatever differs is the owner's. A poster without that
        // reading (older ones) can't tell the two apart: left out.
        let posters = (dog.posters ?? []).filter { $0.purpose == .missing }
            .sorted { $0.createdAt > $1.createdAt }
            .compactMap { poster in
                let content = poster.content
                return content.reading.map { (line: content.blockBottomText.trimmingCharacters(in: .whitespacesAndNewlines),
                                              collar: content.blockBottomChip.trimmingCharacters(in: .whitespacesAndNewlines),
                                              reading: $0) }
            }
        let poster = posters.first { $0.line != $0.reading.line || $0.collar != $0.reading.collar } ?? posters.first

        ownerDescription = poster.flatMap { $0.line == $0.reading.line ? nil : clean($0.line, 500) }
        ownerCollar = poster.flatMap { $0.collar == $0.reading.collar ? nil : clean($0.collar, 100) ?? "" }
        ownerBreed = dog.breedUserEdited ? clean(dog.breedLabel, 100) : nil
        guess = Guess(description: poster?.reading.line, collar: poster?.reading.collar,
                      suggestions: poster?.reading.suggestions, source: poster?.reading.source,
                      breed: dog.breedUserEdited ? nil : dog.classifiedBreedRaw,
                      breedConfidence: dog.breedUserEdited ? nil : dog.breedConfidence)
    }

    enum CodingKeys: String, CodingKey {
        case photos, guess
        case userID = "user_id", dogID = "dog_id"
        case ownerDescription = "owner_description", ownerCollar = "owner_collar", ownerBreed = "owner_breed"
    }

    // Explicit so a cleared description is cleared on the server too.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(userID, forKey: .userID); try c.encode(dogID, forKey: .dogID)
        try c.encode(photos, forKey: .photos); try c.encode(guess, forKey: .guess)
        try c.encode(ownerDescription, forKey: .ownerDescription)
        try c.encode(ownerCollar, forKey: .ownerCollar)
        try c.encode(ownerBreed, forKey: .ownerBreed)
    }

    var contentHash: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return SHA256.hash(data: (try? encoder.encode(self)) ?? Data()).map { String(format: "%02x", $0) }.joined()
    }
}

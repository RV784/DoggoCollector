//
//  CatchDraft.swift
//  DoggoCollector
//
//  A burst the user has finished shooting but hasn't placed yet (decision
//  #45). Tapping the camera's shot stack used to save a new dog on the spot;
//  but a caretaker often photographs a dog they ALREADY have, and naming a
//  dog in the same breath as catching it was a lot to ask. So the burst
//  becomes a draft: the Gotcha screen shows it and asks "Who's this?", and
//  only then is it committed — as a new dog, or into an existing dog's
//  gallery — or discarded. Nothing touches the store until one of those.
//
//  Outlives the camera (its view model is torn down with the panel), so it
//  owns everything a commit needs: the shots, the cover's breed guess, and
//  the location resolved while framing.
//

import SwiftUI
import SwiftData
import CoreLocation

@Observable
final class CatchDraft: Identifiable {
    let id = UUID()
    /// Developed shots, in capture order. The last is the cover.
    let shots: [CameraViewModel.CapturedShot]
    /// The breed model's guess from the cover — also how existing dogs are
    /// ranked as likely matches.
    let breed: BreedResult?
    /// Resolved while framing; nil means "patch it in after saving".
    let location: CoarseLocation?

    /// What a NEW dog would be called. Pre-filled, never demanded — the
    /// Gotcha screen offers a rename, it doesn't insist on one.
    var name: String
    var breedLabel: String
    private(set) var breedUserEdited = false
    private let traits: [String]
    /// The generated name, to tell whether the user renamed the dog.
    private let suggestedName: String

    init(shots: [CameraViewModel.CapturedShot], breed: BreedResult?, location: CoarseLocation?) {
        self.shots = shots
        self.breed = breed
        self.location = location
        let generated = CatchNameGenerator.generate()
        name = generated.name
        suggestedName = generated.name
        breedLabel = breed?.displayName ?? generated.breedLabel
        traits = generated.traits
    }

    var cover: CameraViewModel.CapturedShot? { shots.last }
    var photoCount: Int { shots.count }

    /// The deck, top card first: the cover, then the rest newest-first —
    /// the order they sat on the camera's stack.
    var deckCards: [PhotoDeckView.Card] {
        shots.reversed().map { PhotoDeckView.Card(id: $0.id, image: $0.image, placeholderSeed: $0.id.hashValue) }
    }

    func editBreed(_ text: String) {
        breedLabel = text
        breedUserEdited = true
    }

    // MARK: - Commit

    /// Saves the burst as a brand-new dog; the cover (last shot) is its cover.
    /// Each DogPhoto takes its shot's id (palette cache, morph continuity).
    @discardableResult
    func commitAsNewDog(in modelContext: ModelContext) -> CaughtDog? {
        guard let cover, let coverJPEG = cover.jpeg else { return nil }
        let coarse = location ?? CoarseLocation(label: "Somewhere nearby", latitude: 0, longitude: 0)
        // Two devices catching before a sync can mint the same serial —
        // cosmetic, accepted (decision #18). `id` is the real key.
        let serialCount = (try? modelContext.fetchCount(FetchDescriptor<CaughtDog>())) ?? 0

        let dog = CaughtDog(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Buddy" : name,
            breedLabel: breedLabel,
            traits: traits,
            imageData: coverJPEG,   // legacy single-photo field, rollback safety
            locationLabel: coarse.label,
            latitude: coarse.latitude,
            longitude: coarse.longitude,
            serialNumber: serialCount + 1
        )
        if breedUserEdited {
            dog.setUserEditedBreed(breedLabel)
        } else {
            dog.classifiedBreedRaw = breed?.breedName
            dog.breedConfidence = breed?.confidence
        }
        modelContext.insert(dog)
        let photos = insertPhotos(into: dog, startingAt: 0, coverID: cover.id, in: modelContext)
        try? modelContext.save()

        if location == nil { Self.patchLocation(of: dog) }
        finishInBackground(photos, coverID: cover.id, dog: dog, modelContext: modelContext)
        EventTracker.track("dog_caught", [
            "dog_id": .id(dog.id),
            "photos": .int(photos.count),
            "live_photos": .int(photos.filter { $0.0.movie != nil }.count),
            "breed": .string(dog.breedLabel),
            "breed_confidence": .optional(dog.breedConfidence),
            "breed_user_edited": .bool(breedUserEdited),
            "name_edited": .bool(name != suggestedName),
            "locality": .string(coarse.label),
            "serial": .int(dog.serialNumber),
        ])
        return dog
    }

    /// Adds the burst to a dog already in the pack. Appended after its
    /// existing photos and never promoted to cover — which photo represents a
    /// dog stays the user's call (decision #26). Nothing about the dog's name,
    /// breed or location changes.
    func commit(into dog: CaughtDog, in modelContext: ModelContext) {
        let start = (dog.sortedPhotos.last?.sortIndex ?? -1) + 1
        let photos = insertPhotos(into: dog, startingAt: start, coverID: nil, in: modelContext)
        try? modelContext.save()
        finishInBackground(photos, coverID: nil, dog: dog, modelContext: modelContext)
        EventTracker.track("photos_added", ["dog_id": .id(dog.id), "count": .int(photos.count),
                                            "source": "catch_burst", "is_ward": .bool(dog.isWard)])
    }

    /// Throws the burst away: nothing was saved, so just clean up any Live
    /// Photo movies still being written.
    func discard() {
        for shot in shots {
            guard let movie = shot.movie else { continue }
            Task { if let m = await movie.value { try? FileManager.default.removeItem(at: m.url) } }
        }
    }

    private func insertPhotos(into dog: CaughtDog, startingAt start: Int, coverID: UUID?,
                              in modelContext: ModelContext) -> [(CameraViewModel.CapturedShot, DogPhoto)] {
        shots.enumerated().compactMap { index, shot in
            guard let jpeg = shot.jpeg else { return nil }
            let photo = DogPhoto(imageData: jpeg, dateTaken: shot.takenAt,
                                 isCover: shot.id == coverID, sortIndex: start + index, dog: dog)
            photo.id = shot.id
            modelContext.insert(photo)
            return (shot, photo)
        }
    }

    /// Photos library + Live Photo movies, per shot, off the critical path —
    /// the dog is already saved and on screen when these land (decision #21).
    private func finishInBackground(_ photos: [(CameraViewModel.CapturedShot, DogPhoto)], coverID: UUID?,
                                    dog: CaughtDog, modelContext: ModelContext) {
        for (shot, photo) in photos {
            guard let movieTask = shot.movie else {
                if let stillData = shot.stillData { Task { await PhotoLibrarySaver.save(stillData: stillData) } }
                continue
            }
            let isCover = shot.id == coverID
            Task { @MainActor in
                guard let movie = await movieTask.value else {
                    if let stillData = shot.stillData { await PhotoLibrarySaver.save(stillData: stillData) }
                    return
                }
                defer { try? FileManager.default.removeItem(at: movie.url) }
                CameraViewModel.saveToPhotos(stillData: shot.stillData, movieURL: movie.url)
                // Sequential tiers from one file — two AVAssetReaders on the
                // same file at once is unverified here (decision #21).
                let fullData = await LivePhotoMovieProcessor.transcodeSquare(
                    input: movie.url, photoDisplayTime: movie.photoDisplayTime,
                    assetIdentifier: photo.id.uuidString, tier: .full)
                let tileData = await LivePhotoMovieProcessor.transcodeSquare(
                    input: movie.url, photoDisplayTime: movie.photoDisplayTime,
                    assetIdentifier: photo.id.uuidString, tier: .tile)
                guard fullData != nil || tileData != nil else { return }
                photo.livePhotoMovieData = fullData
                photo.livePhotoMovieTileData = tileData
                LiveMovieStore.evict(id: photo.id.uuidString)
                if isCover {
                    dog.livePhotoMovieData = fullData
                    dog.livePhotoMovieTileData = tileData
                    LiveMovieStore.evict(id: dog.id.uuidString)
                }
                // Explicit save: a live preview lost to a relaunch before
                // autosave is the whole feature gone (decision #21).
                try? modelContext.save()
            }
        }
    }

    /// No fix yet when the dog was saved: fill in the real place once one
    /// arrives — only over the placeholder, never a user edit.
    private static func patchLocation(of dog: CaughtDog) {
        Task { @MainActor in
            let provider = LocationProvider()
            guard let location = await provider.currentLocation() else { return }
            let resolved = await LocationTagger().tag(location)
            guard dog.locationLabel == "Somewhere nearby" else { return }
            dog.locationLabel = resolved.label
            dog.latitude = resolved.latitude
            dog.longitude = resolved.longitude
        }
    }

    // MARK: - Likely matches

    /// The pack, likeliest match first: same breed guess, caught near here,
    /// seen recently. Not a verdict — just an order, so the right dog is
    /// usually the first one the user sees.
    func rankedMatches(from catches: [CaughtDog]) -> [(dog: CaughtDog, score: Double)] {
        let here = location.flatMap { $0.latitude == 0 && $0.longitude == 0 ? nil
            : CLLocation(latitude: $0.latitude, longitude: $0.longitude) }
        let guess = breed?.breedName
        let now = Date()
        return catches.map { dog in
            var score = 0.0
            if let guess, let theirs = dog.classifiedBreedRaw, theirs == guess {
                // An "Indie mix" match says much less than a specific breed.
                score += guess == "mixed_or_uncertain" ? 1 : 2
            }
            if let here, !(dog.latitude == 0 && dog.longitude == 0) {
                let meters = here.distance(from: CLLocation(latitude: dog.latitude, longitude: dog.longitude))
                score += meters < 1_500 ? 2 : meters < 5_000 ? 1 : 0
            }
            let lastSeen = dog.sortedPhotos.last?.dateTaken ?? dog.caughtAt
            if now.timeIntervalSince(lastSeen) < 14 * 86_400 { score += 0.5 }
            if dog.isActiveWard { score += 0.25 }
            return (dog, score)
        }
        .sorted { $0.score > $1.score }
    }
}

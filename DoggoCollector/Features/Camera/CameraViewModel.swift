//
//  CameraViewModel.swift
//  DoggoCollector
//

import SwiftUI
import SwiftData

@Observable
final class CameraViewModel {
    private(set) var isCapturing = false
    private(set) var lastCatchFailed = false

    let cameraService = CameraService()
    private let dogDetector: SubjectDetecting = DogDetector()
    private let breedClassifier: BreedClassifying = CoreMLBreedClassifier()
    private let whistlePlayer = WhistlePlayer()
    private let locationProvider = LocationProvider()
    private let locationTagger = LocationTagger()

    /// Resolved while the user is still framing their shot, so a catch
    /// doesn't have to wait on GPS + reverse geocoding — by far the biggest
    /// latency contributor (`CLLocationManager.requestLocation()` with no
    /// cached fix routinely takes 1-10s on device). `attemptCatch` reads
    /// whatever's here at save time; if it's still nil, location tagging is
    /// deferred entirely rather than blocking the catch (see attemptCatch).
    private var prewarmedLocation: CoarseLocation?

    func start() async {
        locationProvider.requestAuthorization()
        Task { @MainActor [weak self] in
            guard let self, let location = await self.locationProvider.currentLocation() else { return }
            self.prewarmedLocation = await self.locationTagger.tag(location)
        }
        await cameraService.requestAccessAndConfigure()
    }

    func stop() {
        cameraService.stop()
    }

    func replayWhistle() {
        whistlePlayer.play()
    }

    /// Whistles, captures a frame, confirms a dog is present via `SubjectDetecting`,
    /// and saves a new catch. Returns nil (and sets `lastCatchFailed`) if no dog
    /// was found in the captured frame. `liveMovie` mirrors the camera panel's
    /// Live Photo toggle — when true (and the hardware supports it), the
    /// resulting catch gets a trailing movie companion patched in a few
    /// seconds later (see the `movieTask` handling below); it never affects
    /// still-path timing, per decision #16/#19's latency discipline.
    func attemptCatch(in modelContext: ModelContext, liveMovie: Bool) async -> CaughtDog? {
        isCapturing = true
        defer { isCapturing = false }

        whistlePlayer.play()

        // Overlap the fixed 180ms whistle beat with the real AVCapture
        // round-trip instead of paying both serially.
        async let captured = cameraService.capturePhoto(liveMovie: liveMovie)
        async let whistleSettled: Void = { try? await Task.sleep(for: .milliseconds(180)) }()
        let (result, _) = await (captured, whistleSettled)

        let hasDog: Bool
        let finalImage: UIImage
        // Runs on the Simulator placeholder too, not just real photos.
        // Verified live (macOS smoke test, not just assumed): a solid-color
        // placeholder does NOT reliably come back low-confidence — an
        // image classifier trained only on real dog photos has no "not a
        // dog" class to fall back to, so it confidently (>95%) picks
        // *some* breed for an out-of-distribution flat-color input. This
        // is a Simulator-testing-only quirk (a placeholder catch may show
        // an oddly specific, meaningless breed rather than "Indie mix"),
        // not a bug — real device photos classify sensibly either way.
        var breed: BreedResult?
        // Resolves independently of the still (see CameraService.capturePhoto)
        // — nil on the Simulator fallback path by construction, since no
        // real camera means no live-photo movie is ever offered.
        let movieTask: Task<LivePhotoMovie?, Never>?
        // The original camera file, for the user's Photos library — nil on
        // the Simulator fallback, which has no real photo to save.
        let stillData = result?.stillData

        if let result {
            movieTask = result.movie
            // Crop+downscale immediately, before detection/classification —
            // the multi-hundred-MB full-res capture must not coexist with
            // Vision's working set, the classifier's working set, and a
            // JPEG encode buffer all at once. `result.still` is released
            // once this scope's local reference goes away (see
            // memory_crash_fixes.md). This also means detection now judges
            // the same square the app stores/displays, which is arguably
            // more honest than judging the uncropped frame.
            let processed = result.still.croppedToSquare()
            if let cgImage = processed.cgImage {
                // Detection and classification run sequentially, not
                // concurrently, deliberately — running two Vision requests
                // over the same CGImage at once (dogDetector + breedClassifier
                // both via `async let`) caused a real, reproduced crash:
                // Vision's VNCoreMLRequest completion handler fired more than
                // once, tripping Swift's "continuation resumed more than
                // once" trap inside CoreMLBreedClassifier.classify.
                // Classification is also skipped entirely when no dog is
                // detected, which is strictly better than the concurrent
                // version for the common miss case.
                hasDog = await dogDetector.detectSubject(in: cgImage)
                finalImage = processed
                if hasDog {
                    breed = await breedClassifier.classify(cgImage)
                }
            } else {
                hasDog = false
                finalImage = UIImage()
            }
        } else if let fallback = Self.simulatorFallbackImage() {
            // No real camera available (Simulator) — treat as a successful
            // catch so the rest of the flow can still be exercised end-to-end.
            movieTask = nil
            let processed = fallback.croppedToSquare()
            hasDog = true
            finalImage = processed
            if let cgImage = processed.cgImage {
                breed = await breedClassifier.classify(cgImage)
            }
        } else {
            movieTask = nil
            hasDog = false
            finalImage = UIImage()
        }

        guard hasDog else {
            lastCatchFailed = true
            // A miss still leaves a temp movie file on disk if the toggle
            // was on — nothing gets saved, but the file still needs
            // cleaning up once it finishes.
            if let movieTask {
                Task {
                    guard let movie = await movieTask.value else { return }
                    try? FileManager.default.removeItem(at: movie.url)
                }
            }
            return nil
        }

        // Location is off the critical path: use the pre-warmed fix if
        // start() already resolved one while the user was framing the
        // shot. If it's not ready yet, save now with the existing
        // "Somewhere nearby" placeholder and patch the real label in once
        // resolution finishes, instead of blocking the morph on it — the
        // celebration screen doesn't display location at all, only Card
        // Detail's caption does, so a few-seconds-late label is invisible
        // in practice. Same deferred-patch-after-save pattern as
        // GuardianPledgeSheet.assignNearestClinic().
        let coarse = prewarmedLocation ?? CoarseLocation(label: "Somewhere nearby", latitude: 0, longitude: 0)
        let needsLocationPatch = prewarmedLocation == nil

        let generated = CatchNameGenerator.generate()
        // With CloudKit sync (decision #18), two devices catching before
        // syncing can mint the same serialCount + 1 — accepted as a known
        // cross-device quirk rather than built around: this is cosmetic
        // display flavor ("#014 in your pack"), not identity — `id: UUID`
        // is the real, always-unique key everything else keys off of. Not
        // worth distributed-sequence machinery for a number nobody checks
        // for uniqueness.
        let serialCount = (try? modelContext.fetchCount(FetchDescriptor<CaughtDog>())) ?? 0

        // Cropped to a square (and downscaled, see croppedToSquare) already,
        // above, before detection ran — matching the camera's square
        // viewfinder — so every downstream display of a caught dog's photo
        // (grid cards, card detail, share, wards list) is already consistent
        // instead of each screen picking its own crop.
        let dog = CaughtDog(
            name: generated.name,
            // Classifier fallback is the old whimsical label — graceful
            // degradation matching the project's mock-fallback pattern,
            // e.g. if the model is missing or Vision throws.
            breedLabel: breed?.displayName ?? generated.breedLabel,
            traits: generated.traits,
            imageData: finalImage.jpegData(compressionQuality: 0.85),
            locationLabel: coarse.label,
            latitude: coarse.latitude,
            longitude: coarse.longitude,
            serialNumber: serialCount + 1
        )
        dog.classifiedBreedRaw = breed?.breedName
        dog.breedConfidence = breed?.confidence
        modelContext.insert(dog)

        // The catch photo IS the gallery's first entry (spec: it stops being
        // a special-cased field). `imageData` above is still written so a
        // build that rolls back, and every not-yet-updated read path, still
        // finds a photo — GalleryMigration treats it as the source of truth
        // only for dogs that predate the gallery.
        let coverPhoto = DogPhoto(
            imageData: finalImage.jpegData(compressionQuality: 0.85) ?? Data(),
            dateTaken: dog.caughtAt,
            isCover: true,
            sortIndex: 0,
            dog: dog
        )
        modelContext.insert(coverPhoto)

        try? modelContext.save()
        lastCatchFailed = false

        if needsLocationPatch {
            Task { @MainActor [locationProvider, locationTagger] in
                guard let location = await locationProvider.currentLocation() else { return }
                let resolved = await locationTagger.tag(location)
                // Only overwrite the placeholder — the user may have
                // renamed/edited the dog, or a second catch may already be
                // in flight, and this shouldn't clobber either.
                guard dog.locationLabel == "Somewhere nearby" else { return }
                dog.locationLabel = resolved.label
                dog.latitude = resolved.latitude
                dog.longitude = resolved.longitude
            }
        }

        // The live-photo movie is a deferred patch, not part of the catch's
        // critical path (decision C) — it keeps recording/processing for
        // ~1.5-2s after the shutter, well after this function has already
        // returned the saved dog and the morph to the celebration card has
        // started. `dog` is a SwiftData @Model reference, so mutating
        // `livePhotoMovieData` here is picked up by anything already
        // observing it (Card Detail, the celebration card) for free, same
        // deferred-patch pattern as the location label above.
        if let stillData, movieTask == nil {
            Task { await PhotoLibrarySaver.save(stillData: stillData) }
        }

        if let movieTask {
            Task { @MainActor in
                guard let movie = await movieTask.value else {
                    // The movie failed — the photo still goes to Photos.
                    if let stillData { await PhotoLibrarySaver.save(stillData: stillData) }
                    return
                }
                defer { try? FileManager.default.removeItem(at: movie.url) }
                Self.saveToPhotos(stillData: stillData, movieURL: movie.url)
                // Two tiers from the same raw capture — .full for Card
                // Detail/Celebration, .tile for the Pack grid (added after
                // on-device use showed grid tiles paying the same decode
                // cost as a full card despite rendering much smaller).
                // Sequential, not concurrent (`async let`) — two
                // AVAssetReaders reading the same file at once is
                // unverified in this environment, and this is background
                // work with no user-visible latency either way.
                let fullData = await LivePhotoMovieProcessor.transcodeSquare(
                    input: movie.url,
                    photoDisplayTime: movie.photoDisplayTime,
                    assetIdentifier: dog.id.uuidString,
                    tier: .full
                )
                let tileData = await LivePhotoMovieProcessor.transcodeSquare(
                    input: movie.url,
                    photoDisplayTime: movie.photoDisplayTime,
                    assetIdentifier: dog.id.uuidString,
                    tier: .tile
                )
                guard fullData != nil || tileData != nil else { return }
                dog.livePhotoMovieData = fullData
                dog.livePhotoMovieTileData = tileData
                // The gallery entry is what actually gets played now (the
                // per-dog fields above are the legacy/fallback pair), so the
                // movie has to land on the photo this capture created.
                coverPhoto.livePhotoMovieData = fullData
                coverPhoto.livePhotoMovieTileData = tileData
                LiveMovieStore.evict(id: coverPhoto.id.uuidString)
                // Persist explicitly rather than leaning on autosave — without
                // this the movie is observed in-session (Card Detail sees the
                // @Model mutation) but can be lost on relaunch before autosave
                // flushes. Same reasoning could apply to the location patch,
                // but that one is cosmetic; a missing live preview is the whole
                // point of the feature.
                try? modelContext.save()
                LiveMovieStore.evict(id: dog.id.uuidString)
            }
        }

        return dog
    }

    /// Captures another photo **of a dog you already have** and appends it to
    /// that dog's gallery — the camera button inside DogGalleryView. This is
    /// the whole point of the gallery feature: caretakers photograph the same
    /// dogs over months.
    ///
    /// Deliberately does NOT run `DogDetector`: you're photographing a dog
    /// you've already identified and named, so a false negative would only
    /// throw away a good photo. (The catch flow keeps detection — there it's
    /// deciding whether a *new* dog exists at all.) Breed classification is
    /// skipped for the same reason: this dog's breed is already settled, and
    /// possibly user-corrected, which must never be overwritten.
    @discardableResult
    func capturePhotoForGallery(dog: CaughtDog, in modelContext: ModelContext, liveMovie: Bool) async -> DogPhoto? {
        isCapturing = true
        defer { isCapturing = false }

        whistlePlayer.play()

        async let captured = cameraService.capturePhoto(liveMovie: liveMovie)
        async let whistleSettled: Void = { try? await Task.sleep(for: .milliseconds(180)) }()
        let (result, _) = await (captured, whistleSettled)

        let finalImage: UIImage
        let movieTask: Task<LivePhotoMovie?, Never>?
        let stillData = result?.stillData
        if let result {
            movieTask = result.movie
            finalImage = result.still.croppedToSquare()
        } else if let fallback = Self.simulatorFallbackImage() {
            movieTask = nil
            finalImage = fallback.croppedToSquare()
        } else {
            return nil
        }

        guard let jpeg = finalImage.jpegData(compressionQuality: 0.85) else { return nil }

        // Appended, never promoted to cover — which photo represents the dog
        // stays an explicit human choice (spec).
        let nextIndex = (dog.sortedPhotos.last?.sortIndex ?? -1) + 1
        let photo = DogPhoto(
            imageData: jpeg,
            dateTaken: .now,
            isCover: false,
            sortIndex: nextIndex,
            dog: dog
        )
        modelContext.insert(photo)
        try? modelContext.save()

        if let stillData, movieTask == nil {
            Task { await PhotoLibrarySaver.save(stillData: stillData) }
        }

        // Same deferred, non-blocking movie patch as the catch flow — the
        // photo is already saved and visible by the time this lands.
        if let movieTask {
            Task { @MainActor in
                guard let movie = await movieTask.value else {
                    if let stillData { await PhotoLibrarySaver.save(stillData: stillData) }
                    return
                }
                defer { try? FileManager.default.removeItem(at: movie.url) }
                Self.saveToPhotos(stillData: stillData, movieURL: movie.url)
                let fullData = await LivePhotoMovieProcessor.transcodeSquare(
                    input: movie.url, photoDisplayTime: movie.photoDisplayTime,
                    assetIdentifier: photo.id.uuidString, tier: .full
                )
                let tileData = await LivePhotoMovieProcessor.transcodeSquare(
                    input: movie.url, photoDisplayTime: movie.photoDisplayTime,
                    assetIdentifier: photo.id.uuidString, tier: .tile
                )
                guard fullData != nil || tileData != nil else { return }
                photo.livePhotoMovieData = fullData
                photo.livePhotoMovieTileData = tileData
                try? modelContext.save()
                LiveMovieStore.evict(id: photo.id.uuidString)
            }
        }

        return photo
    }

    /// Saves the original still + its raw Live Photo movie to the user's
    /// Photos library on its own task. The movie is copied first because the
    /// caller deletes the raw file as soon as its transcode finishes, and the
    /// save may be waiting on a first-time permission prompt.
    private static func saveToPhotos(stillData: Data?, movieURL: URL) {
        guard let stillData, PhotoLibrarySaver.isEnabled else { return }
        let staged = PhotoLibrarySaver.stageCopy(of: movieURL)
        Task { await PhotoLibrarySaver.save(stillData: stillData, pairedMovieURL: staged) }
    }

    private static func simulatorFallbackImage() -> UIImage? {
        #if targetEnvironment(simulator)
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 640, height: 640))
        return renderer.image { _ in
            UIColor(DoggoColor.sky).setFill()
            UIRectFill(CGRect(x: 0, y: 0, width: 640, height: 640))
        }
        #else
        return nil
        #endif
    }
}

private extension UIImage {
    /// Center-crops to a square and caps the output at `maxSide` pixels.
    /// `UIGraphicsImageRenderer` + `draw(in:)` (rather than slicing the
    /// underlying `CGImage` directly) so the image's own `imageOrientation`
    /// is respected automatically. The renderer format's scale is pinned to
    /// 1 — the default is the device's screen scale (3x on most iPhones),
    /// which silently tripled the stored photo's dimensions (a 3024pt
    /// square became 9072x9072px, ~82MP) and was the root cause of
    /// app-wide jetsam memory kills (see memory_crash_fixes.md).
    func croppedToSquare(maxSide: CGFloat = 1080) -> UIImage {
        let side = min(size.width, size.height)
        let outSide = min(side, maxSide)
        let scaleFactor = outSide / side
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: outSide, height: outSide), format: format)
        return renderer.image { _ in
            let drawSize = CGSize(width: size.width * scaleFactor, height: size.height * scaleFactor)
            let origin = CGPoint(x: (outSide - drawSize.width) / 2, y: (outSide - drawSize.height) / 2)
            draw(in: CGRect(origin: origin, size: drawSize))
        }
    }
}

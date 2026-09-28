//
//  CameraViewModel.swift
//  DoggoCollector
//

import SwiftUI
import SwiftData
import ImageIO

@Observable
final class CameraViewModel {
    private(set) var isCapturing = false

    let cameraService = CameraService()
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
        // Load the breed model now, in the background, so the first shot's
        // analysis doesn't pay for it.
        CoreMLBreedClassifier.prewarm()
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

    // MARK: - Burst catch
    //
    // The catch flow is a burst: every shutter tap captures immediately (no
    // "is there a dog?" check — decision #43), each shot lands on a small
    // stack in the viewfinder's corner, and tapping that stack turns every
    // shot into ONE new dog (finishCatch). Taps are chained so rapid tapping
    // never drops a shot: CameraService only holds one capture in flight.

    /// One captured frame, already cropped to the app's square and encoded.
    struct CapturedShot: Identifiable {
        let id = UUID()
        let takenAt = Date()
        /// The full viewfinder frame (3:4 portrait), ≤1440px on its long side.
        /// Nil for the instant between the shutter tap and the camera
        /// delivering the photo — the shot exists (and flies to the stack)
        /// from the tap, and "develops" when this lands.
        var image: UIImage?
        var jpeg: Data?
        /// The camera's original file, for the Photos library (nil on Simulator).
        var stillData: Data?
        /// The shot's Live Photo movie, resolving on its own (nil when off).
        var movie: Task<LivePhotoMovie?, Never>?
        var isDeveloped: Bool { jpeg != nil }
    }

    /// Shots taken so far this session, oldest first.
    private(set) var shots: [CapturedShot] = []
    /// Shots still in the air, flying from the viewfinder to the stack — the
    /// view shows these at the centre and everything else on the stack, so
    /// matchedGeometryEffect can fly each one across on its own.
    var flyingShotIDs: Set<UUID> = []
    /// Taps accepted but not yet captured (rapid tapping queues).
    private(set) var pendingShots = 0
    private var shutterChain: Task<Void, Never>?
    /// Breed + background colours are worked out per shot in the
    /// background as the burst happens, so tapping the stack doesn't wait on
    /// them. A separate chain from the shutter (a burst never waits on Vision)
    /// and sequential within itself: two Vision requests at once over the
    /// classifier once tripped a double-resume crash (decision #16).
    private var analysisChain: Task<Void, Never>?
    private var breedByShot: [UUID: BreedResult] = [:]
    /// Simulator placeholders only: a different colour per shot.
    private var placeholderSeed = 0
    private(set) var isFinishing = false
    /// Set once the burst has become a saved dog. The shots stay on the
    /// stack until the camera is torn down (so they're still there to fly
    /// into the Gotcha deck), and discarding them must no longer delete the
    /// Live Photo movies the saved photos are still being built from.
    private var handedOff = false

    /// Keeps a burst bounded — each square shot is ~4.5MB decoded.
    static let maxShots = 12
    var canShoot: Bool { !isFinishing && !handedOff && shots.count < Self.maxShots }

    /// Queues one capture. Returns immediately — the shot appears on
    /// `shots` (and `flyingShotIDs`) once the camera delivers it.
    func captureShot(liveMovie: Bool) {
        guard canShoot else { return }
        // The whistle is a "look here" call — once, at the start of a burst.
        if shots.isEmpty && pendingShots == 0 { whistlePlayer.play() }
        // The shot exists — and starts flying to the stack — on the TAP, not
        // when the camera hands the photo back a few hundred ms later. It
        // flies as a blank card and fills in when `develop` lands.
        let placeholder = CapturedShot()
        flyingShotIDs.insert(placeholder.id)
        shots.append(placeholder)
        pendingShots += 1
        let previous = shutterChain
        shutterChain = Task { @MainActor [weak self] in
            await previous?.value
            guard let self else { return }
            defer { self.pendingShots -= 1 }
            guard let index = self.shots.firstIndex(where: { $0.id == placeholder.id }) else { return }
            guard let developed = await self.develop(liveMovie: liveMovie) else {
                // Capture failed: the blank card just leaves the stack.
                withAnimation(.easeOut(duration: 0.2)) {
                    self.shots.removeAll { $0.id == placeholder.id }
                    self.flyingShotIDs.remove(placeholder.id)
                }
                return
            }
            guard self.shots.indices.contains(index), self.shots[index].id == placeholder.id else { return }
            withAnimation(.easeOut(duration: 0.18)) {
                self.shots[index].image = developed.image
                self.shots[index].jpeg = developed.jpeg
            }
            self.shots[index].stillData = developed.stillData
            self.shots[index].movie = developed.movie
            self.analyze(self.shots[index])
        }
    }

    private func analyze(_ shot: CapturedShot) {
        let previous = analysisChain
        analysisChain = Task { @MainActor [weak self] in
            await previous?.value
            guard let self else { return }
            if let cgImage = shot.image?.cgImage, let breed = await self.breedClassifier.classify(cgImage) {
                self.breedByShot[shot.id] = breed
            }
            // Keyed by the shot id — the DogPhoto it becomes takes that id,
            // so the Gotcha screen finds its colours already cached.
            if let jpeg = shot.jpeg {
                _ = await DogPalette.palette(forImageData: jpeg, key: shot.id.uuidString)
            }
        }
    }

    private struct Developed {
        let image: UIImage
        let jpeg: Data
        let stillData: Data?
        let movie: Task<LivePhotoMovie?, Never>?
    }

    /// Captures one photo and prepares it: the full frame, decoded straight
    /// to ≤1440px by ImageIO (never materialising the 12MP bitmap), then
    /// JPEG-encoded — all off the main actor.
    private func develop(liveMovie: Bool) async -> Developed? {
        let result = await cameraService.capturePhoto(liveMovie: liveMovie)
        placeholderSeed += 1
        let fallback = result == nil ? Self.simulatorFallbackImage(seed: placeholderSeed) : nil
        guard result != nil || fallback != nil else { return nil }
        let stillData = result?.stillData
        let prepared = await Task.detached(priority: .userInitiated) { () -> (UIImage, Data)? in
            guard let image = stillData.flatMap({ Self.fullFrame(from: $0) }) ?? fallback,
                  let jpeg = image.jpegData(compressionQuality: 0.85) else { return nil }
            return (image, jpeg)
        }.value
        guard let (image, jpeg) = prepared else { return nil }
        return Developed(image: image, jpeg: jpeg, stillData: stillData, movie: result?.movie)
    }

    /// The whole captured frame — the same 3:4 portrait the viewfinder shows
    /// (decision #44; stored photos used to be centre-cropped squares, which
    /// lost the top and bottom of what was framed) — downscaled to
    /// `maxSide` by ImageIO with EXIF orientation applied.
    nonisolated static func fullFrame(from data: Data, maxSide: CGFloat = 1440) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide,
        ] as CFDictionary
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        return UIImage(cgImage: cg)
    }

    /// Throws the burst away (camera closed without tapping the stack),
    /// cleaning up any Live Photo movies still being written.
    func discardShots() {
        let movies = handedOff ? [] : shots.compactMap(\.movie)
        shots = []
        flyingShotIDs = []
        breedByShot = [:]
        for movie in movies {
            Task { if let m = await movie.value { try? FileManager.default.removeItem(at: m.url) } }
        }
    }

    /// Hands the burst over as a draft for the Gotcha screen to place
    /// (decision #45) — as a new dog or into an existing one's gallery.
    /// Nothing is saved here. Waits for any tap still in flight and for the
    /// cover's breed guess (usually long done in the background).
    func makeDraft() async -> CatchDraft? {
        guard !isFinishing else { return nil }
        isFinishing = true
        defer { isFinishing = false }
        await shutterChain?.value
        let burst = shots.filter(\.isDeveloped)
        guard let cover = burst.last else { return nil }
        await analysisChain?.value

        // Deliberately NOT clearing `shots`: the stack's thumbnails are the
        // sources the Gotcha deck's cards fly out of (decision #43). And the
        // draft now owns the Live Photo movies, so tearing the camera down
        // must no longer delete them.
        handedOff = true
        return CatchDraft(shots: burst, breed: breedByShot[cover.id], location: prewarmedLocation)
    }

    /// Captures another photo **of a dog you already have** and appends it to
    /// that dog's gallery — the camera button inside DogGalleryView. This is
    /// the whole point of the gallery feature: caretakers photograph the same
    /// dogs over months.
    ///
    /// No dog-presence check (the catch flow dropped it too, decision #43).
    /// Breed classification is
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
            // The full viewfinder frame, like the catch flow (decision #44).
            let data = result.stillData
            guard let image = await Task.detached(priority: .userInitiated, operation: { Self.fullFrame(from: data) }).value
            else { return nil }
            finalImage = image
        } else if let fallback = Self.simulatorFallbackImage() {
            movieTask = nil
            finalImage = fallback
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
    static func saveToPhotos(stillData: Data?, movieURL: URL) {
        guard let stillData, PhotoLibrarySaver.isEnabled else { return }
        let staged = PhotoLibrarySaver.stageCopy(of: movieURL)
        Task { await PhotoLibrarySaver.save(stillData: stillData, pairedMovieURL: staged) }
    }

    /// Simulator only: a flat colour stands in for a photo. `seed` varies
    /// the hue, so a burst's stack and Gotcha deck show distinct cards.
    private static func simulatorFallbackImage(seed: Int = 0) -> UIImage? {
        #if targetEnvironment(simulator)
        let palette: [UIColor] = [
            UIColor(DoggoColor.sky), UIColor(DoggoColor.sage), UIColor(DoggoColor.marigold),
            UIColor(DoggoColor.lavender), UIColor(DoggoColor.heartPink),
        ]
        // 3:4 portrait, like a real capture.
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 480, height: 640), format: format)
        return renderer.image { _ in
            palette[seed % palette.count].setFill()
            UIRectFill(CGRect(x: 0, y: 0, width: 480, height: 640))
        }
        #else
        return nil
        #endif
    }
}

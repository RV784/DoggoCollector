//
//  PosterStudioView.swift
//  DoggoCollector
//
//  The Poster Maker host: pre-flight → ceremony → editor, presented as a
//  fullScreenCover from a dog's gallery. Owns the persisted `Poster`, reads
//  the dog's photos from the moment the studio opens (Vision first, then
//  Apple's on-device model on the clearest few), resolves the hero cutout,
//  and hands a `PosterRenderModel` to each stage. If the read isn't done when
//  Make is tapped, the poster waits a moment, then goes with what's read so
//  far — fields left blank, never guessed. A read that finishes later still
//  reaches the poster, as long as the owner hasn't written their own words.
//

import SwiftUI
import SwiftData
import PhotosUI

struct PosterStudioView: View {
    let dog: CaughtDog
    let initialPurpose: PosterPurpose

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AccountAuthProvider.self) private var authProvider

    @State private var phase: Phase = .preflight
    @State private var purpose: PosterPurpose
    @State private var heroPhotoID: UUID?
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var isImporting = false
    @State private var ceremonyID = 0

    @State private var poster: Poster?
    /// The traits for each purpose — resolved up front so the pre-flight's
    /// miniatures show the poster you'll actually get, and refreshed as each
    /// photo is read.
    @State private var purposeTraits: [PosterPurpose: PosterTraitSet] = [:]
    /// What has been read off the photos so far.
    @State private var appearance: DogAppearanceSummary?
    @State private var galleryReadDone = false
    @State private var isReadingGallery = false
    /// Photos arrived while a read was running — read again when it ends.
    @State private var needsReread = false
    /// Once a poster has gone out, a late read must not change its words.
    @State private var hasShared = false
    @State private var images = PosterImages()
    @State private var swarmTiles: [PosterCeremonyView.SwarmTile] = []
    @State private var shareImage: UIImage?
    @State private var showShare = false

    @State private var hinge: DoggoHingeStatus = .unknown
    @Environment(DisplayMetrics.self) private var displayMetrics
    /// The global frame of the safe area — how the stage learns the insets.
    @State private var safeFrame: CGRect = .zero

    /// Shared between the pre-flight grid and the ceremony swarm so each photo
    /// flies from its exact grid cell into the orbit (one continuous element).
    @Namespace private var tileNS

    /// How many photos Vision reads (in gallery order) — enough to agree on a
    /// dog's look, few enough to finish while you pick. Apple's model is asked
    /// about the clearest of these (DogAppearanceSummary.photosToAsk).
    private static let photosToRead = 12

    enum Phase { case preflight, ceremony, edit }

    init(dog: CaughtDog, purpose: PosterPurpose) {
        self.dog = dog
        self.initialPurpose = purpose
        _purpose = State(initialValue: purpose)
    }

    private var photos: [DogPhoto] { dog.sortedPhotos }

    var body: some View {
        // The studio's root is one full-screen reader: its size IS the display,
        // its origin the display's corner, and every phase is laid out in those
        // screen coordinates from the stage computed right here — nothing is
        // stored, so nothing can feed back into the measurement.
        // A navigation stack only for its bar: on iPhone Duo the ✕ is a real
        // toolbar item, so the system puts it where every other Duo screen's is
        // — the top of its vertical bar (or top-right, where the bars stay
        // horizontal). The iPhone has no side bar; its ✕ stays in the studio's
        // own bottom bar and the navigation bar is hidden.
        NavigationStack {
        ZStack {
            // A view that respects the safe area, only to measure it. Depends
            // on the window alone (never on the content), so it can't loop.
            Color.clear
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global).halfPointRounded } action: {
                    safeFrame = $0
                }
            GeometryReader { geo in
            let stage = PosterStage.resolve(.measure(geo, safeFrame: safeFrame), hinge: hinge,
                                            displayCorner: displayMetrics.displayCornerRadius)
            phaseContent(stage)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                // Folding, unfolding or turning glides the card to its new place.
                .animation(.smooth(duration: 0.4), value: stage.posterRect)
                // On iPhone Duo the status bar hides (as in Photos' editor) so
                // the card can run to the display's edge. The iPhone keeps it:
                // there the safe area is what keeps the kicker clear of the
                // Dynamic Island, and hiding the bar drops that inset.
                .statusBarHidden(stage.isStudioLayout)
                .toolbar {
                    if stage.isStudioLayout {
                        ToolbarItem(placement: .topBarTrailing) {
                            // A plain icon: the bar supplies the glass circle.
                            Button { dismiss() } label: {
                                Label("Close", systemImage: "xmark").labelStyle(.iconOnly)
                            }
                        }
                    }
                }
                .toolbar(stage.isStudioLayout ? .visible : .hidden, for: .navigationBar)
                .toolbarBackground(.hidden, for: .navigationBar)
            }
            .ignoresSafeArea()
        }
        }
        .onHingeStatusChange { status in
            withAnimation(.smooth(duration: 0.4)) { hinge = status }
        }
        .trackScreen("poster_studio")
        .task { await prepareTraits() }
        .task { await prepareImages() }
        .onChange(of: pickerItems) { _, items in
            guard !items.isEmpty else { return }
            Task { await importPhotos(items) }
        }
        .onChange(of: heroPhotoID) { _, _ in Task { await resolveHero() } }
        .sheet(isPresented: $showShare) {
            if let shareImage {
                ActivityView(activityItems: [shareImage, shareCaption])
            }
        }
    }

    @ViewBuilder
    private func phaseContent(_ stage: PosterStage) -> some View {
        switch phase {
        case .preflight:
            // No .transition here: it would override the grid→orbit matched
            // geometry (the photos would cross-fade instead of flying). The
            // dark pre-flight bg matches the ceremony's, so the swap reads as
            // the photos lifting off the grid rather than a screen change.
            PosterPreflightView(
                dog: dog, photos: photos, purpose: $purpose, heroPhotoID: $heroPhotoID,
                pickerItems: $pickerItems, isImporting: isImporting, tileNS: tileNS,
                stage: stage, previews: previews, onMake: makePoster, onClose: { dismiss() })

        case .ceremony:
            if let poster {
                PosterCeremonyView(
                    model: renderModel(poster), stage: stage, swarmTiles: swarmTiles, tileNS: tileNS,
                    dogName: dog.name, photoCount: photos.count, readings: readings(for: poster.purpose),
                    reduceMotion: reduceMotion,
                    onFinished: { withAnimation(.easeInOut(duration: 0.3)) { phase = .edit } })
                .id(ceremonyID)
            }

        case .edit:
            if let poster {
                // Instant swap onto the identically-positioned card; the
                // editor animates only its own chrome in.
                PosterEditView(
                    poster: poster, images: images, photos: photos, stage: stage, dogName: dog.name,
                    isReadingPhotos: !galleryReadDone, onShare: share, onClose: { dismiss() },
                    onPickHero: pickHero)
            }
        }
    }

    // MARK: - Render model

    private func renderModel(_ poster: Poster) -> PosterRenderModel {
        images.model(for: poster)
    }

    /// A miniature of the dog's poster for each purpose, for the pre-flight.
    private var previews: [PosterPurpose: PosterRenderModel] {
        let username = authProvider.currentUsername ?? ""
        var out: [PosterPurpose: PosterRenderModel] = [:]
        for (purpose, set) in purposeTraits {
            out[purpose] = images.model(
                purpose: purpose,
                content: PosterContent.make(purpose: purpose, dog: dog, traits: set, username: username),
                chips: set.chips.filter(\.enabled).prefix(3).map(\.text))
        }
        return out
    }

    /// What Scout ticks off during the ceremony.
    private func readings(for purpose: PosterPurpose) -> [String] {
        guard let set = purposeTraits[purpose] else { return [] }
        // What was found in the photos; failing that (no dog found, or the
        // Simulator), the facts going onto the poster.
        if !set.readings.isEmpty { return set.readings }
        return Array(set.chips.filter(\.enabled).map(\.text).prefix(5))
    }

    // MARK: - Actions

    private func makePoster() {
        Task {
            let set: PosterTraitSet
            // Give an unfinished read a moment to land, then go with what's
            // been read — never hold the poster hostage to the last photo.
            var waited = 0.0
            while !galleryReadDone && waited < 2.5 {
                try? await Task.sleep(for: .milliseconds(100))
                waited += 0.1
            }
            if let known = purposeTraits[purpose] { set = known }
            else { set = await traitProvider.traits(for: dog, purpose: purpose) }
            let username = authProvider.currentUsername ?? ""
            let p = Poster(purpose: purpose, dog: dog)
            p.content = PosterContent.make(purpose: purpose, dog: dog, traits: set, username: username)
            p.chips = set.chips
            p.heroPhotoID = heroPhotoID ?? dog.coverPhoto?.id
            // Cut-out by default; it renders photo-led on its own if the
            // cutout isn't confident.
            p.layout = .heroCentred
            modelContext.insert(p)
            try? modelContext.save()
            EventTracker.track("poster_created", ["dog_id": .id(dog.id), "poster_id": .id(p.id),
                                                  "purpose": .string(p.purposeRaw)])
            poster = p
            ceremonyID += 1
            // The matched-geometry flight (grid photos → orbit ring) rides this
            // animation, so give it a real beat rather than a quick cut.
            withAnimation(.easeInOut(duration: 0.55)) { phase = .ceremony }
        }
    }

    private func share() {
        guard let poster else { return }
        hasShared = true
        shareImage = PosterRenderer.render(renderModel(poster))
        if shareImage != nil { showShare = true }
        EventTracker.track("poster_shared", ["dog_id": .id(dog.id), "poster_id": .id(poster.id),
                                             "purpose": .string(poster.purposeRaw), "layout": .string(poster.layoutRaw),
                                             "number_visible": .bool(poster.numberVisible)])
    }

    private var shareCaption: String {
        guard let poster else { return "" }
        let line = poster.content.freeLine.trimmingCharacters(in: .whitespacesAndNewlines)
        var base: String
        switch poster.purpose {
        case .missing: base = "\(dog.name) is missing \u{2014} please share \u{1F415}"
        case .found: base = "Found this dog safe \u{2014} is it yours? \u{1F415}"
        case .adopt: base = "\(dog.name) is looking for a home \u{2014} please share \u{1F415}"
        }
        if !line.isEmpty { base += "\n" + line }
        return base
    }

    private func pickHero(_ id: UUID) {
        heroPhotoID = id
        poster?.heroPhotoID = id
        try? modelContext.save()
    }

    // MARK: - Image resolution

    private var traitProvider: KnownFactsPosterTraitProvider {
        KnownFactsPosterTraitProvider(appearance: appearance)
    }

    /// The known facts straight away, then what the photos show.
    private func prepareTraits() async {
        await rebuildTraits()
        await readGallery()
    }

    private func rebuildTraits() async {
        var found: [PosterPurpose: PosterTraitSet] = [:]
        for purpose in PosterPurpose.allCases {
            found[purpose] = await traitProvider.traits(for: dog, purpose: purpose)
        }
        purposeTraits = found
    }

    /// Reads the photos one after another (never concurrently — decision
    /// #16), refreshing the traits after each: Vision on all of them, which is
    /// quick, then Apple's model on the clearest few, which takes seconds
    /// each. Photos read before come back from their stored result instantly.
    private func readGallery() async {
        // One read at a time: a second caller just asks for another pass.
        guard !isReadingGallery else { needsReread = true; return }
        isReadingGallery = true
        galleryReadDone = false
        repeat {
            needsReread = false
            var readPhotos: [DogPhoto] = []
            var reads: [PhotoAppearance] = []
            for photo in photos.prefix(Self.photosToRead) {
                if Task.isCancelled { break }
                guard let read = await DogAppearance.read(photo) else { continue }
                readPhotos.append(photo)
                reads.append(read)
                await describe(from: reads)
            }
            if DogPhotoModelReader.isReady {
                for i in DogAppearanceSummary.clearest(reads) {
                    if Task.isCancelled || needsReread { break }
                    guard let read = await DogAppearance.askModel(about: readPhotos[i], read: reads[i]) else { continue }
                    reads[i] = read
                    await describe(from: reads)
                }
            }
            try? modelContext.save()
        } while needsReread && !Task.isCancelled
        isReadingGallery = false
        galleryReadDone = true
        updatePoster()
    }

    private func describe(from reads: [PhotoAppearance]) async {
        appearance = DogAppearanceSummary.make(from: reads, photoCount: photos.count, dog: dog)
        await rebuildTraits()
    }

    /// The read outlasted Make: give the poster what it found since, unless
    /// it has already been shared.
    private func updatePoster() {
        guard let poster, !hasShared, let reading = purposeTraits[poster.purpose]?.reading else { return }
        var content = poster.content
        content.take(reading)
        guard content != poster.content else { return }
        withAnimation(.snappy) { poster.content = content }
        try? modelContext.save()
    }

    private func prepareImages() async {
        // Swarm: the whole gallery flying (capped for perf), carried WITH their
        // photo ids so each ceremony tile matches its grid cell.
        let selected = Array(photos.prefix(14))
        let images = await decodeAll(selected, size: .tile)
        let tiles = zip(selected, images).map { PosterCeremonyView.SwarmTile(id: $0.0.id, image: $0.1) }
        await MainActor.run { swarmTiles = tiles }
        await resolveHero()
    }

    /// Resolve the cutout for the current hero + pick two polaroids.
    private func resolveHero() async {
        let heroPhoto = photos.first { $0.id == (heroPhotoID ?? dog.coverPhoto?.id) } ?? photos.first
        // Polaroids: the next two photos that aren't the hero.
        let others = photos.filter { $0.id != heroPhoto?.id }.prefix(2)
        let polaroidImgs = await decodeAll(Array(others), size: .card)

        var cutout: UIImage?
        var photo: UIImage?
        if let heroPhoto, let full = PhotoDecoder.image(from: heroPhoto.imageData, size: .document, cacheKey: "poster-hero-\(heroPhoto.id)") {
            photo = full
            if let result = await SubjectCutout.cutout(from: full), result.coverage > 0.02 {
                cutout = result.image
            }
        }

        await MainActor.run {
            // Both forms are kept: the hero layouts show the cutout, photo-led
            // the photo. With no confident cutout the poster is photo-led.
            // (The poster's own layout choice is left alone — PosterImages
            // renders photo-led whenever there's no cutout to show.)
            images = PosterImages(cutout: cutout, photo: photo, polaroids: polaroidImgs)
        }
    }

    private func decodeAll(_ items: [DogPhoto], size: PhotoDecoder.Size) async -> [UIImage?] {
        items.map { PhotoDecoder.image(from: $0.imageData, size: size, cacheKey: $0.id.uuidString) }
    }

    private func importPhotos(_ items: [PhotosPickerItem]) async {
        isImporting = true
        defer { isImporting = false }
        var nextIndex = (photos.last?.sortIndex ?? -1) + 1
        var added = false
        for item in items {
            guard let raw = try? await item.loadTransferable(type: Data.self) else { continue }
            let data = PhotoDecoder.image(from: raw, size: .document)?.jpegData(compressionQuality: 0.85) ?? raw
            let photo = DogPhoto(imageData: data, dateTaken: .now, isCover: false, sortIndex: nextIndex, dog: dog)
            modelContext.insert(photo)
            nextIndex += 1
            added = true
        }
        pickerItems = []
        guard added else { return }
        try? modelContext.save()
        await prepareImages()
        await readGallery()
    }
}

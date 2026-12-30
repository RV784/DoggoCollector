//
//  WordsAndPicturesTests.swift
//  DoggoCollectorTests
//
//  Posters, privacy cleaning, the map's totals and Live Photo movies.
//

import AVFoundation
import Testing
import UIKit
@testable import DoggoCollector

@MainActor
struct PosterTests {
    private func content(_ purpose: PosterPurpose, _ dog: CaughtDog, line: String = "Tan coat, ears up") async -> PosterContent {
        var traits = await KnownFactsPosterTraitProvider().traits(for: dog, purpose: purpose)
        traits.reading = PosterReading(line: line, collar: "", suggestions: ["white chest", "curly tail"])
        return PosterContent.make(purpose: purpose, dog: dog, traits: traits, username: "asha")
    }

    @Test func postersOnlySayWhatIsKnown() async throws {
        let pack = try TestPack()
        let dog = pack.dog("Laddu", place: "Somewhere nearby")
        let missing = await content(.missing, dog)
        #expect(missing.subLine == "HELP US GET THEM HOME")
        #expect(missing.blockRightValue.isEmpty)
        dog.sex = "Female"
        #expect(await content(.missing, dog).subLine == "HELP US GET HER HOME")
        let adopt = await content(.adopt, dog)
        #expect(adopt.badgeValue.isEmpty)
        #expect(adopt.blockBottomText.isEmpty)
    }

    @Test func aMadeUpBreedIsNeverPrinted() async throws {
        let pack = try TestPack()
        let dog = pack.dog(breed: "Good boy")
        #expect(await KnownFactsPosterTraitProvider().traits(for: dog, purpose: .missing).chips.isEmpty)
        #expect(ShelterPassModel.make(dog: dog, username: "asha").breed == "Not known")
        dog.setUserEditedBreed("Rajapalayam")
        #expect(await KnownFactsPosterTraitProvider().traits(for: dog, purpose: .missing).chips.map(\.text) == ["Rajapalayam"])
        #expect(ShelterPassModel.make(dog: dog, username: "asha").breed == "Rajapalayam")
    }

    @Test func onlyFilledInTagsPrint() async throws {
        let pack = try TestPack()
        let poster = Poster(purpose: .found, dog: pack.dog())
        poster.chips = [PosterChip(text: "Pug · Male", enabled: true, confidence: 1),
                        PosterChip(text: "  ", enabled: true, confidence: 1),
                        PosterChip(text: "Short coat", enabled: true, confidence: 1),
                        PosterChip(text: "Neutered", enabled: false, confidence: 1)]
        #expect(poster.visibleChips.map(\.text) == ["Pug · Male", "Short coat"])
        poster.chips[0].text = "Indie · Male"
        poster.chips[3].enabled = true
        #expect(poster.visibleChips.map(\.text) == ["Indie · Male", "Short coat", "Neutered"])
    }

    @Test func suggestionsAreAddedAndRemovedCleanly() async throws {
        let pack = try TestPack()
        var poster = await content(.missing, pack.dog())
        poster.toggle("white chest")
        #expect(poster.blockBottomText == "Tan coat, ears up, white chest")
        #expect(poster.openSuggestions == ["curly tail"])
        poster.toggle("white chest")
        #expect(poster.blockBottomText == "Tan coat, ears up")
    }

    @Test func aLateReadingNeverOverwritesTheOwner() async throws {
        let pack = try TestPack()
        var poster = await content(.missing, pack.dog())
        poster.take(PosterReading(line: "white coat", collar: "wears a collar"))
        #expect(poster.blockBottomText == "white coat")
        poster.blockBottomText = "Limps on one leg"
        poster.take(PosterReading(line: "black coat", collar: "wears a collar"))
        #expect(poster.blockBottomText == "Limps on one leg")
    }

    @Test(arguments: PosterPurpose.allCases)
    func everyPosterExports(purpose: PosterPurpose) async throws {
        let pack = try TestPack()
        let content = await content(purpose, pack.dog("Laddu"))
        let photo = TestImage.image()
        for layout in PosterLayout.allCases {
            let model = PosterRenderModel(purpose: purpose, accent: purpose.accent(0), layout: layout, content: content,
                                          chips: ["Indie", "Female"], hero: photo, polaroids: [photo, photo])
            let image = try #require(PosterRenderer.render(model))
            let pixels = try #require(image.cgImage)
            #expect(pixels.width == 1620 && pixels.height == 2880)
        }
    }

    /// Shadows belong under the cards, not under every word on them: they once
    /// turned the white card on a shared poster grey.
    @Test func theSharedPosterIsNotSmudged() async throws {
        let pack = try TestPack()
        let model = PosterRenderModel(purpose: .found, accent: PosterPurpose.found.accent(0), layout: .heroCentred,
                                      content: await content(.found, pack.dog("Laddu")), chips: ["Indie"], hero: TestImage.image(), polaroids: [])
        let poster = try #require(PosterRenderer.render(model)?.cgImage)
        // On the white facts card, just under the place name.
        let spot = try #require(poster.cropping(to: CGRect(x: Int(0.7 * 1620), y: Int(0.69 * 2880), width: 1, height: 1)))
        var pixel = [UInt8](repeating: 0, count: 4)
        let bitmap = try #require(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        bitmap.draw(spot, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        #expect(pixel.prefix(3).allSatisfy { $0 >= 252 }, "The white card came out \(pixel.prefix(3))")
    }

    @Test func coatColoursNeedMoreThanOnePhoto() throws {
        let pack = try TestPack()
        func read(_ colours: [String], neck: String = "bare neck") -> PhotoAppearance {
            var read = PhotoAppearance()
            read.maskFound = true
            read.dogShare = 0.4
            read.sharpness = 1
            read.model = DogPhotoModelRead(seen: "", colours: colours, marks: [], ears: "upright", tail: "curled up", neck: neck)
            return read
        }
        let reads = [read(["tan", "white"]), read(["tan", "white"]), read(["tan", "black"])]
        let summary = DogAppearanceSummary.make(from: reads, photoCount: 3, dog: pack.dog())
        #expect(summary.descriptorLine == "Tan & white coat, ears up")
        #expect(summary.collar == nil)
        #expect(summary.suggestions.contains("curly tail"))
        let collared = DogAppearanceSummary.make(from: [read(["tan"], neck: "collar")], photoCount: 1, dog: pack.dog())
        #expect(collared.collar == "wears a collar")
    }
}

struct PrivacyTests {
    @Test(arguments: ["Tan, call 98450 12345", "Tan, call +91-98450-12345", "Tan, WhatsApp 9845012345 or @asha_dogs",
                      "Tan, call (080) 2345 6789", "Tan, call ९८४५०१२३४५"])
    func phoneNumbersAndHandlesAreRemoved(text: String) throws {
        let clean = try #require(TrainingText.clean(text, names: []))
        let digits = clean.filter(\.isNumber)
        #expect(digits.isEmpty)
        #expect(!clean.contains("@"))
        #expect(clean.contains("Tan"))
    }

    @Test func namesGoAndLooksStay() throws {
        let clean = try #require(TrainingText.clean("Laddu's ears are notched, white chest, brown patch", names: ["Laddu"]))
        #expect(!clean.localizedCaseInsensitiveContains("laddu"))
        #expect(clean.contains("white chest") && clean.contains("notched"))
        #expect(TrainingText.clean("9845012345", names: []) == nil)
        let coloured = try #require(TrainingText.clean("Brown coat", names: ["Brown"]))
        #expect(coloured == "Brown coat")
    }

    @Test @MainActor func photoSharingIsHiddenUntilThePolicyIsOnline() {
        #expect(AppConfig.privacyPolicyURL != nil || !TrainingShare.isAvailable)
    }
}

@MainActor
struct MapTotalsTests {
    @Test func dogsAreCountedByNeighborhood() throws {
        let pack = try TestPack()
        let dogs = [pack.dog("A"), pack.dog("B", latitude: 12.980), pack.dog("C", place: "Koramangala")]
        let stats = LocalCommunityStatsProvider().localityStats(for: dogs)
        #expect(stats.map(\.name) == ["Indiranagar", "Koramangala"])
        #expect(stats.first?.count == 2)
        #expect(abs((stats.first?.latitude ?? 0) - 12.979) < 0.0001)
    }
}

struct VetListTests {
    @Test(arguments: [("Kiran Nuclear Medicine & Pet Cet Centre", true), ("Apollo PET-CT Scan Centre", true), ("City PET Scan", true),
                      ("Dr. Paws", false), ("Pegasus Pet Care", false), ("Precise Pet Care & Diagnostics", false),
                      ("Pet Clinic", false), ("Cessna Lifeline Veterinary Hospital", false)])
    @MainActor func humanScanCentresAreNotVets(name: String, isScan: Bool) {
        #expect(LiveCareDirectory.isScanCentre(name) == isScan)
    }
}

struct ReminderTests {
    @Test @MainActor func aCourseStopsAskingWhenItEnds() {
        let now = Date.now
        func left(_ hours: Double, every: Double) -> Int {
            MedicationReminder.remindersLeft(until: now.addingTimeInterval(hours * 3600), every: every * 3600, now: now)
        }
        #expect(left(48, every: 12) == 4)
        #expect(left(5, every: 12) == 0)
        #expect(left(-5, every: 12) == 0)
        #expect(left(24 * 365, every: 4) == 20)
    }
}

struct LiveMovieTests {
    @Test(arguments: [(LivePhotoMovieProcessor.Tier.full, 720.0), (.tile, 360.0)])
    func moviesAreShrunkAndStayPortrait(tier: LivePhotoMovieProcessor.Tier, shortSide: Double) async throws {
        let source = try await Self.movie(width: 1080, height: 1440)
        defer { try? FileManager.default.removeItem(at: source) }
        let data = try #require(await LivePhotoMovieProcessor.transcodeSquare(
            input: source, photoDisplayTime: .zero, assetIdentifier: UUID().uuidString, tier: tier))
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mov")
        try data.write(to: output)
        defer { try? FileManager.default.removeItem(at: output) }
        let track = try #require(try await AVURLAsset(url: output).loadTracks(withMediaType: .video).first)
        let size = try await track.load(.naturalSize)
        #expect(abs(size.width - shortSide) < 1)
        #expect(abs(size.width / size.height - 0.75) < 0.01)
    }

    private static func movie(width: Int, height: Int, frames: Int = 20) async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<frames {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
            guard let buffer else { continue }
            CVPixelBufferLockBaseAddress(buffer, [])
            memset(CVPixelBufferGetBaseAddress(buffer), Int32(80 + frame * 5), CVPixelBufferGetDataSize(buffer))
            CVPixelBufferUnlockBaseAddress(buffer, [])
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 20))
        }
        input.markAsFinished()
        await writer.finishWriting()
        return url
    }
}

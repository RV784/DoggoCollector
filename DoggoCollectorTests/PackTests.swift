//
//  PackTests.swift
//  DoggoCollectorTests
//
//  Catching, galleries, handover, accounts and deleting.
//

import UIKit
import SwiftData
import Testing
@testable import DoggoCollector

@MainActor
struct CatchTests {
    private func burst(shots: Int = 3, breed: BreedResult? = nil, at location: CoarseLocation? = nil) -> CatchDraft {
        let captured = (0..<shots).map { _ in CameraViewModel.CapturedShot(image: TestImage.image(), jpeg: TestImage.jpeg()) }
        return CatchDraft(shots: captured, breed: breed, location: location)
    }

    @Test func aNewDogKeepsEveryShotWithTheLastAsCover() throws {
        let pack = try TestPack()
        let draft = burst(at: CoarseLocation(label: "Indiranagar", latitude: 12.978, longitude: 77.64))
        draft.name = "Momo"
        let dog = try #require(draft.commitAsNewDog(in: pack.context))
        #expect(dog.name == "Momo")
        #expect(dog.serialNumber == 1)
        #expect(dog.locationLabel == "Indiranagar")
        #expect(dog.sortedPhotos.count == 3)
        #expect(dog.sortedPhotos.filter(\.isCover).count == 1)
        #expect(dog.coverPhoto?.id == draft.shots.last?.id)
    }

    @Test func aBlankNameFallsBackAndABreedEditSticks() throws {
        let pack = try TestPack()
        let draft = burst(shots: 1, breed: BreedResult(breedName: "Pug", confidence: 0.9),
                          at: CoarseLocation(label: "A", latitude: 1, longitude: 1))
        draft.name = "   "
        draft.editBreed("Indie")
        let dog = try #require(draft.commitAsNewDog(in: pack.context))
        #expect(dog.name == "Buddy")
        #expect(dog.breedLabel == "Indie")
        #expect(dog.breedUserEdited)
    }

    @Test func addingToADogKeepsItsCoverAndName() throws {
        let pack = try TestPack()
        let dog = pack.dog("Pepper")
        let cover = pack.photo(on: dog, index: 0, cover: true)
        burst(shots: 2).commit(into: dog, in: pack.context)
        #expect(dog.name == "Pepper")
        #expect(dog.sortedPhotos.map(\.sortIndex) == [0, 1, 2])
        #expect(dog.coverPhoto?.id == cover.id)
        let dogs = try pack.count(CaughtDog.self)
        #expect(dogs == 1)
    }

    @Test func theLikeliestDogComesFirst() throws {
        let pack = try TestPack()
        let near = pack.dog("Near", breed: "Pug")
        near.classifiedBreedRaw = "Pug"
        let far = pack.dog("Far", latitude: 28.6, longitude: 77.2)
        let here = CoarseLocation(label: "Indiranagar", latitude: 12.978, longitude: 77.640)
        let ranked = burst(breed: BreedResult(breedName: "Pug", confidence: 0.9), at: here).rankedMatches(from: [far, near])
        #expect(ranked.first?.dog.name == "Near")
        #expect((ranked.first?.score ?? 0) > (ranked.last?.score ?? 0))
    }
}

@MainActor
struct GalleryTests {
    @Test func oldSinglePhotoDogsMoveToGalleriesOnce() async throws {
        let pack = try TestPack()
        let data = TestImage.jpeg()
        let dog = pack.dog(image: data)
        await GalleryMigration.run(dogs: [dog], context: pack.context)
        await GalleryMigration.run(dogs: [dog], context: pack.context)
        #expect(dog.sortedPhotos.count == 1)
        #expect(dog.coverPhoto?.imageData == data)
        #expect(dog.imageData == data)
    }

    @Test func oversizedPhotosAreShrunkAndNormalOnesLeftAlone() async throws {
        let pack = try TestPack()
        let dog = pack.dog()
        let big = pack.photo(on: dog, index: 0, cover: true, data: TestImage.jpeg(width: 3000, height: 4000))
        let small = pack.photo(on: dog, index: 1)
        let untouched = small.imageData
        await PhotoStoreRepair.run(dogs: [dog], context: pack.context)
        #expect(TestImage.longSide(of: big.imageData) <= 1440)
        #expect(small.imageData == untouched)
    }

    @Test func cameraPhotosKeepTheirShape() throws {
        let image = try #require(CameraViewModel.fullFrame(from: TestImage.jpeg(width: 3024, height: 4032)))
        #expect(max(image.size.width, image.size.height) <= 1440)
        #expect(abs(image.size.width / image.size.height - 0.75) < 0.01)
    }
}

@MainActor
struct HandoverTests {
    @Test func aHandedOverDogArrivesComplete() throws {
        let sender = try TestPack()
        let dog = sender.dog("Laddu", ward: true)
        dog.sex = "Female"
        dog.sterilization = .done
        dog.dietaryProfile = "No bones"
        dog.assignedClinicName = "Cessna"
        let medicine = sender.medicine(for: dog)
        sender.giveDose(of: medicine, to: dog)
        let record = MedicalRecord(recordType: "X-Ray", dog: dog)
        sender.context.insert(record)
        let file = MedicalAttachment(data: Data("scan".utf8), filename: "scan.pdf", isPDF: true, record: record)
        sender.context.insert(file)

        let sent = try JSONEncoder().encode(HandoverPackage(dog: dog))
        let package = try JSONDecoder().decode(HandoverPackage.self, from: sent)
        let receiver = try TestPack()
        receiver.dog("Existing")
        let arrived = try HandoverMaterializer.materialize(
            HandoverAcceptance(package: package, photoData: TestImage.jpeg(), movieData: nil, movieTileData: nil,
                               attachmentData: [HandoverPackage.assetFieldKey(for: file.id): file.data]),
            into: receiver.context)

        #expect(arrived.isActiveWard && arrived.receivedViaHandover)
        #expect(arrived.name == "Laddu" && arrived.serialNumber == 2)
        #expect(arrived.sex == "Female")
        #expect(arrived.sterilization == .done)
        #expect(arrived.dietaryProfile == "No bones")
        #expect(arrived.assignedClinicName == "Cessna")
        let theirs = try #require(arrived.medicationSchedules?.first)
        #expect(theirs.isCurrentlyGiven(in: arrived.careEntries ?? []))
        #expect(arrived.sortedMedicalRecords.first?.sortedAttachments.first?.data == Data("scan".utf8))
    }

    @Test func anInviteFromAnOlderVersionStillOpens() throws {
        let pack = try TestPack()
        var json = try #require(JSONSerialization.jsonObject(
            with: JSONEncoder().encode(HandoverPackage(dog: pack.dog(ward: true)))) as? [String: Any])
        json["sex"] = nil
        let data = try JSONSerialization.data(withJSONObject: json)
        let package = try JSONDecoder().decode(HandoverPackage.self, from: data)
        #expect(package.sex == nil)
    }
}

@MainActor
struct AccountTests {
    @Test func usernameIsTrimmedSavedAndNeverDoubled() throws {
        let pack = try TestPack()
        let account = UsernameAuthProvider(modelContext: pack.context)
        #expect(account.currentUsername == nil)
        try account.signUp(username: "   ")
        #expect(account.currentUsername == nil)
        try account.signUp(username: "  asha ")
        try account.signUp(username: "asha2")
        try account.updateUsername("asha3")
        #expect(account.currentUsername == "asha3")
        let profiles = try pack.count(UserProfile.self)
        #expect(profiles == 1)
        #expect(UsernameAuthProvider(modelContext: pack.context).currentUsername == "asha3")
    }

    @Test func twoSyncedProfilesBecomeOne() throws {
        let pack = try TestPack()
        pack.context.insert(UserProfile(username: "first"))
        pack.context.insert(UserProfile(username: "second"))
        _ = UsernameAuthProvider(modelContext: pack.context)
        let profiles = try pack.count(UserProfile.self)
        #expect(profiles == 1)
    }

    @Test func everyPledgeIsFreeForNow() {
        #expect(AppConfig.isEverythingFree)
        #expect(GuardianEntitlementStore().canPledge(currentWardCount: 50))
    }
}

/// What a public build must not contain.
struct ReleaseTests {
    @Test @MainActor func developerToolsAreOff() {
        #expect(!AppConfig.showsDeveloperTools)
    }
}

//
//  TestSupport.swift
//  DoggoCollectorTests
//
//  A throwaway in-memory pack for each test, so nothing here touches the
//  simulator's own dogs, iCloud or the server.
//

import SwiftData
import UIKit
@testable import DoggoCollector

@MainActor
struct TestPack {
    let container: ModelContainer
    var context: ModelContext { container.mainContext }

    init() throws {
        container = try ModelContainer(
            for: CaughtDog.self, UserProfile.self, CareEntry.self,
            MedicationSchedule.self, MedicalRecord.self, MedicalAttachment.self,
            DogPhoto.self, Poster.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
    }

    @discardableResult
    func dog(_ name: String = "Biscuit", ward: Bool = false, breed: String = "Indie mix",
             place: String = "Indiranagar", latitude: Double = 12.978, longitude: Double = 77.640,
             image: Data? = nil, serial: Int = 1) -> CaughtDog {
        let dog = CaughtDog(name: name, breedLabel: breed, traits: ["Gentle"], imageData: image,
                            locationLabel: place, latitude: latitude, longitude: longitude, serialNumber: serial)
        dog.isWard = ward
        if ward { dog.pledgedAt = .now }
        context.insert(dog)
        return dog
    }

    @discardableResult
    func photo(on dog: CaughtDog, index: Int, cover: Bool = false, data: Data = TestImage.jpeg()) -> DogPhoto {
        let photo = DogPhoto(imageData: data, isCover: cover, sortIndex: index, dog: dog)
        context.insert(photo)
        return photo
    }

    @discardableResult
    func medicine(for dog: CaughtDog, every hours: Int = 12, start: Date = .now, end: Date? = nil) -> MedicationSchedule {
        let schedule = MedicationSchedule(drugName: "Rimadyl", dosage: "1 tablet", frequencyHours: hours,
                                          startDate: start, endDate: end, dog: dog)
        context.insert(schedule)
        return schedule
    }

    func giveDose(of schedule: MedicationSchedule, to dog: CaughtDog, at time: Date = .now) {
        let entry = CareEntry(type: .medicated, timestamp: time, dog: dog)
        entry.scheduleId = schedule.id
        context.insert(entry)
    }

    func count<M: PersistentModel>(_ type: M.Type) throws -> Int {
        try context.fetchCount(FetchDescriptor<M>())
    }
}

enum TestImage {
    static func image(width: CGFloat = 480, height: CGFloat = 640, colour: UIColor = .brown) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
            colour.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    static func jpeg(width: CGFloat = 480, height: CGFloat = 640, colour: UIColor = .brown) -> Data {
        image(width: width, height: height, colour: colour).jpegData(compressionQuality: 0.85)!
    }

    static func longSide(of data: Data) -> CGFloat {
        guard let cg = UIImage(data: data)?.cgImage else { return 0 }
        return CGFloat(max(cg.width, cg.height))
    }
}

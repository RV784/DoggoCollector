//
//  DummyDogSeeder.swift
//  DoggoCollector
//
//  Developer affordance: fills the Pack with a set of fake catches so
//  layouts (grid, Guardian Wards carousel, Map pins, Past Wards) can be
//  exercised without catching real dogs. Reached from Settings' Developer
//  section, which only shows while `AppConfig.showsDeveloperTools` is on.
//
//  Dummy dogs carry a fixed UUID prefix so `removeAll` can find and delete
//  exactly them, never a real catch. Some dogs get a generated multi-photo
//  gallery (so the gallery hero cycling, mosaic, and photo viewer have
//  something to show); the rest stay photo-less so DoggoCardView's pastel
//  polka-dot placeholder is exercised too.
//

import Foundation
import SwiftData
import UIKit

enum DummyDogSeeder {
    /// Every dummy dog's id starts with this, so removal is exact.
    private static let idPrefix = "D066D066-0000-4000-8000-"

    private struct Spec {
        let name: String
        let breed: String
        let traits: [String]
        let location: String
        let lat: Double
        let lon: Double
        let daysAgo: Double
        var ward: WardStatus? = nil
        var sterilization: SterilizationStatus = .unknown
        var favorite = false
        /// Generated gallery photos; 0 = placeholder card.
        var photoCount = 0
    }

    private static let specs: [Spec] = [
        Spec(name: "Biscuit", breed: "Indie mix", traits: ["Zoomies", "Snack thief"], location: "Indiranagar", lat: 12.978, lon: 77.641, daysAgo: 0.2, ward: .active, sterilization: .done, favorite: true, photoCount: 8),
        Spec(name: "Mochi", breed: "Golden Retriever", traits: ["Gentle", "Tail wagger"], location: "Koramangala", lat: 12.935, lon: 77.624, daysAgo: 1, ward: .active, sterilization: .notYet, photoCount: 5),
        Spec(name: "Pepper", breed: "Beagle", traits: ["Nose to ground", "Chatty"], location: "HSR Layout", lat: 12.912, lon: 77.645, daysAgo: 2, ward: .active, photoCount: 3),
        Spec(name: "Noodle", breed: "Dachshund", traits: ["Low rider", "Brave"], location: "Jayanagar", lat: 12.925, lon: 77.583, daysAgo: 3, favorite: true, photoCount: 6),
        Spec(name: "Sunny", breed: "Labrador Retriever", traits: ["Water lover", "Goofy"], location: "Whitefield", lat: 12.970, lon: 77.750, daysAgo: 5, photoCount: 1),
        Spec(name: "Pickle", breed: "Pug", traits: ["Snorer", "Couch potato"], location: "Malleshwaram", lat: 13.003, lon: 77.570, daysAgo: 7),
        Spec(name: "Kaju", breed: "Indie mix", traits: ["Street smart", "Loyal"], location: "Indiranagar", lat: 12.972, lon: 77.638, daysAgo: 9, ward: .adopted, sterilization: .done, photoCount: 4),
        Spec(name: "Luna", breed: "Siberian Husky", traits: ["Dramatic", "Fluffy"], location: "Hebbal", lat: 13.035, lon: 77.597, daysAgo: 12, photoCount: 7),
        Spec(name: "Toffee", breed: "Cocker Spaniel", traits: ["Floppy ears", "Sweetheart"], location: "Koramangala", lat: 12.931, lon: 77.620, daysAgo: 15),
        Spec(name: "Bruno", breed: "German Shepherd", traits: ["Watchful", "Smart"], location: "Jayanagar", lat: 12.929, lon: 77.580, daysAgo: 20, photoCount: 2),
    ]

    static func isDummy(_ dog: CaughtDog) -> Bool {
        dog.id.uuidString.hasPrefix(idPrefix)
    }

    /// Inserts any dummy dogs not already present (idempotent).
    static func seed(in context: ModelContext) {
        let existing = (try? context.fetch(FetchDescriptor<CaughtDog>())) ?? []
        let existingIDs = Set(existing.map(\.id))
        var serial = existing.count

        for (index, spec) in specs.enumerated() {
            let id = UUID(uuidString: idPrefix + String(format: "%012d", index + 1))!
            if existingIDs.contains(id) {
                // Backfill galleries onto dummies seeded before photos existed.
                if let dog = existing.first(where: { $0.id == id }), (dog.photos ?? []).isEmpty {
                    addPhotos(to: dog, spec: spec, seed: index, in: context)
                }
                continue
            }
            serial += 1

            let caughtAt = Date.now.addingTimeInterval(-spec.daysAgo * 86_400)
            let dog = CaughtDog(
                id: id,
                name: spec.name,
                breedLabel: spec.breed,
                traits: spec.traits,
                imageData: nil,
                caughtAt: caughtAt,
                locationLabel: spec.location,
                latitude: spec.lat,
                longitude: spec.lon,
                serialNumber: serial,
                isFavorite: spec.favorite
            )
            context.insert(dog)
            addPhotos(to: dog, spec: spec, seed: index, in: context)

            if let ward = spec.ward {
                dog.isWard = true
                dog.pledgedAt = caughtAt.addingTimeInterval(3_600)
                dog.wardStatusRaw = ward.rawValue
                dog.sterilizationRaw = spec.sterilization.rawValue
                dog.dietaryProfile = "Rice & curd, no chicken bones"
                dog.behavioralQuirks = "Shy around bikes"
                context.insert(CareEntry(type: .fed, timestamp: .now.addingTimeInterval(-7_200), dog: dog))
                context.insert(CareEntry(type: .vaccinated, note: "Anti-rabies", timestamp: caughtAt, dog: dog))
            }
        }
        try? context.save()
    }

    private static func addPhotos(to dog: CaughtDog, spec: Spec, seed: Int, in context: ModelContext) {
        guard spec.photoCount > 0 else { return }
        for i in 0..<spec.photoCount {
            guard let data = makePhoto(seed: seed * 17 + i) else { continue }
            // Spread photos between the catch date and now, oldest first.
            let span = max(spec.daysAgo * 86_400, 3_600)
            let taken = dog.caughtAt.addingTimeInterval(span * Double(i) / Double(spec.photoCount))
            let photo = DogPhoto(imageData: data, dateTaken: taken, isCover: i == 0, sortIndex: i, dog: dog)
            context.insert(photo)
            if i == 0 { dog.imageData = data }
        }
    }

    private static let palettes: [(UIColor, UIColor)] = [
        (UIColor(red: 0.96, green: 0.65, blue: 0.14, alpha: 1), UIColor(red: 0.99, green: 0.94, blue: 0.86, alpha: 1)),
        (UIColor(red: 0.72, green: 0.88, blue: 0.92, alpha: 1), UIColor(red: 0.80, green: 0.91, blue: 0.75, alpha: 1)),
        (UIColor(red: 0.97, green: 0.81, blue: 0.76, alpha: 1), UIColor(red: 0.84, green: 0.80, blue: 0.94, alpha: 1)),
        (UIColor(red: 0.96, green: 0.89, blue: 0.66, alpha: 1), UIColor(red: 0.96, green: 0.65, blue: 0.14, alpha: 1)),
        (UIColor(red: 0.80, green: 0.91, blue: 0.75, alpha: 1), UIColor(red: 0.72, green: 0.88, blue: 0.92, alpha: 1)),
        (UIColor(red: 0.84, green: 0.80, blue: 0.94, alpha: 1), UIColor(red: 0.97, green: 0.81, blue: 0.76, alpha: 1)),
    ]
    private static let dogGlyphs = ["🐕", "🐶", "🦮", "🐕‍🦺", "🐩"]
    private static let props = ["🎾", "🦴", "🌼", "🍂", "☀️", "🌳", "💧", "🧣"]

    /// A 900px square "photo": gradient ground, a big dog glyph at a
    /// varied size/position/tilt, and a small prop. Rendered at scale 1 so
    /// the bytes stay small (the ~82MP-photo lesson, decision #19).
    private static func makePhoto(seed: Int) -> Data? {
        var rng = SeededGenerator(seed: seed)
        let side: CGFloat = 900
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let (top, bottom) = palettes[Int.random(in: 0..<palettes.count, using: &rng)]
        let dogGlyph = dogGlyphs[Int.random(in: 0..<dogGlyphs.count, using: &rng)]
        let prop = props[Int.random(in: 0..<props.count, using: &rng)]
        let dogSize = CGFloat.random(in: 380...560, using: &rng)
        let dx = CGFloat.random(in: -140...140, using: &rng)
        let dy = CGFloat.random(in: -60...120, using: &rng)
        let tilt = CGFloat.random(in: -0.25...0.25, using: &rng)
        let flip = Bool.random(using: &rng)

        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { ctx in
            let cg = ctx.cgContext
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                      colors: [top.cgColor, bottom.cgColor] as CFArray,
                                      locations: [0, 1])!
            cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: side), options: [])

            // Soft ground shadow + sun disc for a little depth.
            UIColor.white.withAlphaComponent(0.35).setFill()
            cg.fillEllipse(in: CGRect(x: side * 0.68, y: side * 0.06, width: 180, height: 180))
            UIColor.black.withAlphaComponent(0.08).setFill()
            cg.fillEllipse(in: CGRect(x: side / 2 + dx - dogSize * 0.4, y: side * 0.78 + dy * 0.3,
                                      width: dogSize * 0.8, height: 70))

            func draw(_ glyph: String, size: CGFloat, center: CGPoint, rotation: CGFloat, mirrored: Bool) {
                let attr = NSAttributedString(string: glyph, attributes: [.font: UIFont.systemFont(ofSize: size)])
                let box = attr.size()
                cg.saveGState()
                cg.translateBy(x: center.x, y: center.y)
                cg.rotate(by: rotation)
                if mirrored { cg.scaleBy(x: -1, y: 1) }
                attr.draw(at: CGPoint(x: -box.width / 2, y: -box.height / 2))
                cg.restoreGState()
            }
            draw(dogGlyph, size: dogSize, center: CGPoint(x: side / 2 + dx, y: side / 2 + dy),
                 rotation: tilt, mirrored: flip)
            draw(prop, size: 150, center: CGPoint(x: dx > 0 ? side * 0.18 : side * 0.82, y: side * 0.8),
                 rotation: -tilt, mirrored: false)
        }
        return image.jpegData(compressionQuality: 0.8)
    }

    /// Deletes only the dummy dogs (children cascade).
    static func removeAll(in context: ModelContext) {
        let all = (try? context.fetch(FetchDescriptor<CaughtDog>())) ?? []
        for dog in all where isDummy(dog) {
            MedicationReminder.cancelAll(for: dog)
            context.delete(dog)
        }
        try? context.save()
    }
}

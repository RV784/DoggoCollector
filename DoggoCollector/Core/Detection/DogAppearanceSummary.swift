//
//  DogAppearanceSummary.swift
//  DoggoCollector
//
//  Combines Vision's per-photo reads (DogAppearanceAnalyzer) into one honest
//  description of the dog. A detail only counts when it holds up across the
//  photos: "white chest" seen in 5 of 6 photos is a fact worth printing; seen
//  once, it's a shadow. Anything weaker than that stays off the poster.
//
//  Coat length and size have no Vision API, so they come only from a
//  confident breed (the user's own correction wins, then the classifier's
//  majority across the photos) via the table in `BreedLooks`. An Indie mix
//  gets neither — a guess there would be exactly the confidently-wrong detail
//  the Poster Maker refuses to print.
//

import Foundation

struct DogAppearanceSummary: Equatable {
    var photosRead = 0
    /// "Tan & white coat"
    var coat: String?
    /// "white chest", "white paws", "black muzzle"…
    var markings: [String] = []
    /// "ears up" / "floppy ears" / "one ear up"
    var ears: String?
    /// "curly tail" / "tail held high"
    var tail: String?
    /// "Red collar" — a hint, only ever offered as a switched-off suggestion.
    var collar: String?
    /// "Long coat" — from a confident breed only.
    var coatLength: String?
    /// "Large build" — from a confident breed only.
    var size: String?

    var isEmpty: Bool { coat == nil && markings.isEmpty && ears == nil && tail == nil }

    /// The Missing poster's LOOK FOR line, e.g.
    /// "Tan & white coat, white chest & paws, ears up, curly tail".
    var descriptorLine: String {
        let parts = [coat, markingsPhrase, ears, tail].compactMap { $0 }
        // Two short lines at most: drop the least telling details first.
        var kept = parts
        while kept.count > 1, kept.joined(separator: ", ").count > 64 { kept.removeLast() }
        return kept.joined(separator: ", ").capitalizedFirstOnly
    }

    /// What Scout ticks off in the ceremony, most telling first.
    var readings: [String] {
        var out = [coat, markingsPhrase, ears, tail, size, coatLength].compactMap { $0 }
        if let collar { out.append("Maybe a \(collar.lowercased())") }
        return Array(out.prefix(5)).map(\.capitalizedFirstOnly)
    }

    /// "white chest & paws", "white chest, black muzzle".
    private var markingsPhrase: String? {
        guard !markings.isEmpty else { return nil }
        var items = markings
        // "white chest" + "white paws" read better as one.
        if let chest = items.firstIndex(of: "white chest"), let paws = items.firstIndex(of: "white paws") {
            items[chest] = "white chest & paws"
            items.remove(at: paws)
        }
        return items.prefix(2).joined(separator: ", ")
    }

    // MARK: - Building

    static func make(from reads: [PhotoAppearance], dog: CaughtDog) -> DogAppearanceSummary {
        var summary = DogAppearanceSummary()
        let valid = reads.filter(\.maskFound)
        summary.photosRead = valid.count

        if !valid.isEmpty {
            summary.readCoat(valid)
        }
        summary.readBreedLooks(reads, dog: dog)
        return summary
    }

    private mutating func readCoat(_ reads: [PhotoAppearance]) {
        let n = reads.count
        // One photo is all there is for some dogs — then it has to do. Two or
        // more photos must agree.
        let minAgreeing = n >= 2 ? 2 : 1

        // Colour families, averaged over the photos.
        var shareSum: [String: Double] = [:]
        for read in reads { for (family, share) in read.families { shareSum[family, default: 0] += share } }
        let families = shareSum
            .map { (family: $0.key, share: $0.value / Double(n)) }
            .filter { $0.share >= 0.14 }
            .sorted { $0.share > $1.share }
            .prefix(3)
            .map(\.family)
        guard let main = families.first else { return }

        func name(of family: String) -> String {
            let votes = reads.compactMap { $0.familyNames[family] }
            return Self.majority(votes)?.value ?? family
        }
        let names = families.map(name(of:))
        switch names.count {
        case 1: coat = "\(names[0]) coat"
        case 2: coat = "\(names[0]) & \(names[1]) coat"
        default: coat = "\(names[0]), \(names[1]) & \(names[2]) coat"
        }

        /// The landmark's agreed colour family, if the photos agree.
        func region(_ key: String) -> String? {
            let votes = reads.compactMap { $0.regions[key] }
            guard let top = Self.majority(votes), top.count >= minAgreeing,
                  Double(top.count) / Double(votes.count) >= 0.6 else { return nil }
            return top.value
        }

        if main != "light" {
            if region("chest") == "light" { markings.append("white chest") }
            let pawReads = reads.filter { $0.pawsSeen >= 2 }
            let lightPawReads = pawReads.filter { $0.lightPaws * 2 >= $0.pawsSeen }
            if lightPawReads.count >= minAgreeing,
               Double(lightPawReads.count) / Double(max(pawReads.count, 1)) >= 0.6 {
                markings.append("white paws")
            }
            if region("face") == "light" { markings.append("white face") }
            if region("tailTip") == "light" { markings.append("white tail tip") }
        }
        if main != "black" {
            if region("muzzle") == "black" { markings.append("black muzzle") }
            if region("ears") == "black" { markings.append("black ears") }
        }
        if main == "black", region("muzzle") == "light" { markings.append("white muzzle") }

        if let top = Self.majority(reads.compactMap(\.ears)), top.count >= minAgreeing,
           Double(top.count) / Double(reads.compactMap(\.ears).count) >= 0.6 {
            switch top.value {
            case "up": ears = "ears up"
            case "floppy": ears = "floppy ears"
            default: ears = "one ear up"
            }
        }
        if let top = Self.majority(reads.compactMap(\.tail)), top.count >= minAgreeing,
           Double(top.count) / Double(reads.compactMap(\.tail).count) >= 0.6 {
            // A tail held down or out straight doesn't help anyone spot a dog.
            switch top.value {
            case "curled": tail = "curly tail"
            case "up": tail = "tail held high"
            default: break
            }
        }

        let collarVotes = reads.compactMap(\.collarColour)
        if let top = Self.majority(collarVotes), Double(top.count) >= max(1, (Double(n) * 0.3).rounded(.up)) {
            collar = "\(top.value.capitalizedFirstOnly) collar"
        } else if reads.contains(where: { $0.leash >= 0.5 }) {
            collar = "Collar or leash"
        }
    }

    private mutating func readBreedLooks(_ reads: [PhotoAppearance], dog: CaughtDog) {
        let breed: String? = {
            // A person's correction beats any model.
            if dog.breedUserEdited { return dog.breedLabel }
            let classified = reads.compactMap { r in r.breed.map { (breed: $0, confidence: r.breedConfidence) } }
            if !classified.isEmpty {
                guard let top = Self.majority(classified.map(\.breed)),
                      top.value != "mixed_or_uncertain",
                      Double(top.count) / Double(classified.count) >= 0.5 else { return nil }
                let confidences = classified.filter { $0.breed == top.value }.map(\.confidence)
                let average = confidences.reduce(0, +) / Double(confidences.count)
                guard average >= 0.65, top.count >= min(2, classified.count) else { return nil }
                return top.value
            }
            return dog.isBreedConfident ? dog.classifiedBreedRaw : nil
        }()
        guard let breed, let looks = BreedLooks.table[breed] else { return }
        coatLength = looks.coat
        size = looks.size
    }

    private static func majority(_ values: [String]) -> (value: String, count: Int)? {
        var counts: [String: Int] = [:]
        for v in values { counts[v, default: 0] += 1 }
        return counts.max { $0.value < $1.value }.map { ($0.key, $0.value) }
    }
}

/// Reads a gallery photo once and keeps the result on the photo, so later
/// posters only read photos added since.
enum DogAppearance {
    static func read(_ photo: DogPhoto) async -> PhotoAppearance? {
        if let data = photo.appearanceData,
           let cached = try? JSONDecoder().decode(PhotoAppearance.self, from: data),
           cached.version == PhotoAppearance.currentVersion {
            return cached
        }
        let imageData = photo.imageData
        guard let read = await Task.detached(priority: .userInitiated, operation: {
            DogAppearanceAnalyzer.read(imageData)
        }).value else { return nil }

        var appearance = read.appearance
        // Only a real dog read is worth a breed guess, and worth keeping. A
        // miss isn't stored, so it's retried next time (the Simulator, for
        // one, never finds a subject).
        guard appearance.maskFound else { return appearance }
        if let breed = await CoreMLBreedClassifier().classify(read.image) {
            appearance.breed = breed.breedName
            appearance.breedConfidence = breed.confidence
        }
        photo.appearanceData = try? JSONEncoder().encode(appearance)
        return appearance
    }
}

private extension String {
    /// Capitalises the first letter only ("tan & white coat" → "Tan & white coat").
    var capitalizedFirstOnly: String { prefix(1).uppercased() + dropFirst() }
}

/// Coat type and build for each breed the classifier knows, by its exact
/// labels. Coat length has no Vision API, so a confident breed is the only
/// honest source for it.
enum BreedLooks {
    struct Looks { let coat: String?; let size: String? }

    static let table: [String: Looks] = {
        var coat: [String: String] = [:]
        func set(_ value: String, _ breeds: [String]) { for b in breeds { coat[b] = value } }
        set("Long coat", ["Afghan Hound", "Bernese Mountain Dog", "Blenheim Spaniel", "Borzoi", "Briard",
                          "Clumber", "Cocker Spaniel", "Collie", "English Setter", "Flat Coated Retriever",
                          "Golden Retriever", "Gordon Setter", "Great Pyrenees", "Groenendael", "Irish Setter",
                          "Japanese Spaniel", "Kuvasz", "Leonberg", "Lhasa", "Maltese Dog", "Newfoundland",
                          "Old English Sheepdog", "Papillon", "Pekinese", "Saluki", "Shetland Sheepdog",
                          "Shih Tzu", "Silky Terrier", "Soft Coated Wheaten Terrier", "Sussex Spaniel",
                          "Tibetan Mastiff", "Tibetan Terrier", "Yorkshire Terrier", "English Springer",
                          "Welsh Springer Spaniel", "Komondor"])
        set("Thick, fluffy coat", ["Chow", "Eskimo Dog", "Keeshond", "Malamute", "Norwegian Elkhound",
                                   "Pomeranian", "Samoyed", "Siberian Husky"])
        set("Curly coat", ["Bedlington Terrier", "Curly Coated Retriever", "Irish Water Spaniel",
                           "Kerry Blue Terrier", "Miniature Poodle", "Standard Poodle", "Toy Poodle"])
        set("Wiry coat", ["Affenpinscher", "Airedale", "Australian Terrier", "Border Terrier",
                          "Bouvier Des Flandres", "Brabancon Griffon", "Cairn", "Dandie Dinmont",
                          "Giant Schnauzer", "Irish Terrier", "Irish Wolfhound", "Lakeland Terrier",
                          "Miniature Schnauzer", "Norfolk Terrier", "Norwich Terrier", "Otterhound",
                          "Scotch Terrier", "Scottish Deerhound", "Sealyham Terrier", "Standard Schnauzer",
                          "West Highland White Terrier", "Wire Haired Fox Terrier"])
        set("Medium-length coat", ["Border Collie", "Brittany Spaniel", "Cardigan", "Chesapeake Bay Retriever",
                                   "German Shepherd", "Pembroke", "Saint Bernard", "Schipperke"])
        set("Short coat", ["African Hunting Dog", "American Staffordshire Terrier", "Appenzeller", "Basenji",
                           "Basset", "Beagle", "Black And Tan Coonhound", "Bloodhound", "Bluetick", "Boston Bull",
                           "Boxer", "Bull Mastiff", "Chihuahua", "Dhole", "Dingo", "Doberman", "English Foxhound",
                           "Entlebucher", "French Bulldog", "German Short Haired Pointer", "Great Dane",
                           "Greater Swiss Mountain Dog", "Ibizan Hound", "Italian Greyhound", "Kelpie",
                           "Labrador Retriever", "Malinois", "Miniature Pinscher", "Pug", "Redbone",
                           "Rhodesian Ridgeback", "Rottweiler", "Staffordshire Bullterrier", "Toy Terrier",
                           "Vizsla", "Walker Hound", "Weimaraner", "Whippet"])
        set("Hairless", ["Mexican Hairless"])

        var size: [String: String] = [:]
        func setSize(_ value: String, _ breeds: [String]) { for b in breeds { size[b] = value } }
        setSize("Small build", ["Affenpinscher", "Australian Terrier", "Blenheim Spaniel", "Border Terrier",
                                "Boston Bull", "Brabancon Griffon", "Cairn", "Cardigan", "Chihuahua",
                                "Dandie Dinmont", "French Bulldog", "Italian Greyhound", "Japanese Spaniel",
                                "Lakeland Terrier", "Lhasa", "Maltese Dog", "Miniature Pinscher",
                                "Miniature Poodle", "Miniature Schnauzer", "Norfolk Terrier", "Norwich Terrier",
                                "Papillon", "Pekinese", "Pembroke", "Pomeranian", "Pug", "Schipperke",
                                "Scotch Terrier", "Sealyham Terrier", "Shih Tzu", "Silky Terrier", "Toy Poodle",
                                "Toy Terrier", "West Highland White Terrier", "Wire Haired Fox Terrier",
                                "Yorkshire Terrier"])
        setSize("Large build", ["Afghan Hound", "Airedale", "Bernese Mountain Dog", "Black And Tan Coonhound",
                                "Bloodhound", "Bluetick", "Borzoi", "Bouvier Des Flandres", "Boxer", "Briard",
                                "Bull Mastiff", "Chesapeake Bay Retriever", "Collie", "Curly Coated Retriever",
                                "Doberman", "English Foxhound", "English Setter", "Flat Coated Retriever",
                                "German Shepherd", "German Short Haired Pointer", "Giant Schnauzer",
                                "Golden Retriever", "Gordon Setter", "Greater Swiss Mountain Dog", "Groenendael",
                                "Ibizan Hound", "Irish Setter", "Komondor", "Kuvasz", "Labrador Retriever",
                                "Malamute", "Malinois", "Old English Sheepdog", "Otterhound", "Redbone",
                                "Rhodesian Ridgeback", "Rottweiler", "Saluki", "Standard Poodle", "Walker Hound",
                                "Weimaraner"])
        setSize("Very large build", ["Great Dane", "Great Pyrenees", "Irish Wolfhound", "Leonberg",
                                     "Newfoundland", "Saint Bernard", "Scottish Deerhound", "Tibetan Mastiff"])
        // Everything else the classifier knows is medium — except the wild
        // canids (dhole, dingo, African hunting dog), left without a size.
        let wild: Set<String> = ["Dhole", "Dingo", "African Hunting Dog", "Mexican Hairless"]

        var table: [String: Looks] = [:]
        for breed in Set(coat.keys).union(size.keys) {
            table[breed] = Looks(coat: coat[breed],
                                 size: size[breed] ?? (wild.contains(breed) ? nil : "Medium build"))
        }
        return table
    }()
}

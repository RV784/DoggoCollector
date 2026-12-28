//
//  DogAppearanceSummary.swift
//  DoggoCollector
//
//  Combines what was read off each photo into one honest description of the
//  dog. Two readers feed it: Apple's on-device model for the clearest few
//  photos (DogPhotoModelReader), and Vision (DogAppearanceAnalyzer) for any
//  photo the model hasn't answered, or all of them where there's no model.
//
//  Only three things are filled in without asking: coat colours, ears and a
//  collar. A coat colour counts only when more than one photo shows it (or the
//  dog has just one photo); seen once, it may be a shadow. Everything weaker
//  — markings, a curly tail, a collar the photos disagree on — becomes a
//  suggestion the owner taps to add. Cut or notched ears are never mentioned:
//  nothing here can read them.
//
//  Coat length and size come only from a confident breed (the user's own
//  correction wins, then the classifier's majority across the photos) via the
//  table in `BreedLooks`. An Indie mix gets neither.
//

import Foundation

struct DogAppearanceSummary: Equatable {
    /// "Tan & white coat"
    var coat: String?
    /// "ears up" / "floppy ears" / "one ear up"
    var ears: String?
    /// "wears a collar" / "wears a harness". Apple's model only.
    var collar: String?
    /// "white chest", "white paws", "curly tail"… For the owner to confirm.
    var suggestions: [String] = []
    /// "Long coat" — from a confident breed only.
    var coatLength: String?
    /// "Large build" — from a confident breed only.
    var size: String?
    /// Who read the photos: "model", "vision", "mixed", or "" for nobody.
    var source = ""

    /// The Missing poster's LOOK FOR line, e.g. "Tan & white coat, ears up".
    var descriptorLine: String {
        [coat, ears].compactMap { $0 }.joined(separator: ", ").capitalizedFirstOnly
    }

    /// What Scout ticks off in the ceremony. A suggestion is still a question.
    var readings: [String] {
        let known = [coat, ears, collar, size, coatLength].compactMap { $0 }
        return Array((known + suggestions.map { $0 + "?" }).prefix(5)).map(\.capitalizedFirstOnly)
    }

    // MARK: - Choosing photos for the model

    /// The model takes seconds per photo, so it's asked about this many.
    static let photosToAsk = 4

    /// Where the clearest photos are in `reads`, best first: the dog large in
    /// the frame, and sharp. A photo where Vision found nothing is left out:
    /// asked about a picture with no dog, the model describes one anyway.
    static func clearest(_ reads: [PhotoAppearance]) -> [Int] {
        let sharpest = max(reads.map(\.sharpness).max() ?? 0, 1)
        func score(_ read: PhotoAppearance) -> Double {
            // Past half the frame, bigger isn't clearer, just closer.
            min(read.dogShare, 0.5) * (read.sharpness / sharpest).squareRoot()
        }
        #if targetEnvironment(simulator)
        // Vision finds nothing in any photo here, so it can't tell.
        let withDog = Array(reads.indices)
        #else
        let withDog = reads.indices.filter { reads[$0].dogShare > 0 }
        #endif
        let ranked = withDog.sorted { a, b in
            let sa = score(reads[a]), sb = score(reads[b])
            return sa == sb ? a < b : sa > sb
        }
        return Array(ranked.prefix(photosToAsk))
    }

    // MARK: - Building

    /// `photoCount` is how many photos the dog has, read or not.
    static func make(from reads: [PhotoAppearance], photoCount: Int, dog: CaughtDog) -> DogAppearanceSummary {
        var summary = DogAppearanceSummary()
        let answers = reads.compactMap(\.model)
        let looks: [Look]
        if answers.isEmpty {
            looks = reads.compactMap { Look(vision: $0) }
            summary.source = looks.isEmpty ? "" : "vision"
        } else {
            // The model's answers, with Vision standing in for any of the
            // chosen photos it hasn't answered.
            let chosen = Set(clearest(reads))
            let stoodIn = reads.indices
                .filter { chosen.contains($0) && reads[$0].model == nil }
                .compactMap { Look(vision: reads[$0]) }
            looks = answers.map { Look(model: $0) } + stoodIn
            summary.source = stoodIn.isEmpty ? "model" : "mixed"
        }

        let agreeing = photoCount > 1 ? 2 : 1
        let main = summary.readCoat(looks, agreeing: agreeing)
        summary.ears = agreed(looks.compactMap(\.ears), atLeast: agreeing)
        if answers.isEmpty {
            summary.suggestions = visionSuggestions(reads.filter(\.maskFound), main: main, agreeing: agreeing)
        } else {
            summary.suggestions = modelSuggestions(answers, main: main, agreeing: agreeing)
            summary.readCollar(answers)
        }
        summary.readBreedLooks(reads, dog: dog)
        return summary
    }

    /// One photo's coat and ears, whichever reader they came from.
    private struct Look {
        /// Colour family → how much of the dog it covers, 0…1.
        var shares: [String: Double] = [:]
        /// The specific name in each family ("light" → "cream").
        var names: [String: String] = [:]
        var ears: String?

        init?(vision read: PhotoAppearance) {
            guard read.maskFound else { return nil }
            shares = read.families
            names = read.familyNames
            ears = read.ears.map { ["up": "ears up", "floppy": "floppy ears"][$0] ?? "one ear up" }
        }

        init(model read: DogPhotoModelRead) {
            // The model lists colours biggest first but not how big.
            let sizes = [[1], [0.65, 0.35], [0.5, 0.3, 0.2]][min(max(read.colours.count, 1), 3) - 1]
            for (colour, size) in zip(read.colours, sizes) {
                let (name, family) = Self.words[colour] ?? (colour, colour)
                shares[family, default: 0] += size
                if names[family] == nil { names[family] = name }
            }
            ears = ["upright": "ears up", "folded or floppy": "floppy ears"][read.ears]
        }

        /// The model's colour words → what a poster says, and Vision's families.
        private static let words: [String: (name: String, family: String)] = [
            "black": ("black", "black"), "grey": ("grey", "grey"),
            "white": ("white", "light"), "cream": ("cream", "light"),
            "tan": ("tan", "warm"), "brown": ("brown", "warm"),
            "darkBrown": ("dark brown", "warm"), "ginger": ("ginger", "warm")
        ]
    }

    /// A colour covering less than this isn't there; it's a shadow or an edge.
    private static let smallestShare = 0.14

    /// Fills in the coat, and returns its main colour family.
    private mutating func readCoat(_ looks: [Look], agreeing: Int) -> String? {
        guard !looks.isEmpty else { return nil }
        let found = Set(looks.flatMap(\.shares.keys)).compactMap { family -> (family: String, share: Double)? in
            let shares = looks.map { $0.shares[family] ?? 0 }
            let average = shares.reduce(0, +) / Double(looks.count)
            guard shares.filter({ $0 >= Self.smallestShare }).count >= agreeing,
                  average >= Self.smallestShare else { return nil }
            return (family, average)
        }
        .sorted { $0.share == $1.share ? $0.family < $1.family : $0.share > $1.share }
        .prefix(3)
        guard let main = found.first?.family else { return nil }

        let names = found.map { colour in
            Self.majority(looks.compactMap { $0.names[colour.family] })?.value ?? colour.family
        }
        switch names.count {
        case 1: coat = "\(names[0]) coat"
        case 2: coat = "\(names[0]) & \(names[1]) coat"
        default: coat = "\(names[0]), \(names[1]) & \(names[2]) coat"
        }
        return main
    }

    /// A collar comes and goes, so it's only stated when more photos show one
    /// than show a bare neck. Otherwise the owner is asked.
    private mutating func readCollar(_ answers: [DogPhotoModelRead]) {
        let necks = answers.map(\.neck)
        let worn = necks.filter { $0 == "collar" || $0 == "harness" }
        if let kind = Self.majority(worn)?.value {
            let phrase = "wears a \(kind)"
            if worn.count > necks.filter({ $0 == "bare neck" }).count { collar = phrase } else { suggestions.append(phrase) }
        } else if necks.contains("rope or leash") {
            suggestions.append("wears a collar")
        }
    }

    // MARK: - Suggestions

    private static func modelSuggestions(_ answers: [DogPhotoModelRead], main: String?, agreeing: Int) -> [String] {
        var votes: [String: Int] = [:]
        for answer in answers { for mark in Set(answer.marks) { votes[mark, default: 0] += 1 } }
        // It sometimes calls the same muzzle white and dark. Keep the one more
        // photos show, or neither.
        let white = votes["whiteMuzzle"] ?? 0, dark = votes["darkMuzzle"] ?? 0
        if white <= dark { votes["whiteMuzzle"] = nil }
        if dark <= white { votes["darkMuzzle"] = nil }

        let phrases: [(mark: String, phrase: String, pointlessOn: String)] = [
            ("whiteChest", "white chest", "light"), ("whitePaws", "white paws", "light"),
            ("whiteStripeOnFace", "white stripe on face", "light"), ("whiteMuzzle", "white muzzle", "light"),
            ("darkMuzzle", "dark muzzle", "black"), ("whiteTailTip", "white tail tip", "light"),
            ("darkBack", "dark back", "black"), ("largePatches", "large patches", "")
        ]
        var out = phrases.enumerated()
            .filter { votes[$0.element.mark] != nil && $0.element.pointlessOn != main }
            .sorted { a, b in
                let va = votes[a.element.mark] ?? 0, vb = votes[b.element.mark] ?? 0
                return va == vb ? a.offset < b.offset : va > vb
            }
            .prefix(4).map(\.element.phrase)
        let tails = answers.map(\.tail).filter { $0 != "not in the photo" }
        if agreed(tails, atLeast: agreeing) == "curled up" { out.append("curly tail") }
        return out
    }

    private static func visionSuggestions(_ reads: [PhotoAppearance], main: String?, agreeing: Int) -> [String] {
        guard let main else { return [] }
        var out: [String] = []
        /// The landmark's agreed colour family, if the photos agree.
        func region(_ key: String) -> String? { agreed(reads.compactMap { $0.regions[key] }, atLeast: agreeing) }

        if main != "light" {
            if region("chest") == "light" { out.append("white chest") }
            let pawReads = reads.filter { $0.pawsSeen >= 2 }
            let lightPawReads = pawReads.filter { $0.lightPaws * 2 >= $0.pawsSeen }
            if lightPawReads.count >= agreeing,
               Double(lightPawReads.count) / Double(max(pawReads.count, 1)) >= 0.6 {
                out.append("white paws")
            }
            if region("face") == "light" { out.append("white face") }
            if region("tailTip") == "light" { out.append("white tail tip") }
        }
        if main != "black" {
            if region("muzzle") == "black" { out.append("black muzzle") }
            if region("ears") == "black" { out.append("black ears") }
        }
        if main == "black", region("muzzle") == "light" { out.append("white muzzle") }
        out = Array(out.prefix(4))

        // A tail held down or out straight doesn't help anyone spot a dog.
        switch agreed(reads.compactMap(\.tail), atLeast: agreeing) {
        case "curled": out.append("curly tail")
        case "up": out.append("tail held high")
        default: break
        }

        let collars = reads.compactMap(\.collarColour)
        if let top = majority(collars), Double(top.count) >= max(1, (Double(reads.count) * 0.3).rounded(.up)) {
            out.append("wears a \(top.value) collar")
        } else if reads.contains(where: { $0.leash >= 0.5 }) {
            out.append("wears a collar")
        }
        return out
    }

    // MARK: - Breed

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

    // MARK: - Votes

    private static func majority(_ values: [String]) -> (value: String, count: Int)? {
        var counts: [String: Int] = [:]
        for v in values { counts[v, default: 0] += 1 }
        // A tie goes to the earlier photo, not to dictionary order, so the
        // same photos always give the same poster.
        return values.reduce(nil as (value: String, count: Int)?) { best, v in
            let count = counts[v] ?? 0
            return count > (best?.count ?? 0) ? (v, count) : best
        }
    }

    /// What the photos agree on: enough of them, and at least 60% of those
    /// that show it at all.
    private static func agreed(_ values: [String], atLeast: Int) -> String? {
        guard let top = majority(values), top.count >= atLeast,
              Double(top.count) / Double(values.count) >= 0.6 else { return nil }
        return top.value
    }
}

/// Reads a gallery photo once and keeps the result on the photo, so later
/// posters only read photos added since.
enum DogAppearance {
    private static func stored(on photo: DogPhoto) -> PhotoAppearance? {
        photo.appearanceData
            .flatMap { try? JSONDecoder().decode(PhotoAppearance.self, from: $0) }
            .flatMap { $0.version == PhotoAppearance.currentVersion ? $0 : nil }
    }

    /// Vision's read of a photo: quick, and works on every iPhone.
    static func read(_ photo: DogPhoto) async -> PhotoAppearance? {
        let kept = stored(on: photo)
        if let kept, kept.maskFound { return kept }
        let imageData = photo.imageData
        guard let read = await Task.detached(priority: .userInitiated, operation: {
            DogAppearanceAnalyzer.read(imageData)
        }).value else { return kept }

        var appearance = read.appearance
        // The model may have answered where Vision found no dog.
        appearance.model = kept?.model
        appearance.modelDeclined = kept?.modelDeclined ?? false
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

    /// Adds Apple's on-device model's answer to Vision's read, and keeps both.
    /// Nil when there's nothing new: already asked, or it couldn't answer.
    static func askModel(about photo: DogPhoto, read: PhotoAppearance) async -> PhotoAppearance? {
        guard read.model == nil, !read.modelDeclined else { return nil }
        var updated = read
        switch await DogPhotoModelReader.read(photo.imageData) {
        case .answered(let answer): updated.model = answer
        case .declined: updated.modelDeclined = true
        case .failed: return nil
        }
        photo.appearanceData = try? JSONEncoder().encode(updated)
        return updated
    }
}

extension String {
    /// Capitalises the first letter only ("tan & white coat" → "Tan & white coat").
    nonisolated var capitalizedFirstOnly: String { prefix(1).uppercased() + dropFirst() }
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

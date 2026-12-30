//
//  PosterTraitProviding.swift
//  DoggoCollector
//
//  The Poster Maker's traits: only what's actually known about the dog.
//  Two sources — the app's own records (breed, sex, sterilization, a logged
//  vaccination) and what was read off the dog's photos (DogAppearanceSummary:
//  coat colours, ears, collar, and coat length/size from a confident breed).
//  Nothing is made up: a Missing poster that says "black coat" for a tan dog
//  works against finding it, so anything unknown stays blank for the person
//  to fill in, and weak reads (markings) are only offered to them.
//

import Foundation

nonisolated struct PosterChip: Identifiable, Equatable, Codable {
    var id: UUID = UUID()
    var text: String
    /// On = renders on the poster (max 3 shown). Off = the model found it but
    /// it's dropped/low-confidence; still editable back on.
    var enabled: Bool
    var confidence: Double

    var isBlank: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

/// What the app filled in for one poster, exactly as the owner first saw it.
/// Stored next to the poster's words, and never changed by an edit, so the
/// app's guess can always be told from what the owner settled on
/// (`PosterContent.blockBottomText` and `blockBottomChip`).
nonisolated struct PosterReading: Codable, Equatable {
    /// "Tan & white coat, ears up"
    var line = ""
    /// "wears a collar". Empty = not seen, which is not the same as no collar.
    var collar = ""
    /// Offered to the owner, never printed unasked: "white chest"…
    var suggestions: [String] = []
    /// "model", "vision", "mixed", or "" when nothing was read.
    var source = ""
}

struct PosterTraitSet: Equatable {
    /// Ordered candidates. The first three `enabled` render as the poster's
    /// trait chips; the rest are droppable extras in the chip editor.
    var chips: [PosterChip]
    /// What the photos gave the Missing poster's LOOK FOR line.
    var reading = PosterReading()
    /// Approx age in months, for the Adopt corner badge. nil = unknown.
    var ageMonths: Int? = nil
    /// What Scout found in the photos, ticked off during the ceremony.
    var readings: [String] = []
}

protocol PosterTraitProviding {
    func traits(for dog: CaughtDog, purpose: PosterPurpose) async -> PosterTraitSet
}

/// Facts the app already holds, plus what was read off the photos
/// (when a read is available). Nothing guessed, nothing random.
struct KnownFactsPosterTraitProvider: PosterTraitProviding {
    var appearance: DogAppearanceSummary? = nil

    func traits(for dog: CaughtDog, purpose: PosterPurpose) async -> PosterTraitSet {
        var facts: [String] = []

        // Never `breedLabel`: with no breed read it holds a made-up "Good boy".
        let breed = dog.classifiedDisplayBreed ?? ""
        let shortBreed = breed.replacingOccurrences(of: " mix", with: "")
        let sex = dog.sex.flatMap { $0 == "Unknown" ? nil : $0 }
        switch (shortBreed.isEmpty, sex) {
        case (false, let s?): facts.append("\(shortBreed) \u{00B7} \(s)")
        case (false, nil): facts.append(shortBreed)
        case (true, let s?): facts.append(s)
        case (true, nil): break
        }

        switch dog.sterilization {
        case .done: facts.append(sex == "Female" ? "Spayed" : (sex == "Male" ? "Neutered" : "Sterilized"))
        case .notYet: facts.append("Not sterilized")
        case .unknown: break
        }

        if (dog.careEntries ?? []).contains(where: { $0.type == .vaccinated }) {
            facts.append("Vaccinated")
        }

        // Size and coat type help someone spot a lost dog; an adopter cares
        // first about health. Order the facts for the poster's purpose.
        var looks: [String] = []
        if let size = appearance?.size { looks.append(size) }
        if let coatLength = appearance?.coatLength { looks.append(coatLength) }
        let ordered: [String]
        if purpose == .adopt {
            ordered = facts + looks
        } else {
            ordered = Array(facts.prefix(1)) + looks + facts.dropFirst()
        }

        let chips = ordered.enumerated().map { i, text in
            PosterChip(text: text, enabled: i < 3, confidence: 1)
        }
        return PosterTraitSet(
            chips: chips,
            reading: PosterReading(
                line: appearance?.descriptorLine ?? "",
                collar: appearance?.collar ?? "",
                suggestions: appearance?.suggestions ?? [],
                source: appearance?.source ?? ""),
            readings: appearance?.readings ?? [])
    }
}

//
//  TrainingText.swift
//  DoggoCollector
//
//  Cleans what an owner typed about their dog before it may be shared for
//  training (TrainingShare): phone numbers, links, handles, addresses, names
//  and places come out, on the phone. The description itself stays word for
//  word. Finding names and places in free text is a best guess, so the names
//  the app knows (the dog, the pack, the person) are always removed too.
//

import Foundation
import NaturalLanguage

nonisolated enum TrainingText {
    static let maxLength = 500

    /// nil when nothing worth sharing is left.
    static func clean(_ text: String, names: [String]) -> String? {
        var out = text
        remove(&out, ranges: detected(in: out))
        // Any run of 7+ digits, whatever sits between them, in any script
        // ("98765 43210", "+91-80-2345-6789", "९८७६५४३२१०").
        out.replace(#/[+(]?\p{Nd}(?:[\s().\-/]{0,3}\p{Nd}){6,}/#, with: "")
        out.replace(#/@[\p{L}\p{N}_.]+/#, with: "")
        for name in Set(names.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }) where name.count >= 2 {
            // A dog called Ginger or Blackie: the word is also a colour.
            guard !looksWords.contains(name.lowercased()) else { continue }
            let pattern = "(?<![\\p{L}\\p{N}])\(NSRegularExpression.escapedPattern(for: name))(?:['’]s)?(?![\\p{L}\\p{N}])"
            out = out.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
        }
        remove(&out, ranges: namesAndPlaces(in: out))
        out = tidy(out)
        guard out.contains(where: \.isLetter) else { return nil }
        return String(out.prefix(maxLength))
    }

    private static func detected(in text: String) -> [Range<String.Index>] {
        let types: NSTextCheckingResult.CheckingType = [.phoneNumber, .link, .address]
        guard let detector = try? NSDataDetector(types: types.rawValue) else { return [] }
        return detector.matches(in: text, range: NSRange(text.startIndex..., in: text))
            .compactMap { Range($0.range, in: text) }
    }

    private static func namesAndPlaces(in text: String) -> [Range<String.Index>] {
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = text
        tagger.setLanguage(.english, range: text.startIndex..<text.endIndex)
        var found: [Range<String.Index>] = []
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType,
                             options: [.omitWhitespace, .omitPunctuation, .joinNames]) { tag, range in
            if tag == .personalName || tag == .placeName {
                let words = text[range].lowercased().split { !$0.isLetter }.map(String.init)
                if !words.contains(where: looksWords.contains) { found.append(range) }
            }
            return true
        }
        return found
    }

    /// Takes a following "'s" along, so "Priya's dog" doesn't leave "'s dog".
    private static func remove(_ text: inout String, ranges: [Range<String.Index>]) {
        for range in ranges.sorted(by: { $0.lowerBound > $1.lowerBound }) {
            let rest = text[range.upperBound...]
            let end = rest.hasPrefix("'s") || rest.hasPrefix("’s") ? text.index(range.upperBound, offsetBy: 2) : range.upperBound
            text.removeSubrange(range.lowerBound..<end)
        }
    }

    /// Closes the gaps left behind without touching anything else.
    private static func tidy(_ text: String) -> String {
        var out = text
        out.replace(#/[ \t]{2,}/#, with: " ")
        out.replace(#/ +([,.;:!?])/#) { $0.output.1 }
        out.replace(#/([,;:])(?:\s*[,;:])+/#) { $0.output.1 }
        return out.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ",;:-&")))
    }

    /// Words about a dog's looks (and breeds) that a name finder mistakes for
    /// a person or a place.
    private static let looksWords: Set<String> = [
        "white", "black", "blackie", "blacky", "brown", "brownie", "tan", "cream", "ginger", "golden", "goldie", "grey", "gray",
        "fawn", "brindle", "spotted", "spotty", "tiger", "toffee", "chocolate", "rusty", "red", "orange", "yellow", "silver",
        "coat", "chest", "paw", "paws", "tail", "ear", "ears", "eye", "eyes", "nose", "muzzle", "face", "leg", "legs", "belly",
        "neck", "forehead", "collar", "chonky", "chubby", "furry", "fluffy", "floppy", "bushy", "skinny", "tiny", "stocky", "notched", "clipped", "indie", "indian", "desi", "pariah", "mix", "mixed", "breed", "puppy",
        "labrador", "lab", "retriever", "shepherd", "german", "alsatian", "rottweiler", "beagle", "pug", "husky", "siberian",
        "pomeranian", "spitz", "dachshund", "boxer", "doberman", "dalmatian", "great", "dane", "bernard", "cocker", "spaniel",
        "rajapalayam", "mudhol", "hound", "kombai", "chippiparai", "kanni", "bully", "kutta", "tibetan", "mastiff", "terrier",
        "poodle", "shih", "tzu", "lhasa", "apso", "collie", "setter", "pointer", "bulldog", "french", "american", "english",
    ]
}

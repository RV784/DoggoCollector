//
//  DogPhotoModelReader.swift
//  DoggoCollector
//
//  Asks Apple's on-device model (Foundation Models, iOS 27) what a dog looks
//  like in ONE photo, for the Poster Maker. No network, no account, no limit;
//  iPhone 15 Pro and newer with Apple Intelligence on. Everywhere else, and
//  for any photo it won't answer, Vision's read (DogAppearanceAnalyzer) stands.
//
//  The wording below was tested on 80 street dogs (2026-12-27) and matters:
//  - `seen` comes first, so the model describes before it picks from lists.
//  - "bare neck" is a choice. Asked "collar: yes or no?", it put a collar on
//    every dog.
//  - It isn't asked about cut or notched ears: it was close to guessing.
//  Change a word, a choice or the order, and test again.
//
//  Never create PrivateCloudComputeLanguageModel here: without Apple's
//  entitlement that crashes the app (CLAUDE.md, Known Issue #12).
//

import CoreGraphics
import Foundation
import FoundationModels

/// The model's own words about one photo, kept exactly as given. The owner's
/// wording lives on the poster, never here, so the two can be compared later.
nonisolated struct DogPhotoModelRead: Codable, Equatable, Sendable {
    /// Two short sentences. Never printed.
    var seen: String
    /// Biggest area first: "black", "white", "cream", "tan", "brown",
    /// "darkBrown", "ginger", "grey".
    var colours: [String]
    /// "whiteChest", "whitePaws", … Weak; only ever offered to the owner.
    var marks: [String]
    /// "upright" | "folded or floppy" | "can't tell"
    var ears: String
    /// "curled up" | "hanging down" | "straight" | "short" | "not in the photo"
    var tail: String
    /// "bare neck" | "collar" | "harness" | "rope or leash" | "neck not visible"
    var neck: String
}

nonisolated enum DogPhotoModelReader {
    enum Outcome: Sendable {
        case answered(DogPhotoModelRead)
        /// It refuses some photos ("May contain unsafe content") and would
        /// refuse the same one again, so this is worth remembering.
        case declined
        /// Busy, still downloading, unsupported language… Try again next time.
        case failed
    }

    /// True when this device can answer questions about a photo right now.
    static var isReady: Bool {
        let model = SystemLanguageModel.default
        guard case .available = model.availability else { return false }
        return model.capabilities.contains(.vision)
    }

    private static let instructions = """
        You look at a photo of a dog and report only what is visible. \
        Many of these dogs are street dogs with nothing around the neck.
        """

    /// One photo, one fresh session: earlier photos must not colour the answer.
    @concurrent
    static func read(_ imageData: Data) async -> Outcome {
        guard isReady, let image = DogAppearanceAnalyzer.decode(imageData, maxSide: 1024) else { return .failed }
        let started = Date.now
        do {
            let session = LanguageModelSession(model: SystemLanguageModel.default, instructions: instructions)
            let look = try await session.respond(
                generating: DogLook.self,
                options: GenerationOptions(samplingMode: .greedy)
            ) {
                "Report on the main dog in this photo."
                Attachment(image)
            }.content
            print("Poster: Apple's model read a photo in \(seconds(since: started))")
            return .answered(DogPhotoModelRead(
                seen: look.seen, colours: look.colours.map(\.rawValue), marks: look.marks.map(\.rawValue),
                ears: look.ears, tail: look.tail, neck: look.neck))
        } catch LanguageModelError.guardrailViolation, LanguageModelError.refusal {
            print("Poster: Apple's model declined a photo after \(seconds(since: started)); using Vision's read")
            return .declined
        } catch {
            print("Poster: Apple's model failed after \(seconds(since: started)); using Vision's read (\(error))")
            return .failed
        }
    }

    private static func seconds(since start: Date) -> String {
        String(format: "%.1fs", Date.now.timeIntervalSince(start))
    }
}

@Generable
nonisolated private enum CoatColourWord: String {
    case black, white, cream, tan, brown, darkBrown, ginger, grey
}

@Generable
nonisolated private enum DogMarkWord: String {
    case whiteChest, whitePaws, whiteStripeOnFace, whiteMuzzle, darkMuzzle, whiteTailTip, largePatches, darkBack
}

/// The answer sheet, filled in top to bottom.
@Generable
nonisolated private struct DogLook {
    @Guide(description: "Two short sentences on what is visible: each coat colour and which part of the body it is on, then ears, tail, and whether the neck is bare")
    var seen: String

    @Guide(description: "Coat colours really on the dog, biggest area first", .count(1...3))
    var colours: [CoatColourWord]

    @Guide(description: "Markings clearly visible. Empty if none", .maximumCount(4))
    var marks: [DogMarkWord]

    @Guide(description: "How the ears are held", .anyOf(["upright", "folded or floppy", "can't tell"]))
    var ears: String

    @Guide(description: "The tail", .anyOf(["curled up", "hanging down", "straight", "short", "not in the photo"]))
    var tail: String

    @Guide(description: "What is around the neck", .anyOf(["bare neck", "collar", "harness", "rope or leash", "neck not visible"]))
    var neck: String
}

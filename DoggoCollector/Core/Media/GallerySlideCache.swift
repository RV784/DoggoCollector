//
//  GallerySlideCache.swift
//  DoggoCollector
//
//  Remembers each dog's playback sequence. Building one loads every movie's
//  bytes from SwiftData and checks its cached file, on the main thread — and
//  the Pack screen used to do that for every card on every update.
//
//  Nothing has to invalidate this by hand: the build runs under observation,
//  so a change to anything it read (a photo added or removed, a movie landing
//  a few seconds after capture, a sync from another device) rebuilds that one
//  dog's sequence and re-renders only the cards showing it.
//

import Foundation
import Observation
import SwiftData

enum GallerySlideCache {
    private struct Key: Hashable {
        let dogID: UUID
        let tier: LiveMovieStore.Tier
    }

    private static var entries: [Key: Entry] = [:]

    static func slides(for dog: CaughtDog, tier: LiveMovieStore.Tier) -> [GallerySlide] {
        let key = Key(dogID: dog.id, tier: tier)
        // Same id but another object (deleted and re-added, or reloaded):
        // the old entry is watching the wrong one.
        if let entry = entries[key], entry.dog === dog { return entry.slides }
        let entry = Entry(dog: dog, tier: tier)
        entries[key] = entry
        return entry.slides
    }

    @Observable
    final class Entry {
        private(set) var slides: [GallerySlide] = []
        @ObservationIgnored private(set) weak var dog: CaughtDog?
        @ObservationIgnored private let tier: LiveMovieStore.Tier

        init(dog: CaughtDog, tier: LiveMovieStore.Tier) {
            self.dog = dog
            self.tier = tier
            rebuild()
        }

        private func rebuild() {
            // A deleted dog's properties can't be read.
            guard let dog, dog.modelContext != nil else {
                slides = []
                return
            }
            slides = withObservationTracking {
                dog.buildGallerySlides(tier: tier)
            } onChange: { [weak self] in
                // Called just BEFORE the change lands, hence the hop.
                Task { @MainActor [weak self] in self?.rebuild() }
            }
        }
    }
}

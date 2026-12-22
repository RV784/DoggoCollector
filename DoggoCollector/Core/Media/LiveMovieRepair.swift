//
//  LiveMovieRepair.swift
//  DoggoCollector
//
//  Trims the black strip off live videos saved before decision #61, when the
//  transcoder let the picture land ~10% to the right of its frame. The original
//  recording is gone from the app by then, so the sliver that was pushed off
//  the right edge can't come back; the picture simply loses the black.
//
//  Each movie is looked at once (remembered by id and size), and one that
//  can't be read or re-encoded is left exactly as it was.
//

import AVFoundation
import Foundation
import SwiftData

@MainActor
enum LiveMovieRepair {
    private static let checkedKey = "liveMovieEdgeChecked"

    static func run(dogs: [CaughtDog], context: ModelContext) async {
        for dog in dogs {
            guard dog.modelContext != nil else { continue }
            await repair(dog, \.livePhotoMovieData, .full, id: dog.id, context: context)
            await repair(dog, \.livePhotoMovieTileData, .tile, id: dog.id, context: context)
            guard dog.modelContext != nil else { continue }
            for photo in dog.sortedPhotos {
                guard photo.modelContext != nil else { continue }
                let id = photo.id
                await repair(photo, \.livePhotoMovieData, .full, id: id, context: context)
                await repair(photo, \.livePhotoMovieTileData, .tile, id: id, context: context)
            }
        }
    }

    private static func repair<Model: PersistentModel>(
        _ model: Model, _ movie: ReferenceWritableKeyPath<Model, Data?>,
        _ tier: LivePhotoMovieProcessor.Tier, id: UUID, context: ModelContext
    ) async {
        guard !Task.isCancelled, model.modelContext != nil, let data = model[keyPath: movie] else { return }
        let key = "\(id.uuidString)-\(tier)-\(data.count)"
        guard !isChecked(key) else { return }

        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathExtension("mov")
        defer { try? FileManager.default.removeItem(at: file) }
        guard (try? data.write(to: file)) != nil, let strip = await blackStripWidth(of: file) else { return }
        guard strip > 0 else { return markChecked(key) }

        guard let fixed = await LivePhotoMovieProcessor.removingLeftEdge(
            width: CGFloat(strip), from: file, assetIdentifier: id.uuidString, tier: tier),
              // Deleted, or replaced by a sync, while this was encoding.
              model.modelContext != nil, model[keyPath: movie] == data
        else { return }
        model[keyPath: movie] = fixed
        LiveMovieStore.evict(id: id.uuidString)
        try? context.save()
        markChecked("\(id.uuidString)-\(tier)-\(fixed.count)")
    }

    private static func isChecked(_ key: String) -> Bool {
        UserDefaults.standard.stringArray(forKey: checkedKey)?.contains(key) == true
    }

    private static func markChecked(_ key: String) {
        let checked = UserDefaults.standard.stringArray(forKey: checkedKey) ?? []
        UserDefaults.standard.set(checked + [key], forKey: checkedKey)
    }

    // MARK: - Finding the strip

    /// Pixels to trim off the left, 0 if there's no strip, nil if the movie
    /// couldn't be read.
    private static func blackStripWidth(of file: URL) async -> Int? {
        let asset = AVURLAsset(url: file)
        guard let duration = try? await asset.load(.duration).seconds, duration > 0 else { return nil }
        let generator = AVAssetImageGenerator(asset: asset)
        var narrowest = Int.max
        var width = 0
        // The strip is there in every frame; a dark corner of the scene rarely is.
        for fraction in [0.1, 0.4, 0.7, 0.9] {
            let time = CMTime(seconds: duration * fraction, preferredTimescale: 600)
            guard let frame = try? await generator.image(at: time).image else { return nil }
            width = frame.width
            let black = await Task.detached { blackColumns(in: frame) }.value
            narrowest = min(narrowest, black)
        }
        // Wider than this is a dark scene, not the strip.
        guard narrowest >= width / 25, narrowest <= width / 5 else { return 0 }
        // Two more for the blur compression leaves on the edge; even, for HEVC.
        return (narrowest + 3) / 2 * 2
    }

    /// How many columns from the left are black from top to bottom.
    nonisolated private static func blackColumns(in image: CGImage) -> Int {
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return 0 }
        for x in 0..<width {
            for y in 0..<height {
                let i = (y * width + x) * 4
                if max(pixels[i], pixels[i + 1], pixels[i + 2]) > 20 { return x }
            }
        }
        return width
    }
}

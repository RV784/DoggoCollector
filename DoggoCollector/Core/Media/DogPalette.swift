//
//  DogPalette.swift
//  DoggoCollector
//
//  Derives a LivingBackground palette from photos — the photos currently on
//  screen in a dog's gallery, or a dog's cover + a couple more elsewhere — so
//  the background picks up the colours the user is actually looking at.
//
//  1. Each photo (the whole frame — its setting is part of the picture) is
//     sampled at 48×48.
//  2. A small weighted k-means finds the dominant colours, then the four most
//     distinct heavy clusters are kept (so a mostly-orange set still keeps the
//     lavender that's in it). Core Image's CIKMeans exists too, but this is
//     ~2–10k pixels and a millisecond of work, and needs the custom
//     "most distinct" pick anyway.
//  3. Each colour is softened just enough — saturation capped, brightness
//     lifted to ~0.9, warmed slightly toward cream — that ink text stays
//     readable while the hue stays recognisable. Black/white/grey → warm neutral.
//
//  Results are cached in memory per set of photos.
//

import SwiftUI
import UIKit
import ImageIO

enum DogPalette {
    private static var cache: [String: BackgroundPalette] = [:]

    /// Most photos ever sampled for one palette.
    private static let maxPhotos = 6

    /// For screens showing one dog as a whole (Card Detail): the cover plus a
    /// couple more photos.
    static func palette(for dog: CaughtDog) async -> BackgroundPalette {
        let photos = dog.sortedPhotos
        guard !photos.isEmpty else {
            return await palette(sources: [(dog.coverImageData, dog.coverCacheKey)])
        }
        let cover = photos.first(where: \.isCover) ?? photos[0]
        let rest = photos.filter { $0.id != cover.id }.prefix(2)
        return await palette(for: [cover] + rest)
    }

    /// One palette per photo, in order — for a background that steps through
    /// the photos on screen one after another (LivingBackground(cycling:)).
    /// Each is cached on its own, so a scroll only computes the newcomers.
    static func palettesPerPhoto(_ photos: [DogPhoto]) async -> [BackgroundPalette] {
        var result: [BackgroundPalette] = []
        for photo in photos.prefix(12) {
            result.append(await palette(sources: [(photo.imageData, photo.id.uuidString)]))
        }
        return result
    }

    /// One photo's palette from its encoded bytes, cached under `key` — for
    /// work done before a DogPhoto exists (the camera analyses each burst
    /// shot as it lands, keyed by the id its photo will take).
    @discardableResult
    static func palette(forImageData data: Data, key: String) async -> BackgroundPalette {
        await palette(sources: [(data, key)])
    }

    /// Cached palettes for these keys (photo / shot ids), in order — nil if
    /// any still needs computing.
    static func cachedPalettes(forKeys keys: [String]) -> [BackgroundPalette]? {
        let result = keys.prefix(12).compactMap { cache[$0] }
        return result.count == min(keys.count, 12) && !result.isEmpty ? result : nil
    }

    /// The per-photo palettes if every one is already cached — lets a screen
    /// open straight in its photos' colours instead of fading in from the
    /// default. Nil if any still needs computing.
    static func cachedPalettesPerPhoto(_ photos: [DogPhoto]) -> [BackgroundPalette]? {
        let result = photos.prefix(12).compactMap { cache[$0.id.uuidString] }
        return result.count == min(photos.count, 12) && !result.isEmpty ? result : nil
    }

    /// For the specific photos currently visible on screen.
    static func palette(for photos: [DogPhoto]) async -> BackgroundPalette {
        await palette(sources: photos.prefix(maxPhotos).map { ($0.imageData, $0.id.uuidString) })
    }

    private static func palette(sources: [(Data?, String)]) async -> BackgroundPalette {
        let key = sources.map(\.1).sorted().joined(separator: "|")
        if let hit = cache[key] { return hit }

        // Decode + derive entirely off the main actor. Decoding straight to
        // ~96px with ImageIO (the colours are sampled at 48×48 anyway) is
        // far cheaper than a full or tile-sized decode — this runs per burst
        // shot while the camera is animating.
        let datas = sources.compactMap(\.0)
        guard !datas.isEmpty else { return .sunny }
        let palette = await Task.detached(priority: .utility) {
            let images = datas.compactMap { Self.smallImage(from: $0) }
            return images.isEmpty ? .sunny : Self.derive(from: images)
        }.value
        cache[key] = palette
        return palette
    }

    // MARK: - Derivation (off the main actor)

    nonisolated private static func smallImage(from data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 96,
        ] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options)
    }

    nonisolated private static func derive(from images: [CGImage]) -> BackgroundPalette {
        var pixels: [SIMD3<Float>] = []
        for image in images { pixels += samplePixels(image) }
        guard pixels.count >= 24 else { return .sunny }

        let clusters = kMeans(pixels, k: 6).sorted { $0.weight > $1.weight }
        // Heaviest first, skipping near-duplicates, ignoring specks (<4%).
        var picked: [SIMD3<Float>] = []
        for c in clusters where c.weight >= 0.04 {
            let p = pastel(c.color)
            if picked.allSatisfy({ distance($0, p) > 0.1 }) { picked.append(p) }
            if picked.count == BackgroundPalette.count { break }
        }
        guard !picked.isEmpty else { return .sunny }
        // A near-single-colour photo: fill the rest with a deeper and a paler
        // shade of what's there, so the blobs still read against each other
        // (padding with copies of the same colour would flatten it).
        let found = picked.count
        var n = 0
        while picked.count < BackgroundPalette.count {
            let src = picked[n % found]
            picked.append(n % 2 == 0 ? src * 0.88 : src.mixed([1, 0.98, 0.94], 0.5))
            n += 1
        }
        return BackgroundPalette(picked)
    }

    nonisolated private static func distance(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
        let d = a - b
        return (d * d).sum().squareRoot()
    }

    /// Draws the image into a 48×48 RGBA buffer and returns the colours of the
    /// opaque pixels (alpha > 60%), un-premultiplied.
    nonisolated private static func samplePixels(_ image: CGImage) -> [SIMD3<Float>] {
        let side = 48
        var buffer = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = buffer.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(
                data: raw.baseAddress, width: side, height: side,
                bitsPerComponent: 8, bytesPerRow: side * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return [] }

        var out: [SIMD3<Float>] = []
        out.reserveCapacity(side * side)
        for i in stride(from: 0, to: buffer.count, by: 4) {
            let a = Float(buffer[i + 3]) / 255
            guard a > 0.6 else { continue }
            out.append(SIMD3(Float(buffer[i]), Float(buffer[i + 1]), Float(buffer[i + 2])) / (255 * a))
        }
        return out
    }

    nonisolated private static func kMeans(_ pixels: [SIMD3<Float>], k: Int) -> [(color: SIMD3<Float>, weight: Float)] {
        // Seed from luminance quantiles: deterministic, and spread across the
        // dog's light-to-dark range (a tan dog with a dark muzzle keeps both).
        let byLuma = pixels.sorted { luma($0) < luma($1) }
        var centers = (0..<k).map { byLuma[min(byLuma.count - 1, (2 * $0 + 1) * byLuma.count / (2 * k))] }
        var counts = [Int](repeating: 0, count: k)

        for _ in 0..<10 {
            var sums = [SIMD3<Float>](repeating: .zero, count: k)
            counts = [Int](repeating: 0, count: k)
            for p in pixels {
                var best = 0, bestDist = Float.greatestFiniteMagnitude
                for (i, c) in centers.enumerated() {
                    let d = p - c
                    let dist = (d * d).sum()
                    if dist < bestDist { bestDist = dist; best = i }
                }
                sums[best] += p
                counts[best] += 1
            }
            for i in 0..<k where counts[i] > 0 { centers[i] = sums[i] / Float(counts[i]) }
        }
        let total = Float(pixels.count)
        return (0..<k).map { (centers[$0], Float(counts[$0]) / total) }
    }

    nonisolated private static func luma(_ c: SIMD3<Float>) -> Float {
        0.299 * c.x + 0.587 * c.y + 0.114 * c.z
    }

    /// Softens a photo colour into a background tint: keeps its hue, caps
    /// its saturation, lifts its brightness, then warms it a touch toward the
    /// app's cream so every screen still feels Sunny Fetch.
    nonisolated private static func pastel(_ rgb: SIMD3<Float>) -> SIMD3<Float> {
        var (h, s, _) = hsv(rgb)
        if s < 0.12 {
            // Black / white / grey have no real hue — use a warm neutral.
            h = 0.09
            s = 0.12
        } else {
            s = min(s, 0.85) * 0.85
        }
        return rgbFrom(h: h, s: s, v: 0.93).mixed(.rgb(0xFDEFDC), 0.08)
    }

    nonisolated private static func hsv(_ c: SIMD3<Float>) -> (Float, Float, Float) {
        let maxC = max(c.x, c.y, c.z), minC = min(c.x, c.y, c.z)
        let delta = maxC - minC
        var h: Float = 0
        if delta > 0 {
            if maxC == c.x { h = (c.y - c.z) / delta }
            else if maxC == c.y { h = 2 + (c.z - c.x) / delta }
            else { h = 4 + (c.x - c.y) / delta }
            h /= 6
            if h < 0 { h += 1 }
        }
        return (h, maxC == 0 ? 0 : delta / maxC, maxC)
    }

    nonisolated private static func rgbFrom(h: Float, s: Float, v: Float) -> SIMD3<Float> {
        let i = Int(h * 6) % 6
        let f = h * 6 - Float(Int(h * 6))
        let p = v * (1 - s), q = v * (1 - f * s), t = v * (1 - (1 - f) * s)
        switch i {
        case 0: return [v, t, p]
        case 1: return [q, v, p]
        case 2: return [p, v, t]
        case 3: return [p, q, v]
        case 4: return [t, p, v]
        default: return [v, p, q]
        }
    }
}

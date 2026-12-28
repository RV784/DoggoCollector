//
//  DogAppearanceAnalyzer.swift
//  DoggoCollector
//
//  Reads what a dog looks like off ONE photo, for the Poster Maker's "look
//  for" line: coat colours, where the patches are, ears, tail, a possible
//  collar. All on-device Vision, four requests on one handler:
//
//  - VNRecognizeAnimalsRequest — how much of the frame the dog fills. With
//    sharpness, that picks the few photos Apple's model is asked about
//    (DogPhotoModelReader), whose answer then replaces this read.
//  - VNGenerateForegroundInstanceMaskRequest — which pixels are the dog, so
//    the grass and the wall behind it never count as coat colour.
//  - VNDetectAnimalBodyPoseRequest — 25 joints (nose, eyes, three points per
//    ear, neck, legs, paws, three tail points). Sampling colour at those
//    points is what turns "tan & white" into "white chest, white paws".
//  - VNClassifyImageRequest — only for "leash" (there is no collar label in
//    its 1,303 identifiers; checked on this SDK).
//
//  What Vision can't do, and so isn't guessed here: coat length and size
//  (no API; DogAppearanceSummary derives them from a confident breed), and a
//  reliable collar (the neck-band colour check below is a hint, which is why
//  a collar only ever reaches the poster as a switched-off suggestion).
//
//  One photo is read in roughly 100–300ms on a phone. Callers read photos
//  one after another, never concurrently (decision #16's crash).
//

import Foundation
import Vision
import ImageIO
import CoreGraphics
import CoreVideo

/// What was read off one photo: Vision's findings, plus Apple's on-device
/// model's answer when it was asked. Stored as JSON on `DogPhoto.appearanceData`.
nonisolated struct PhotoAppearance: Codable, Sendable {
    /// Bump to make every stored read stale (re-read on the next poster).
    static let currentVersion = 2

    var version: Int = PhotoAppearance.currentVersion
    /// False when Vision found no dog-sized subject — nothing else is filled.
    var maskFound = false
    /// Coat colour family ("black", "light", "grey", "warm") → share of the
    /// dog's pixels, 0…1.
    var families: [String: Double] = [:]
    /// The most common specific name in each family ("tan", "golden", "cream"…).
    var familyNames: [String: String] = [:]
    /// Colour family at landmarks: "chest", "muzzle", "face", "tailTip", "ears".
    var regions: [String: String] = [:]
    var pawsSeen = 0
    var lightPaws = 0
    /// "up" | "floppy" | "one up"
    var ears: String? = nil
    /// "curled" | "up" | "down" | "straight"
    var tail: String? = nil
    /// A strong, non-coat colour around the neck ("red", "blue"…). A hint only.
    var collarColour: String? = nil
    /// VNClassifyImageRequest's "leash" confidence.
    var leash: Double = 0
    /// The breed classifier's read of this photo (raw label, incl.
    /// "mixed_or_uncertain").
    var breed: String? = nil
    var breedConfidence: Double = 0

    /// Share of the frame the biggest dog fills, 0…1.
    var dogShare: Double = 0
    /// How sharp the dog is. Only means anything next to the same dog's
    /// other photos.
    var sharpness: Double = 0

    /// Apple's on-device model's answer for this photo. Nil = not asked, or it
    /// couldn't answer.
    var model: DogPhotoModelRead? = nil
    /// The model refused this photo. It would again, so it isn't asked again.
    var modelDeclined = false
}

/// Names coat colours from pixels. Families are what patches are made of;
/// names are what a person would say.
nonisolated enum CoatColour {
    static func hsv(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> (h: Double, s: Double, v: Double) {
        let rf = Double(r) / 255, gf = Double(g) / 255, bf = Double(b) / 255
        let mx = max(rf, gf, bf), mn = min(rf, gf, bf), d = mx - mn
        var h = 0.0
        if d > 0 {
            if mx == rf { h = 60 * ((gf - bf) / d).truncatingRemainder(dividingBy: 6) }
            else if mx == gf { h = 60 * ((bf - rf) / d + 2) }
            else { h = 60 * ((rf - gf) / d + 4) }
        }
        if h < 0 { h += 360 }
        return (h, mx == 0 ? 0 : d / mx, mx)
    }

    /// A coat colour name + family, or nil when the pixel isn't a plausible
    /// coat colour (a green or blue spill from the background, a collar).
    static func name(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> (name: String, family: String)? {
        let (h, s, v) = hsv(r, g, b)
        if v < 0.2 { return ("black", "black") }
        let warmHue = h <= 60 || h >= 340
        let coolHue = h >= 170 && h <= 290
        if s < 0.18 || (coolHue && s < 0.28) {
            if v > 0.78 { return ("white", "light") }
            if v > 0.36 { return ("grey", "grey") }
            return ("black", "black")
        }
        guard warmHue else { return nil }
        if v < 0.38 { return ("brown", "warm") }
        if s < 0.3 { return v >= 0.72 ? ("cream", "light") : ("fawn", "warm") }
        if s < 0.55 {
            if v >= 0.72 { return h >= 28 ? ("golden", "warm") : ("fawn", "warm") }
            return ("tan", "warm")
        }
        if v >= 0.62 { return h < 24 ? ("ginger", "warm") : ("golden", "warm") }
        if v >= 0.45 { return ("tan", "warm") }
        return ("brown", "warm")
    }

    /// A collar-like colour: strongly saturated, and a hue no coat has.
    static func collarHue(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> String? {
        let (h, s, v) = hsv(r, g, b)
        guard s > 0.5, v > 0.3 else { return nil }
        switch h {
        case 345...360, 0..<12: return s > 0.65 ? "red" : nil
        case 75..<170: return "green"
        case 190..<255: return "blue"
        case 255..<290: return "purple"
        case 290..<345: return "pink"
        default: return nil
        }
    }
}

nonisolated enum DogAppearanceAnalyzer {
    /// Photos are read at this size — plenty for colours and joints, and fast.
    static let maxSide = 448

    /// The image the read was taken from, for the breed classifier.
    struct Read: @unchecked Sendable {
        let appearance: PhotoAppearance
        let image: CGImage
    }

    /// Synchronous and heavy — call off the main actor.
    static func read(_ data: Data) -> Read? {
        guard let cg = decode(data), let px = rgba(cg) else { return nil }
        let w = cg.width, h = cg.height
        var out = PhotoAppearance()

        let animalRequest = VNRecognizeAnimalsRequest()
        let maskRequest = VNGenerateForegroundInstanceMaskRequest()
        let poseRequest = VNDetectAnimalBodyPoseRequest()
        let classifyRequest = VNClassifyImageRequest()
        let handler = VNImageRequestHandler(cgImage: cg, orientation: .up)
        // Separately, so one failing request doesn't cost the others.
        try? handler.perform([animalRequest])
        try? handler.perform([maskRequest])
        try? handler.perform([poseRequest])
        try? handler.perform([classifyRequest])

        if let leash = classifyRequest.results?.first(where: { $0.identifier == "leash" }) {
            out.leash = Double(leash.confidence)
        }

        // The biggest dog in the frame, and how sharp it is.
        let dogBox = (animalRequest.results ?? [])
            .filter { $0.labels.contains { $0.identifier == VNAnimalIdentifier.dog.rawValue } }
            .map(\.boundingBox)
            .max { $0.width * $0.height < $1.width * $1.height }
        out.dogShare = dogBox.map { Double($0.width * $0.height) } ?? 0
        out.sharpness = sharpness(px, width: w, height: h, in: dogBox ?? CGRect(x: 0, y: 0, width: 1, height: 1))

        guard let observation = maskRequest.results?.first,
              !observation.allInstances.isEmpty,
              let maskBuffer = try? observation.generateScaledMaskForImage(
                forInstances: observation.allInstances, from: handler),
              let mask = Mask(maskBuffer, imageWidth: w, imageHeight: h)
        else { return Read(appearance: out, image: cg) }

        func pixel(_ x: Int, _ y: Int) -> (UInt8, UInt8, UInt8) {
            let i = (y * w + x) * 4
            return (px[i], px[i + 1], px[i + 2])
        }

        // MARK: Coat colours, over the whole dog.
        let step = max(1, Int((Double(w * h) / 14_000).squareRoot()))
        var familyCount: [String: Int] = [:]
        var nameCount: [String: [String: Int]] = [:]
        var collarHueCount: [String: Int] = [:]
        var masked = 0, named = 0
        for y in stride(from: 0, to: h, by: step) {
            for x in stride(from: 0, to: w, by: step) where mask.contains(x, y) {
                masked += 1
                let (r, g, b) = pixel(x, y)
                if let hue = CoatColour.collarHue(r, g, b) { collarHueCount[hue, default: 0] += 1 }
                guard let c = CoatColour.name(r, g, b) else { continue }
                named += 1
                familyCount[c.family, default: 0] += 1
                nameCount[c.family, default: [:]][c.name, default: 0] += 1
            }
        }
        // A sliver of a subject isn't a dog read.
        guard masked >= 150, named >= 100 else { return Read(appearance: out, image: cg) }
        out.maskFound = true
        // Not recognised as a dog, but something was cut out: count it for
        // less, since it may be a person or a bowl.
        if dogBox == nil {
            out.dogShare = 0.5 * Double(masked * step * step) / Double(w * h)
        }
        for (family, count) in familyCount {
            out.families[family] = Double(count) / Double(named)
            out.familyNames[family] = nameCount[family]?.max { $0.value < $1.value }?.key
        }

        // MARK: Landmarks.
        guard let pose = poseRequest.results?.first,
              let points = try? pose.recognizedPoints(.all) else {
            return Read(appearance: out, image: cg)
        }
        func p(_ joint: VNAnimalBodyPoseObservation.JointName) -> CGPoint? {
            guard let point = points[joint], point.confidence > 0.3 else { return nil }
            return CGPoint(x: point.location.x * CGFloat(w), y: (1 - point.location.y) * CGFloat(h))
        }

        let nose = p(.nose), neck = p(.neck)
        let leftEye = p(.leftEye), rightEye = p(.rightEye)
        let eyeMid: CGPoint? = {
            switch (leftEye, rightEye) {
            case let (l?, r?): return l.midpoint(r)
            case let (l?, nil): return l
            case let (nil, r?): return r
            default: return nil
            }
        }()
        // A sampling radius that scales with how big the dog is in frame.
        let headScale: CGFloat = {
            if let nose, let neck { return nose.distance(to: neck) }
            if let leftEye, let rightEye { return leftEye.distance(to: rightEye) * 2.5 }
            return CGFloat(min(w, h)) * 0.12
        }()
        let r = min(max(headScale * 0.22, 3), CGFloat(min(w, h)) * 0.07)

        /// The majority colour family inside a disc, counting only dog pixels.
        func family(at c: CGPoint, radius: CGFloat) -> String? {
            var counts: [String: Int] = [:]
            var total = 0
            let x0 = max(0, Int(c.x - radius)), x1 = min(w - 1, Int(c.x + radius))
            let y0 = max(0, Int(c.y - radius)), y1 = min(h - 1, Int(c.y + radius))
            guard x0 <= x1, y0 <= y1 else { return nil }
            for y in y0...y1 {
                for x in x0...x1 {
                    let dx = CGFloat(x) - c.x, dy = CGFloat(y) - c.y
                    guard dx * dx + dy * dy <= radius * radius, mask.contains(x, y) else { continue }
                    let (rr, gg, bb) = pixel(x, y)
                    guard let name = CoatColour.name(rr, gg, bb) else { continue }
                    counts[name.family, default: 0] += 1
                    total += 1
                }
            }
            guard total >= 6, let top = counts.max(by: { $0.value < $1.value }),
                  Double(top.value) / Double(total) >= 0.5 else { return nil }
            return top.key
        }

        if let nose {
            let muzzle = eyeMid.map { nose.lerp(to: $0, 0.25) } ?? nose
            out.regions["muzzle"] = family(at: muzzle, radius: r * 0.8)
            if let eyeMid {
                // Above the eyes, away from the nose: the forehead / blaze.
                let forehead = eyeMid.lerp(to: nose, -0.45)
                out.regions["face"] = family(at: forehead, radius: r * 0.8)
            }
        }
        if let neck {
            let elbows = [p(.leftFrontElbow), p(.rightFrontElbow)].compactMap { $0 }
            let chest: CGPoint? = {
                if !elbows.isEmpty {
                    let avg = CGPoint(x: elbows.map(\.x).reduce(0, +) / CGFloat(elbows.count),
                                      y: elbows.map(\.y).reduce(0, +) / CGFloat(elbows.count))
                    return neck.lerp(to: avg, 0.45)
                }
                return nose.map { neck.lerp(to: $0, -0.5) }
            }()
            if let chest { out.regions["chest"] = family(at: chest, radius: r) }
        }
        if let tip = p(.tailTop) {
            out.regions["tailTip"] = family(at: tip, radius: r * 0.6)
        }
        let earFamilies = [p(.leftEarMiddle), p(.rightEarMiddle)].compactMap { $0 }
            .compactMap { family(at: $0, radius: r * 0.6) }
        if let first = earFamilies.first, earFamilies.allSatisfy({ $0 == first }) {
            out.regions["ears"] = first
        }
        for paw in [p(.leftFrontPaw), p(.rightFrontPaw), p(.leftBackPaw), p(.rightBackPaw)].compactMap({ $0 }) {
            // A touch above the paw point, which sits on the mask's edge.
            guard let f = family(at: CGPoint(x: paw.x, y: paw.y - r * 0.4), radius: r * 0.6) else { continue }
            out.pawsSeen += 1
            if f == "light" { out.lightPaws += 1 }
        }

        // MARK: Ears — does each ear's tip stand above its base, along the
        // head's own "up" (nose → between the eyes), so a tilted head still reads?
        if let nose, let eyeMid, nose.distance(to: eyeMid) > 1 {
            let up = nose.unitVector(to: eyeMid)
            var readings: [String] = []
            for (top, bottom) in [(p(.leftEarTop), p(.leftEarBottom)), (p(.rightEarTop), p(.rightEarBottom))] {
                guard let top, let bottom, bottom.distance(to: top) > 1 else { continue }
                let along = bottom.unitVector(to: top).dot(up)
                if along > 0.35 { readings.append("up") } else if along < -0.05 { readings.append("floppy") }
            }
            if readings.count == 2 {
                out.ears = readings[0] == readings[1] ? readings[0] : "one up"
            } else {
                out.ears = readings.first
            }
        }

        // MARK: Tail — held up, down, or curled back over the body.
        if let base = p(.tailBottom), let tip = p(.tailTop), base.distance(to: tip) > r {
            let v = base.unitVector(to: tip)
            let upness = v.dot(CGPoint(x: 0, y: -1))
            if upness > 0.45 {
                let backOverBody = neck.map { v.dot(base.unitVector(to: $0)) > 0.2 } ?? false
                out.tail = backOverBody ? "curled" : "up"
            } else if upness < -0.3 {
                out.tail = "down"
            } else {
                out.tail = "straight"
            }
        }

        // MARK: Collar — a strong colour at the neck that the coat doesn't have.
        if let neck {
            var hues: [String: Int] = [:]
            var total = 0
            let radius = r * 1.1
            let x0 = max(0, Int(neck.x - radius)), x1 = min(w - 1, Int(neck.x + radius))
            let y0 = max(0, Int(neck.y - radius)), y1 = min(h - 1, Int(neck.y + radius))
            if x0 <= x1, y0 <= y1 {
                for y in y0...y1 {
                    for x in x0...x1 where mask.contains(x, y) {
                        total += 1
                        let (rr, gg, bb) = pixel(x, y)
                        if let hue = CoatColour.collarHue(rr, gg, bb) { hues[hue, default: 0] += 1 }
                    }
                }
            }
            if total >= 10, let top = hues.max(by: { $0.value < $1.value }),
               Double(top.value) / Double(total) >= 0.18,
               Double(collarHueCount[top.key] ?? 0) / Double(masked) < 0.06 {
                out.collarColour = top.key
            }
        }

        return Read(appearance: out, image: cg)
    }

    // MARK: - Pixels

    /// Decoded at the given size, upright (EXIF orientation applied).
    static func decode(_ data: Data, maxSide: Int = maxSide) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// How much neighbouring pixels differ inside a Vision box (normalised,
    /// origin bottom-left): the variance of a Laplacian. Blur flattens it.
    private static func sharpness(_ px: [UInt8], width w: Int, height h: Int, in box: CGRect) -> Double {
        let x0 = max(1, Int(box.minX * CGFloat(w))), x1 = min(w - 2, Int(box.maxX * CGFloat(w)))
        let y0 = max(1, Int((1 - box.maxY) * CGFloat(h))), y1 = min(h - 2, Int((1 - box.minY) * CGFloat(h)))
        guard x0 < x1, y0 < y1 else { return 0 }
        func luma(_ x: Int, _ y: Int) -> Double {
            let i = (y * w + x) * 4
            return 0.299 * Double(px[i]) + 0.587 * Double(px[i + 1]) + 0.114 * Double(px[i + 2])
        }
        var sum = 0.0, squares = 0.0, n = 0.0
        for y in stride(from: y0, through: y1, by: 2) {
            for x in stride(from: x0, through: x1, by: 2) {
                let v = 4 * luma(x, y) - luma(x - 1, y) - luma(x + 1, y) - luma(x, y - 1) - luma(x, y + 1)
                sum += v; squares += v * v; n += 1
            }
        }
        let mean = sum / n
        return squares / n - mean * mean
    }

    /// RGBA8 pixels, row 0 at the top (the same orientation as Vision's mask).
    private static func rgba(_ image: CGImage) -> [UInt8]? {
        let w = image.width, h = image.height
        var buffer = [UInt8](repeating: 0, count: w * h * 4)
        let ok = buffer.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? buffer : nil
    }

    /// Vision's scaled instance mask, copied out and looked up in image pixels.
    private struct Mask {
        let values: [Float]
        let width: Int, height: Int
        let imageWidth: Int, imageHeight: Int

        init?(_ buffer: CVPixelBuffer, imageWidth: Int, imageHeight: Int) {
            guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_OneComponent32Float else { return nil }
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
            guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
            let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
            let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
            var values = [Float](repeating: 0, count: w * h)
            for y in 0..<h {
                let row = base.advanced(by: y * rowBytes).assumingMemoryBound(to: Float.self)
                for x in 0..<w { values[y * w + x] = row[x] }
            }
            self.values = values
            self.width = w; self.height = h
            self.imageWidth = imageWidth; self.imageHeight = imageHeight
        }

        func contains(_ x: Int, _ y: Int) -> Bool {
            let mx = min(width - 1, x * width / max(imageWidth, 1))
            let my = min(height - 1, y * height / max(imageHeight, 1))
            return values[my * width + mx] > 0.5
        }
    }
}

private extension CGPoint {
    nonisolated func distance(to p: CGPoint) -> CGFloat { hypot(p.x - x, p.y - y) }
    nonisolated func midpoint(_ p: CGPoint) -> CGPoint { CGPoint(x: (x + p.x) / 2, y: (y + p.y) / 2) }
    /// `t` beyond 0…1 extrapolates (negative = away from `p`).
    nonisolated func lerp(to p: CGPoint, _ t: CGFloat) -> CGPoint { CGPoint(x: x + (p.x - x) * t, y: y + (p.y - y) * t) }
    nonisolated func unitVector(to p: CGPoint) -> CGPoint {
        let d = max(distance(to: p), 0.0001)
        return CGPoint(x: (p.x - x) / d, y: (p.y - y) / d)
    }
    nonisolated func dot(_ p: CGPoint) -> CGFloat { x * p.x + y * p.y }
}

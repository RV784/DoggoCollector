//
//  TrainingPhoto.swift
//  DoggoCollector
//
//  Turns a gallery photo into the copy that may be shared for training
//  (TrainingShare): cropped to the dog, at most 1024 px on the long side,
//  redrawn from bare pixels so nothing the camera wrote (place, time, device)
//  goes with it. No dog found, or a person's face in the crop → no copy.
//

import CoreGraphics
import CoreML
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

nonisolated enum TrainingPhoto {
    struct Prepared: Sendable {
        let jpeg: Data
        let width: Int
        let height: Int
    }

    static let maxSide = 1024
    /// Room around the dog, as a share of its box: ears and tails often stick
    /// out of what Vision draws.
    private static let margin = 0.08
    /// Smaller than this and the dog is too far away to describe.
    private static let minSide = 200
    private static let minConfidence: Float = 0.6
    /// Must stay under the bucket's own per-file limit (supabase/schema.sql).
    private static let maxBytes = 400_000

    /// Synchronous and heavy: call off the main actor.
    static func prepare(_ data: Data) -> Prepared? {
        guard let photo = decode(data) else { return nil }
        let animals = VNRecognizeAnimalsRequest()
        let faces = VNDetectFaceRectanglesRequest()
        #if targetEnvironment(simulator)
        // Vision's default engine doesn't start on the Simulator; the CPU does.
        for request in [animals, faces] as [VNImageBasedRequest] { runOnCPU(request) }
        #endif
        guard (try? VNImageRequestHandler(cgImage: photo).perform([animals, faces])) != nil else { return nil }

        let dogs = (animals.results ?? []).filter { animal in
            animal.labels.contains { $0.identifier == "Dog" && $0.confidence >= minConfidence }
        }
        // Several dogs in one photo: the biggest is the one it was taken of.
        guard let dog = dogs.max(by: { $0.boundingBox.area < $1.boundingBox.area })?.boundingBox else { return nil }

        let box = dog.insetBy(dx: -dog.width * margin, dy: -dog.height * margin)
            .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        // Whoever is holding the dog hasn't agreed to anything.
        guard !(faces.results ?? []).contains(where: { $0.boundingBox.intersects(box) }) else { return nil }

        // Vision counts from the bottom, CGImage from the top.
        let size = CGSize(width: photo.width, height: photo.height)
        let crop = CGRect(x: box.minX * size.width, y: (1 - box.maxY) * size.height,
                          width: box.width * size.width, height: box.height * size.height).integral
        guard max(crop.width, crop.height) >= CGFloat(minSide),
              let cropped = photo.cropping(to: crop),
              let clean = redraw(cropped) else { return nil }

        for quality in [0.75, 0.6, 0.45] {
            if let jpeg = encode(clean, quality: quality), jpeg.count <= maxBytes {
                return Prepared(jpeg: jpeg, width: clean.width, height: clean.height)
            }
        }
        return nil
    }

    #if targetEnvironment(simulator)
    private static func runOnCPU(_ request: VNRequest) {
        for (stage, devices) in (try? request.supportedComputeStageDevices) ?? [:] {
            let cpu = devices.first { if case .cpu = $0 { true } else { false } }
            if let cpu { request.setComputeDevice(cpu, for: stage) }
        }
    }
    #endif

    private static func decode(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2048,
        ] as CFDictionary)
    }

    /// Plain sRGB pixels at the final size. The new image has no link to the
    /// original file, so there is no metadata to forget to remove.
    private static func redraw(_ image: CGImage) -> CGImage? {
        let scale = min(1, Double(maxSide) / Double(max(image.width, image.height)))
        let width = max(1, Int(Double(image.width) * scale)), height = max(1, Int(Double(image.height) * scale))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    private static func encode(_ image: CGImage, quality: Double) -> Data? {
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? out as Data : nil
    }
}

nonisolated private extension CGRect {
    var area: CGFloat { width * height }
}

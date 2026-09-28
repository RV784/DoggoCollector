//
//  Motion.swift
//  DoggoCollector
//
//  Shared curves for the camera morph (pill → viewfinder → Gotcha card and
//  back), used by both CollectionView and DogGalleryView so the two cameras
//  move identically.
//
//  An ease-out, not a spring: cubic-bezier(0.22, 1, 0.36, 1) — roughly
//  "easeOutQuint". It leaves at full speed and spends the back ~40% of the
//  duration gently landing, which reads as slick and settled. By ~70% of the
//  duration the shape is within 0.2% of its final size, which is why the
//  live feed is revealed at `feedRevealFraction` rather than waiting for the
//  (visually invisible) last few frames.
//
//  Trade-off vs the old critically-damped springs: a timing curve doesn't
//  carry velocity into an interruption (tapping back mid-grow retargets from
//  the current position at zero speed). The morph is short enough that
//  this is barely perceptible; the landing feel was the priority.
//

import SwiftUI

enum DoggoMotion {
    private static func easeOut(_ duration: Double) -> Animation {
        .timingCurve(0.22, 1, 0.36, 1, duration: duration)
    }

    /// Pill → viewfinder.
    static let cameraOpenDuration: Double = 0.55
    static let cameraOpen = easeOut(cameraOpenDuration)
    /// Viewfinder → pill.
    static let cameraClose = easeOut(0.5)
    /// Viewfinder → Gotcha card, and card → pill.
    static let morph = easeOut(0.5)

    /// When to mount the live camera feed, as a fraction of the open duration:
    /// the growth is visually complete here, so the heavy camera view setup
    /// never lands on a frame that's still animating.
    static let feedRevealFraction: Double = 0.72
    static let feedReveal = Animation.easeOut(duration: 0.22)
}

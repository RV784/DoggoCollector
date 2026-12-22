//
//  LivingBackground.swift
//  DoggoCollector
//
//  The app's background: large soft colour blobs drifting freely around the
//  whole screen over a light base — a "lava lamp" — optionally taking its
//  colours from the photos on screen (see DogPalette) and cycling through
//  them every few seconds.
//
//  How it's drawn: a TimelineView (15 fps cap) drives a SwiftUI Canvas that
//  fills one light base and then 5 radial-gradient blobs. Each blob follows
//  its own path made of two sines per axis at unrelated frequencies, so it
//  wanders the whole screen without visibly repeating. Radial gradients are
//  soft by construction — no full-screen blur pass needed — so it's cheap:
//  6 fills per frame on the GPU.
//
//  Why not MeshGradient (the first version): a mesh ties each colour to a
//  grid point, so colours can only wobble around fixed spots, never travel
//  across the screen. CAGradientLayer can't do free-moving soft shapes, and a
//  Metal shader is overkill for this.
//
//  Why only 15 fps: every redraw makes all the Liquid Glass above it re-blur,
//  which costs far more than these fills. Blobs this soft and slow don't need
//  more. Same reason the colours change every few seconds, not constantly.
//
//  Paused while off screen, while covered (`isPaused`), while the app is inactive, and in Low Power Mode.
//  Reduce Motion: blobs hold still; colour changes still fade (a fade isn't motion).
//

import SwiftUI

/// Four text-safe colours a background is built from, most dominant first.
/// Components are sRGB 0…1. Light enough for `DoggoColor.ink` text.
nonisolated struct BackgroundPalette: Equatable, Hashable, Sendable {
    var colors: [SIMD3<Float>]   // always exactly `count`

    static let count = 4

    init(_ colors: [SIMD3<Float>]) {
        precondition(!colors.isEmpty)
        // Pad by cycling so every palette has the same shape.
        self.colors = (0..<Self.count).map { colors[$0 % colors.count] }
    }

    subscript(i: Int) -> SIMD3<Float> { colors[((i % Self.count) + Self.count) % Self.count] }

    /// The Sunny Fetch default — marigold, peach, butter and cream.
    static let sunny = BackgroundPalette([
        .rgb(0xF9C46E), .rgb(0xF6B99A), .rgb(0xFBE09A), .rgb(0xFDE9CF),
    ])

    /// For screens with no photos to take colours from (Nearby Care): four
    /// Sunny Fetch moods to step through — marigold, a calm sage-and-sky
    /// "care" look, peach, and butter-lavender. All built from the app's own
    /// accent colours, so it still reads as this app.
    static let careCycle: [BackgroundPalette] = [
        sunny,
        BackgroundPalette([.rgb(0xBFE3B0), .rgb(0xA9DCE8), .rgb(0xF9D48E), .rgb(0xEAF4E2)]),
        BackgroundPalette([.rgb(0xF6B99A), .rgb(0xF9C46E), .rgb(0xF2A7A9), .rgb(0xFDE6D6)]),
        BackgroundPalette([.rgb(0xFBE09A), .rgb(0xD6CCEF), .rgb(0xA9DCE8), .rgb(0xFBF1DC)]),
    ]

    /// The palest colour, lifted further — the base the blobs float on.
    var base: SIMD3<Float> {
        let lightest = colors.max { Self.luma($0) < Self.luma($1) } ?? colors[0]
        return lightest.mixed([1, 0.98, 0.94], 0.55)
    }

    func mixed(with other: BackgroundPalette, _ t: Float) -> BackgroundPalette {
        BackgroundPalette(zip(colors, other.colors).map { $0.mixed($1, t) })
    }

    private static func luma(_ c: SIMD3<Float>) -> Float { 0.299 * c.x + 0.587 * c.y + 0.114 * c.z }
}

nonisolated extension SIMD3 where Scalar == Float {
    static func rgb(_ hex: UInt32) -> SIMD3<Float> {
        SIMD3(Float((hex >> 16) & 0xFF), Float((hex >> 8) & 0xFF), Float(hex & 0xFF)) / 255
    }
    func mixed(_ other: SIMD3<Float>, _ t: Float) -> SIMD3<Float> { self + (other - self) * t }
    var color: Color { Color(.sRGB, red: Double(x), green: Double(y), blue: Double(z)) }
}

struct LivingBackground: View {
    /// One palette = a fixed look. Several = the background steps through
    /// them every `interval` seconds (the photos on screen, one after another).
    var palettes: [BackgroundPalette]
    var interval: Double = 4.5
    /// Set while something covers this background (the camera, Gotcha).
    var isPaused = false

    init(palette: BackgroundPalette = .sunny) {
        palettes = [palette]
    }

    init(cycling palettes: [BackgroundPalette], interval: Double = 4.5, isPaused: Bool = false) {
        self.palettes = palettes.isEmpty ? [.sunny] : palettes
        self.interval = interval
        self.isPaused = isPaused
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    /// Crossfade state: fading from `from` to `target`, started at `changedAt`.
    @State private var from: BackgroundPalette?
    @State private var target: BackgroundPalette?
    @State private var changedAt = Date.distantPast
    @State private var isOnScreen = false

    private static let crossfade: Double = 1.5

    private var animating: Bool {
        isOnScreen && !isPaused && scenePhase == .active && !PowerMode.shared.isLow
    }

    private struct StepKey: Equatable {
        let palettes: [BackgroundPalette]
        let animating: Bool
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 15, paused: !animating)) { context in
            let date = context.date
            let palette = displayed(at: date)
            let t = reduceMotion ? 0 : date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in Self.draw(in: &ctx, size: size, palette: palette, time: t) }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { isOnScreen = true }
        .onDisappear { isOnScreen = false }
        // Steps through the palettes; restarts whenever the set changes, or
        // when animation stops or resumes (then it carries on from the colour
        // it was showing).
        .task(id: StepKey(palettes: palettes, animating: animating)) {
            var index = target.flatMap { palettes.firstIndex(of: $0) } ?? 0
            fade(to: palettes[index])
            guard animating, palettes.count > 1 else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(interval))
                guard !Task.isCancelled else { return }
                index = (index + 1) % palettes.count
                fade(to: palettes[index])
            }
        }
    }

    private func fade(to palette: BackgroundPalette) {
        guard palette != target else { return }
        let now = Date.now
        // No fade on first appearance, nor while paused — a stopped timeline
        // would freeze it partway.
        from = target == nil || !animating ? nil : displayed(at: now)
        target = palette
        changedAt = now
    }

    private func displayed(at date: Date) -> BackgroundPalette {
        let target = target ?? palettes[0]
        guard let from else { return target }
        let t = min(max(date.timeIntervalSince(changedAt) / Self.crossfade, 0), 1)
        return from.mixed(with: target, Float(t * t * (3 - 2 * t)))   // smoothstep
    }

    // MARK: - Drawing

    /// Each blob: which palette colour, how big (× the screen's longer side),
    /// and its own frequencies/phases so no two move together.
    private struct Blob {
        let colorIndex: Int
        let radius: Double
        let fx: (Double, Double), fy: (Double, Double)
        let px: (Double, Double), py: (Double, Double)
    }

    // Frequencies in rad/s: a blob takes roughly 10–25s to cross the screen.
    private static let blobs: [Blob] = [
        Blob(colorIndex: 0, radius: 0.62, fx: (0.31, 0.73), fy: (0.23, 0.61), px: (0.0, 1.7), py: (2.3, 0.4)),
        Blob(colorIndex: 1, radius: 0.55, fx: (0.27, 0.67), fy: (0.33, 0.57), px: (2.9, 0.8), py: (1.1, 3.6)),
        Blob(colorIndex: 2, radius: 0.50, fx: (0.36, 0.59), fy: (0.21, 0.78), px: (4.4, 2.2), py: (5.0, 1.9)),
        Blob(colorIndex: 3, radius: 0.48, fx: (0.19, 0.81), fy: (0.37, 0.53), px: (1.3, 5.5), py: (3.8, 0.2)),
        Blob(colorIndex: 0, radius: 0.40, fx: (0.41, 0.64), fy: (0.29, 0.71), px: (5.9, 3.1), py: (0.7, 4.7)),
    ]

    private static func draw(in ctx: inout GraphicsContext, size: CGSize, palette p: BackgroundPalette, time t: Double) {
        ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(p.base.color))

        let span = max(size.width, size.height)
        for blob in blobs {
            // Two sines per axis → a smooth, non-repeating wander over the
            // whole screen, reaching a little past each edge.
            let x = 0.5 + 0.42 * sin(t * blob.fx.0 + blob.px.0) + 0.16 * sin(t * blob.fx.1 + blob.px.1)
            let y = 0.5 + 0.42 * sin(t * blob.fy.0 + blob.py.0) + 0.16 * sin(t * blob.fy.1 + blob.py.1)
            let center = CGPoint(x: x * size.width, y: y * size.height)
            let r = blob.radius * span
            let color = p[blob.colorIndex].color
            ctx.fill(
                Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r)),
                with: .radialGradient(
                    Gradient(stops: [
                        .init(color: color.opacity(0.95), location: 0),
                        .init(color: color.opacity(0.55), location: 0.45),
                        .init(color: color.opacity(0), location: 1),
                    ]),
                    center: center, startRadius: 0, endRadius: r))
        }
    }
}

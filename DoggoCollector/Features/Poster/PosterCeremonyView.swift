//
//  PosterCeremonyView.swift
//  DoggoCollector
//
//  The ~5.3-second assembly — the loading state for the trait pass, made worth
//  watching. The dog's photos fly off the pre-flight grid into a ring, orbit,
//  gather into a deck, and the dog lifts out; the colour floods up and the
//  poster builds itself band by band. Timings, easings and haptics are the v2
//  design's (poster_maker_design_extract.md), slowed slightly for admiration:
//
//    orbit 0.55→1.90 · converge flash 1.90 · deck lands 2.15 · hero lifts 2.24
//    · wash 2.88 · polaroids peel 3.12 / 3.23 · kicker slams 3.55 · name slams
//    3.77 (the climax haptic) · chips 4.07 / 4.20 / 4.33 · facts 4.43 · contact
//    4.60 · footer 4.77 · settle 5.02 · done 5.30.
//
//  It builds the REAL poster: PosterView driven by a `PosterReveal`, so the
//  last frame of the ceremony is the finished poster — nothing cross-fades
//  over a look-alike, and the two can't drift apart. The card sits in the
//  shared PosterStage from the first frame, exactly where the editor shows it.
//
//  Reliability first (standing user feedback): one monotonic `.task` timeline
//  flipping flags forward — no repeatForever, nothing that can fade back out.
//

import SwiftUI

struct PosterCeremonyView: View {
    struct SwarmTile: Identifiable { let id: UUID; let image: UIImage? }

    let model: PosterRenderModel
    /// Where the card sits — the same stage the editor uses.
    let stage: PosterStage
    /// The dog's photos, carried with their ids so each tile can
    /// matched-geometry from its exact pre-flight grid cell into the ring.
    let swarmTiles: [SwarmTile]
    /// Shared with PosterPreflightView's grid so the flight is one continuous
    /// element, not a cross-fade.
    var tileNS: Namespace.ID
    /// For the side panel's running commentary (split and tabletop poses).
    var dogName: String = ""
    var photoCount: Int = 0
    /// What Scout reads off the photos, ticked off as the ring orbits.
    var readings: [String] = []
    var reduceMotion: Bool
    var onFinished: () -> Void

    // Swarm: the ring the grid photos fly into, then rotate and collapse.
    @State private var swarmR: CGFloat = 150      // ring radius (poster points); → 0 to converge
    @State private var orbitAngle: Double = 0     // ring rotation (the orbit)
    @State private var swarmFade = false          // fades as the dog lifts out
    /// The ring orbits the card's centre; as it collapses, the deck slides to
    /// where the hero lands (off-centre in the photo-led trio).
    @State private var gatherAtHero = false
    @State private var flashIn = false
    @State private var bgGround = false
    /// The poster's bands, revealed one at a time.
    @State private var reveal = PosterReveal.hidden(reduceMotion: false)
    @State private var controlsGone = false
    /// How many readings have ticked; then "building", then "ready".
    @State private var readCount = 0
    /// The commentary arrives once the pre-flight has finished leaving, so
    /// the two never overlap mid-swap.
    @State private var listIn = false
    @State private var building = false
    @State private var ready = false
    @State private var progress: CGFloat = 0
    @State private var didFinish = false

    // Haptic triggers.
    @State private var hLight = false
    @State private var hRigid = false
    @State private var hSoft = false
    @State private var hHeavy = false
    @State private var hSuccess = false

    private var a: PosterAccent { model.accent }

    var body: some View {
        ZStack(alignment: .topLeading) {
            backdrop

            // The pre-flight's dark photo card stays put until the colour
            // floods it, so the photos orbit on the very card they left.
            if stage.isStudioLayout {
                RoundedRectangle(cornerRadius: stage.cornerRadius, style: .continuous)
                    .fill(Color(hex: 0x241D17))
                    .overlay(RoundedRectangle(cornerRadius: stage.cornerRadius, style: .continuous)
                        .strokeBorder(.white.opacity(0.06), lineWidth: 1))
                    .opacity(bgGround ? 0 : 1)
                    .placed(in: stage.posterRect)
            }

            // Beside the card, what's happening: Scout reading the photos.
            if stage.mode == .split || stage.mode == .tabletop {
                PosterReadingList(dogName: dogName, photoCount: photoCount, readings: readings,
                                  readCount: readCount, building: building, ready: ready, onLight: bgGround)
                    .opacity(listIn && !controlsGone ? 1 : 0)
                    .placed(in: stage.controlsRect)
            }

            // A phone has no side panel: one line of what Scout's spotting,
            // over the dark stage while the photos orbit.
            if stage.mode == .phone, !readings.isEmpty {
                PosterPhoneReading(readings: readings, readCount: readCount)
                    .opacity(listIn && !building ? 1 : 0)
                    .position(x: stage.screen.width / 2, y: stage.skipCenter.y - 64)
            }

            // The card is at its final position from the first frame, and
            // never moves when the ceremony hands off.
            PosterCard(stage: stage, accent: a, groundOpacity: bgGround ? 1 : 0) {
                ZStack(alignment: .topLeading) {
                    PosterView(model: model, reveal: reveal)
                    flashLayer
                }
            }

            // The swarm flies in screen space (not inside the card) so photos
            // leaving grid cells outside the card — the right pane, the bottom
            // half — aren't clipped mid-flight.
            swarmLayer

            progressBar
            skipButton
        }
        .ignoresSafeArea()
        .sensoryFeedback(.impact(weight: .light), trigger: hLight)
        .sensoryFeedback(.impact(weight: .heavy, intensity: 0.7), trigger: hRigid)
        .sensoryFeedback(.impact(weight: .light, intensity: 0.6), trigger: hSoft)
        .sensoryFeedback(.impact(weight: .heavy, intensity: 1.0), trigger: hHeavy)
        .sensoryFeedback(.success, trigger: hSuccess)
        .onAppear { reveal.reduceMotion = reduceMotion }
        .task { await run() }
    }

    /// Dark while the photos orbit; floods to the poster's ground with the wash.
    private var backdrop: some View {
        ZStack {
            Color(hex: 0x17120E)
            Group {
                if stage.isStudioLayout {
                    PosterStageBackdrop(accent: a)
                } else {
                    PosterPhoneBackdrop(accent: a, posterRect: stage.posterRect)
                }
            }
            .opacity(bgGround ? 1 : 0)
        }
        .ignoresSafeArea()
    }

    // Skip sits where its successor lands once the poster is built.
    private var skipButton: some View {
        Button(action: skip) {
            Text("Skip")
                .font(PosterFont.nunito(13, weight: .extraBold))
                .foregroundStyle(PosterPurpose.cream)
                .padding(.horizontal, 15).padding(.vertical, 7)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(.white.opacity(0.3), lineWidth: 1))
        }
        .fixedSize()
        .opacity(controlsGone ? 0 : 1)
        .position(stage.skipCenter)
    }

    @ViewBuilder
    private var progressBar: some View {
        let track = Capsule().fill(PosterPurpose.cream.opacity(0.2))
            .overlay(alignment: .leading) {
                GeometryReader { g in
                    Capsule().fill(DoggoColor.marigold).frame(width: g.size.width * progress)
                }
            }
            .opacity(controlsGone ? 0 : 1)
        if stage.isStudioLayout {
            // A thin capsule along the card's foot.
            let r = stage.posterRect
            track.frame(width: r.width - 48, height: 3)
                .offset(x: r.minX + 24, y: r.maxY - 14)
        } else {
            track.frame(width: stage.screen.width - 40, height: 3)
                .offset(x: 20, y: stage.screen.height - stage.insets.bottom - 6)
        }
    }

    // MARK: - Swarm

    private var swarmLayer: some View {
        let n = max(1, swarmTiles.count)
        let r = stage.posterRect
        let s = stage.scale
        // Ring centred where the dog will lift out of the deck.
        let hero = PosterView.heroCentre(model.purpose, layout: model.layout)
        let orbitX = gatherAtHero ? hero.x : PosterView.width / 2
        let centre = CGPoint(x: r.minX + orbitX * s, y: r.minY + hero.y * s)
        return ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(Array(swarmTiles.enumerated()), id: \.element.id) { i, tile in
                let base = (Double(i) / Double(n)) * 2 * .pi
                // Slight per-tile radius jitter so the ring reads organic, not
                // mechanical.
                let rx = swarmR * s * (1 + Double((i * 13) % 7 - 3) / 55)
                let ry = swarmR * s * 1.05 * (1 + Double((i * 17) % 7 - 3) / 55)
                let ang = base + orbitAngle
                swarmTile(tile)
                    .position(x: centre.x + cos(ang) * rx, y: centre.y + sin(ang) * ry)
            }
        }
        .allowsHitTesting(false)
    }

    /// Tiles keep a readable size on the smallest cards.
    private var tileScale: CGFloat { min(max(stage.scale, 0.7), 1) }

    @ViewBuilder
    private func swarmTile(_ tile: SwarmTile) -> some View {
        // Straightens as the deck converges (radius shrinks).
        let tilt = swarmR < 30 ? 0 : Double((abs(tile.id.hashValue) % 15) - 7)
        let body = swarmTileBody(tile)
            .rotationEffect(.degrees(tilt))
            .opacity(swarmFade ? 0 : 1)
        if reduceMotion {
            body
        } else {
            // The one continuous element: each tile flies from its exact
            // pre-flight grid cell (the matched source) into this ring position.
            body.matchedGeometryEffect(id: "swarmtile-\(tile.id)", in: tileNS, isSource: false)
        }
    }

    private func swarmTileBody(_ tile: SwarmTile) -> some View {
        Group {
            if let img = tile.image {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                Rectangle().fill(LinearGradient(colors: [a.tint, a.accent.opacity(0.7)],
                                                startPoint: .topLeading, endPoint: .bottomTrailing))
            }
        }
        .frame(width: 92 * tileScale, height: 112 * tileScale)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(PosterPurpose.cream.opacity(0.92), lineWidth: 3))
        .shadow(color: .black.opacity(0.5), radius: 12, y: 11)
    }

    /// Converge flash — the single soft pulse as the deck lands (poster space).
    @ViewBuilder
    private var flashLayer: some View {
        if flashIn && !reduceMotion {
            KeyframeAnimator(initialValue: FlashFrame(scale: 0.3, opacity: 0), trigger: flashIn) { f in
                Circle()
                    .fill(RadialGradient(colors: [Color(hex: 0xFFD696).opacity(0.5), .clear],
                                         center: .center, startRadius: 0, endRadius: 90))
                    .frame(width: 180, height: 180)
                    .scaleEffect(f.scale)
                    .opacity(f.opacity)
            } keyframes: { _ in
                KeyframeTrack(\FlashFrame.opacity) {
                    LinearKeyframe(0.85, duration: 0.248)
                    LinearKeyframe(0, duration: 0.372)
                }
                KeyframeTrack(\FlashFrame.scale) {
                    CubicKeyframe(2.4, duration: 0.62)
                }
            }
            .position(PosterView.heroCentre(model.purpose, layout: model.layout))
            .allowsHitTesting(false)
        }
    }

    // MARK: - Timeline

    private func run() async {
        await sleep(0.05); hLight.toggle()
        withAnimation(.linear(duration: 5.15)) { progress = 1 }

        // The photos have flown from their exact grid cells into the ring
        // (matched geometry, riding the pre-flight → ceremony swap). Let that
        // flight settle, then orbit, then collapse the ring into a deck.
        await sleep(0.50)                                                    // 0.55 flight settled
        if !reduceMotion { withAnimation(.easeInOut(duration: 1.35)) { orbitAngle = 1.7 } }
        withAnimation(.easeOut(duration: 0.35)) { listIn = true }
        // Scout reads the photos while they orbit — one tick per trait,
        // spread across the orbit (1.35s).
        let step = 1.35 / Double(max(readings.count, 1) + 1)
        for _ in readings {
            await sleep(step)
            withAnimation(.snappy(duration: 0.3)) { readCount += 1 }
        }
        await sleep(step)                                                    // 1.90 orbit
        withAnimation(.easeIn(duration: 0.30)) { swarmR = 0; gatherAtHero = true }   // deck converges
        withAnimation(.easeOut(duration: 0.62)) { flashIn = true }
        await sleep(0.20); hRigid.toggle()                                   // ~2.15 deck lands
        await sleep(0.09)
        withAnimation(.timingCurve(0.2, 0.86, 0.3, 1, duration: 0.72)) { reveal.hero = true }   // 2.24
        withAnimation(.snappy(duration: 0.3)) { building = true }
        withAnimation(.easeOut(duration: 0.4)) { swarmFade = true }          // deck fades as the dog lifts
        await sleep(0.64)                                                    // 2.88 colour floods
        withAnimation(.timingCurve(0.2, 0.9, 0.3, 1, duration: 0.56)) { reveal.ground = true }
        withAnimation(.easeInOut(duration: 0.6)) { bgGround = true }
        await sleep(0.08); hSoft.toggle()                                    // 2.96
        await sleep(0.16); withAnimation(peelCurve) { reveal.peelL = true }  // 3.12
        await sleep(0.11); withAnimation(peelCurve) { reveal.peelR = true }  // 3.23
        // Assembly — deliberately unhurried, a beat between each element.
        await sleep(0.32); withAnimation(slamSpring) { reveal.kicker = true }   // 3.55
        await sleep(0.22); withAnimation(slamSpring) { reveal.name = true }; hHeavy.toggle()   // 3.77 climax
        await sleep(0.30); withAnimation(popSpring) { reveal.chips[0] = true }  // 4.07
        await sleep(0.13); withAnimation(popSpring) { reveal.chips[1] = true }  // 4.20
        await sleep(0.13); withAnimation(popSpring) { reveal.chips[2] = true }  // 4.33
        await sleep(0.10); withAnimation(popSpring) { reveal.block = true }     // 4.43
        await sleep(0.17); withAnimation(popSpring) { reveal.bar = true }       // 4.60
        await sleep(0.17); withAnimation(.easeOut(duration: 0.42)) { reveal.sig = true }   // 4.77
        withAnimation(.snappy(duration: 0.3)) { ready = true }
        await sleep(0.13); withAnimation(.easeOut(duration: 0.3)) { controlsGone = true }  // 4.90
        await sleep(0.12); hSuccess.toggle()                                 // 5.02 settle
        await sleep(0.28); finish()                                          // 5.30
    }

    private func skip() {
        guard !didFinish else { return }
        withAnimation(.easeInOut(duration: 0.26)) {
            var all = PosterReveal.complete
            all.reduceMotion = reduceMotion
            reveal = all
            swarmFade = true
            bgGround = true
            readCount = readings.count
            listIn = true
            building = true
            ready = true
            controlsGone = true
            progress = 1
        }
        hHeavy.toggle()
        Task { await sleep(0.26); finish() }
    }

    private func finish() {
        guard !didFinish else { return }
        didFinish = true
        onFinished()
    }

    private func sleep(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }

    private var peelCurve: Animation { .timingCurve(0.2, 0.9, 0.3, 1, duration: 0.56) }
    private var slamSpring: Animation { .spring(response: 0.42, dampingFraction: 0.64) }
    private var popSpring: Animation { .spring(response: 0.38, dampingFraction: 0.68) }

    struct FlashFrame { var scale: CGFloat; var opacity: Double }
}

/// The phone's one-line version of the reading list: the latest thing Scout
/// spotted, replacing the last as each one ticks.
private struct PosterPhoneReading: View {
    let readings: [String]
    let readCount: Int

    private var current: String {
        readCount == 0 ? "Reading the photos" : readings[min(readCount, readings.count) - 1]
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: readCount == 0 ? "circle.dotted" : "checkmark.circle.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(DoggoColor.marigold)
                .contentTransition(.symbolEffect(.replace))
            Text("SCOUT SPOTTED")
                .font(PosterFont.nunito(10, weight: .extraBold)).tracking(1.4)
                .foregroundStyle(Color(hex: 0x8E7D64))
            Text(current)
                .font(PosterFont.baloo(16, weight: .bold))
                .foregroundStyle(Color(hex: 0xFFF6E7))
                .lineLimit(1)
                .contentTransition(.interpolate)
        }
        .padding(.horizontal, 16).padding(.vertical, 9)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.18), lineWidth: 1))
        .fixedSize()
    }
}

/// The split and tabletop poses' side panel during the ceremony: Scout reading
/// the dog's photos, ticking off each trait it finds, then building the
/// poster. Cream on the dark stage, ink once the colour floods in.
private struct PosterReadingList: View {
    let dogName: String
    let photoCount: Int
    let readings: [String]
    let readCount: Int
    let building: Bool
    let ready: Bool
    /// The stage has flooded to the poster's light ground.
    let onLight: Bool

    private var text: Color { onLight ? PosterPurpose.ink : Color(hex: 0xFFF6E7) }
    private var muted: Color { onLight ? PosterPurpose.ink.opacity(0.45) : Color(hex: 0x8E7D64) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 0)
            Text("SCOUT IS READING")
                .font(PosterFont.nunito(10.5)).tracking(1.8)
                .foregroundStyle(muted)
            Text(photoCount > 0 ? "\(dogName)\u{2019}s \(photoCount) photos" : "\(dogName)\u{2019}s photos")
                .font(PosterFont.baloo(28))
                .foregroundStyle(text)
                .lineLimit(1).minimumScaleFactor(0.7)
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(readings.enumerated()), id: \.offset) { i, reading in
                    row(done: i < readCount, text: reading)
                }
                row(done: ready, text: ready ? "Poster ready" : "Building the poster",
                    dim: !building)
            }
            .padding(.top, 20)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.easeInOut(duration: 0.6), value: onLight)
    }

    private func row(done: Bool, text label: String, dim: Bool = false) -> some View {
        HStack(spacing: 12) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle.dotted")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(done ? DoggoColor.marigold : muted)
                .contentTransition(.symbolEffect(.replace))
            Text(label)
                .font(PosterFont.baloo(18, weight: .bold))
                .foregroundStyle(done ? text : muted)
                .contentTransition(.interpolate)
        }
        .opacity(dim ? 0.35 : 1)
    }
}

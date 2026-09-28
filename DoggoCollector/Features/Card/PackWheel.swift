//
//  PackWheel.swift
//  DoggoCollector
//
//  The Gotcha screen's "Who's this?" picker as a Digital-Crown-style drum,
//  for iPhone Duo when the system has moved its bars to the side (the folded
//  outer display, and the inner display in landscape) — decisions #47/#48.
//
//  It lives in the vertical bar's own column, under the system's ✕, rather
//  than inside the bar: bar items are small fixed-size controls that overflow
//  into a menu when they don't fit, so a scrolling wheel can't be one.
//
//  The drum: every card (photo + name) is a face of one cylinder, butted
//  against the cards above and below it. A card's scroll distance from the
//  centre is ARC LENGTH on that cylinder, so its angle is θ = d / R; it's
//  drawn where that angle actually projects (R·sinθ), tipped back by θ in
//  3D, and dims toward the rim, disappearing past it. "+ New" is the top
//  face and the pack runs below it; the wheel stops at either end (it used
//  to loop — removed on request). Each card that clicks into the centre
//  window gives one crisp rigid tick and a synthesised "tik" (TickPlayer).
//

import SwiftUI

struct PackWheel: View {
    /// The pack, already ranked likeliest match first.
    let dogs: [CaughtDog]
    /// nil = "New".
    @Binding var selectedDogID: UUID?

    /// A card is a photo with the name beneath it.
    var cardHeight: CGFloat = 76

    /// Index into the looped list, of the card in the centre window.
    @State private var centered: Int?
    @State private var ticker = TickPlayer()
    /// True while the opening "this turns" hint plays — it moves the wheel
    /// without selecting, ticking or buzzing.
    @State private var isHinting = false

    private static let turn = Animation.snappy(duration: 0.3)
    /// One pass: "+ New" at the top, then the pack — the wheel stops at
    /// either end rather than looping (user call; the ends read clearly).
    private static let loops = 1

    /// "New" first, then the pack.
    private var faces: [CaughtDog?] { [nil] + dogs.map(Optional.some) }
    private var count: Int { faces.count * Self.loops }

    var body: some View {
        GeometryReader { geo in
            // The visible half of the drum spans the column, so R = H/2. The
            // scroll viewport's edges map to EXACTLY ±90° (k = π/H rad per
            // point): a face is fully round the rim precisely as it leaves
            // the viewport. (With θ = d/R instead, faces left the viewport —
            // and got unloaded/clipped — at only ~57°, still half-visible,
            // so they vanished abruptly.) Each face therefore takes
            // `slot = cardHeight·2/π` points of scroll: the arc a card-high
            // face covers on this drum.
            let height = geo.size.height
            let radius = height / 2
            let k = Double.pi / max(height, 1)
            let slot = cardHeight * 2 / .pi
            let margin = max((height - slot) / 2, 0)
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(0..<count, id: \.self) { index in
                        card(faces[index % faces.count], index: index, width: geo.size.width,
                             radius: radius, k: k, slot: slot)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .contentMargins(.vertical, margin, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned(limitBehavior: .never))
            .scrollPosition(id: $centered, anchor: .center)
            // The centre window: whatever sits in it is the choice.
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(DoggoColor.marigold, lineWidth: 3)
                    .frame(width: geo.size.width + 4, height: cardHeight + 4)
                    .shadow(color: DoggoColor.marigold.opacity(0.4), radius: 8)
                    .allowsHitTesting(false)
            }
        }
        // Crown detents: one crisp tick per card that clicks into the window.
        .sensoryFeedback(.impact(flexibility: .rigid, intensity: 0.8), trigger: centered) { _, _ in !isHinting }
        .onAppear {
            centered = nearestIndex(for: selectedDogID, around: 0)
            ticker.prepare()
        }
        .onDisappear { ticker.stop() }
        // A hint that the wheel turns: once the screen has settled, roll down
        // one card and back — only when there's enough pack to be worth it.
        .task {
            guard dogs.count > 2 else { return }
            try? await Task.sleep(for: .milliseconds(900))
            guard let start = centered, !Task.isCancelled else { return }
            isHinting = true
            withAnimation(.snappy(duration: 0.42)) { centered = start + 1 }
            try? await Task.sleep(for: .milliseconds(520))
            withAnimation(.snappy(duration: 0.42)) { centered = start }
            try? await Task.sleep(for: .milliseconds(460))
            isHinting = false
        }
        .onChange(of: centered) { old, index in
            guard let index, !isHinting else { return }
            // The detent's sound: tik, with every card that clicks into the
            // window (not on the initial placement).
            if old != nil { ticker.tick() }
            let dog = faces[index % faces.count]?.id
            // Animated, so everything that depends on the choice (the title,
            // the pills ⇄ gallery line, the button) transitions with the turn.
            if dog != selectedDogID {
                withAnimation(.snappy(duration: 0.32)) { selectedDogID = dog }
            }
        }
        // Chosen from elsewhere (the "Looks like…?" nudge): turn to the
        // nearest copy of it, so the wheel moves the short way round.
        .onChange(of: selectedDogID) { _, dog in
            guard let current = centered, faces[current % faces.count]?.id != dog else { return }
            withAnimation(Self.turn) { centered = nearestIndex(for: dog, around: current) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Who's this? Turn to choose")
    }

    private func nearestIndex(for dog: UUID?, around index: Int) -> Int {
        let face = faces.firstIndex { $0?.id == dog } ?? 0
        let n = faces.count
        let base = index - index % n + face
        return [base - n, base, base + n]
            .filter { (0..<count).contains($0) }
            .min { abs($0 - index) < abs($1 - index) } ?? base
    }

    private func card(_ dog: CaughtDog?, index: Int, width: CGFloat, radius: CGFloat,
                      k: Double, slot: CGFloat) -> some View {
        let height = cardHeight
        // One face of the drum: the photo, and the name beneath it, filling
        // the face edge to edge. Faces are separated only by a hairline, so
        // the column reads as one surface rather than a stack of tiles.
        return VStack(spacing: 0) {
            Group {
                if let dog { avatar(dog) } else { newFace }
            }
            .frame(width: width - 8, height: height - 24)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .padding(.top, 4)
            Text(dog?.name ?? "New")
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundStyle(DoggoColor.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: width - 8, height: 20)
        }
        .frame(width: width, height: height)
        // A clear Liquid Glass pane per face, lensing whatever colour the
        // background is showing — butted against its neighbours, so the
        // drum reads as one glass surface — with a soft shadow for depth.
        .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .shadow(color: .black.opacity(0.14), radius: 5, x: -1, y: 3)
        // Laid out in its slot of scroll; drawn at full face size and
        // projected below.
        .frame(height: slot)
        .visualEffect { view, proxy in
            // The face's centre sits d points along the drum's surface from
            // the viewport's centre: arc length, so its angle is θ = d / R.
            // (Both in the scroll view's own space — `bounds(of:)` is in the
            // face's local space, so only its size is usable.)
            let frame = proxy.frame(in: .scrollView(axis: .vertical))
            let viewport = proxy.bounds(of: .scrollView(axis: .vertical))?.size.height ?? 0
            let d = frame.midY - viewport / 2
            let theta = d * k
            // The face spans ±a of arc around θ.
            let a = Double(height / (2 * radius))
            // Exact orthographic projection of that arc: its two edges land
            // at R·sin(θ ± a), so neighbouring faces share edges exactly —
            // no gaps, no overlap. Height shrinks by cosθ; width doesn't
            // (the drum's axis runs across the column) beyond a whisper of
            // depth for faces turning away from the viewer.
            let facing = max(cos(theta), 0)
            let projectedCentre = radius * sin(theta) * cos(a)
            let projectedHeight = 2 * radius * facing * sin(a)
            // Perspective: faces turning away are farther from the eye, so
            // they narrow — clearly, at the rim (~0.62×), like a real drum.
            let depth = radius * (1 - facing)
            let widthScale = (1.6 * radius) / (1.6 * radius + depth)
            // Fades as it turns away, all the way to the rim — never a cut.
            let fade = min(1, facing / 0.55)
            return view
                .scaleEffect(x: widthScale, y: max(projectedHeight / height, 0.001))
                .offset(y: projectedCentre - d)
                // Lit from the front: the surface darkens as it turns away.
                .brightness(-0.3 * Double(1 - facing))
                .opacity(Double(fade * fade * (3 - 2 * fade)))
        }
        .id(index)
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(Self.turn) { centered = index } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(dog?.name ?? "New doggo")
        .accessibilityAddTraits(centered == index ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { withAnimation(Self.turn) { centered = index } }
    }

    private var newFace: some View {
        ZStack {
            DoggoColor.chipCream
            Image(systemName: "plus")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(DoggoColor.marigold)
        }
    }

    private func avatar(_ dog: CaughtDog) -> some View {
        Color.clear.overlay {
            if let image = PhotoDecoder.image(from: dog.coverImageData, size: .avatar, cacheKey: dog.coverCacheKey) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                PolkaDotPlaceholder(seed: dog.id.hashValue)
            }
        }
    }
}

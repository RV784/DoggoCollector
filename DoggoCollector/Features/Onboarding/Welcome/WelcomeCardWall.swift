//
//  WelcomeCardWall.swift
//  DoggoCollector
//
//  The moving wall that opens the app: the Pack's own cards, in columns that
//  drift slowly and forever, alternate columns in opposite directions (the
//  middle one up, its neighbours down). On appear, every card flies in from
//  the viewer: it starts huge and transparent, as if right in front of the
//  lens, and lands in its slot, staggered from the centre outward.
//
//  Someone with a pack sees their own dogs. Before that, the cards show the
//  photos bundled as `welcome-*.jpg` anywhere under DoggoCollector/Resources/
//  (none yet: a paw stands in), or play clips bundled as `welcome-*.mp4` or
//  `.mov`. Each clip gets ONE looping player, shared by every card showing it.
//

import AVFoundation
import SwiftUI

/// Where the cards are in their flight.
enum WelcomeWallPhase {
    /// Not yet visible — huge and transparent, "at the lens".
    case incoming
    /// In the grid, drifting.
    case landed
    /// Each column races off-screen in its own drift direction (the
    /// signed-in launch hand-off to the Pack screen).
    case departed
}

/// One card on the wall.
struct WallFace {
    var name: String
    var caption: String
    var image: UIImage?

    /// Nobody's real dogs: what a pack might look like.
    private static let examples = [
        ("Laddu", "Loves biscuits"), ("Kalu", "Guards the tea stall"), ("Rani", "Boss of the lane"),
        ("Moti", "Naps all day"), ("Bholu", "Everyone\u{2019}s friend"), ("Chikki", "Fast as anything"),
        ("Sheru", "Shy at first"), ("Golu", "Belly rubs, please"), ("Bittu", "Never misses lunch"),
    ]

    static let placeholders = examples.map { WallFace(name: $0.0, caption: $0.1) }

    /// The bundled photos on the example cards.
    static func bundled() async -> [WallFace] {
        let urls = ["jpg", "jpeg", "png", "heic"]
            .flatMap { Bundle.main.urls(forResourcesWithExtension: $0, subdirectory: nil) ?? [] }
            .filter { $0.lastPathComponent.hasPrefix("welcome-") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard !urls.isEmpty else { return placeholders }
        let images = await Task.detached { urls.map { UIImage(contentsOfFile: $0.path)?.preparingForDisplay() } }.value
        return placeholders.enumerated().map { i, face in
            WallFace(name: face.name, caption: face.caption, image: images[i % images.count])
        }
    }

    /// The person's own dogs. With only a few, blank cards fill the gaps
    /// rather than one dog filling the screen.
    static func pack(_ dogs: [CaughtDog]) async -> [WallFace] {
        var faces = dogs.compactMap { dog in
            PhotoDecoder.image(from: dog.coverImageData, size: .tile, cacheKey: dog.coverCacheKey)
                .map { WallFace(name: dog.name, caption: dog.classifiedDisplayBreed ?? dog.locationLabel, image: $0) }
        }
        while faces.count < 5 { faces.append(WallFace(name: "", caption: "")) }
        return faces
    }
}

struct WelcomeCardWall: View {
    var phase: WelcomeWallPhase
    var faces: [WallFace] = WallFace.placeholders

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var clips = WelcomeClips()
    /// When the columns started racing away (`.departed`).
    @State private var departStart: Date?

    /// How long the columns take to clear the screen once they depart.
    static let departDuration: TimeInterval = 0.85

    /// Points per second each column drifts.
    private let speed: CGFloat = 14

    var body: some View {
        GeometryReader { geo in
            let layout = WallLayout(size: geo.size)
            TimelineView(.animation(paused: reduceMotion)) { context in
                let time = context.date.timeIntervalSinceReferenceDate
                let departProgress = departStart.map {
                    min(max(context.date.timeIntervalSince($0) / Self.departDuration, 0), 1)
                } ?? 0
                HStack(alignment: .top, spacing: layout.spacing) {
                    ForEach(0..<layout.columns, id: \.self) { column in
                        columnView(column, layout: layout, time: time, departProgress: departProgress)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
        }
        .clipped()
        .onAppear { clips.play() }
        .onDisappear { clips.pause() }
        .onChange(of: phase) { _, newPhase in
            if newPhase == .departed, departStart == nil { departStart = .now }
        }
    }

    private func columnView(_ column: Int, layout: WallLayout, time: TimeInterval,
                            departProgress: Double) -> some View {
        let cycle = CGFloat(layout.cardsPerColumn) * (layout.cardHeight + layout.spacing)
        // Alternate directions outward from the middle column, which goes up.
        let goesUp = abs(column - layout.columns / 2) % 2 == 0
        // Each column starts at its own phase so rows never line up.
        let startPhase = CGFloat(column) * layout.cardHeight * 0.37
        let travel = reduceMotion ? 0 : (CGFloat(time) * speed + startPhase).truncatingRemainder(dividingBy: cycle)
        // Departure: the column keeps going the way it drifts, accelerating
        // (ease-in cubic) far enough that its whole two-cycle stack has left
        // the screen by the end — no wrap, so nothing comes back into view.
        let dash = CGFloat(pow(departProgress, 3)) * (cycle * 2 + layout.height)
        let offset = goesUp ? -travel - dash : travel - cycle + dash

        return VStack(spacing: layout.spacing) {
            // Twice round the cycle, so the wrap point is always off screen.
            ForEach(0..<(layout.cardsPerColumn * 2), id: \.self) { row in
                let index = row % layout.cardsPerColumn
                // 4 is coprime with both 5 and 9, so neighbours always differ.
                let number = column * 4 + index
                WelcomeCard(seed: number, face: faces[number % faces.count], clip: clips.player(for: number))
                    .frame(width: layout.columnWidth, height: layout.cardHeight)
                    .modifier(FlyIn(
                        // Cards stay landed while departing — they leave by
                        // scrolling, not by flying back at the viewer. (Reduce
                        // Motion has no drift to scroll with, so they fade.)
                        landed: reduceMotion ? phase != .departed : phase != .incoming,
                        from: layout.flyInOffset(column: column, row: row, offset: offset),
                        delay: layout.flyInDelay(column: column, row: row)
                    ))
            }
        }
        .offset(y: offset)
        .frame(width: layout.columnWidth, height: layout.height, alignment: .top)
    }
}

// MARK: - Layout

private struct WallLayout {
    let width: CGFloat
    let height: CGFloat
    let columns: Int
    let columnWidth: CGFloat
    let cardHeight: CGFloat
    let spacing: CGFloat = 14
    let cardsPerColumn: Int

    init(size: CGSize) {
        width = size.width
        height = size.height
        // Three on a phone, with the outer two cropped by the screen edges like
        // the reference; more (always odd, so there's a true middle column) on
        // a wide display such as the unfolded iPhone Duo.
        let target: CGFloat = size.width < 600 ? size.width * 0.36 : 210
        var count = max(3, Int((size.width / target).rounded()))
        if count % 2 == 0 { count += 1 }
        columns = count
        columnWidth = size.width < 600 ? size.width * 0.36 : (size.width - CGFloat(count - 1) * spacing) / CGFloat(count) * 1.05
        cardHeight = columnWidth * 1.55
        cardsPerColumn = max(3, Int(ceil(size.height / (cardHeight + spacing))) + 1)
    }

    /// Where a card starts its flight: pushed out from the screen centre, so
    /// scaled-up cards read as coming towards (and past) the viewer.
    func flyInOffset(column: Int, row: Int, offset: CGFloat) -> CGSize {
        let x = (CGFloat(column) - CGFloat(columns - 1) / 2) * (columnWidth + spacing)
        let y = CGFloat(row) * (cardHeight + spacing) + cardHeight / 2 + offset - height / 2
        return CGSize(width: x * 1.6, height: y * 1.6)
    }

    /// Centre cards land first, the edges last.
    func flyInDelay(column: Int, row: Int) -> Double {
        let dx = abs(Double(column) - Double(columns - 1) / 2)
        let dy = Double(row % cardsPerColumn) * 0.5
        return 0.05 + (dx + dy) * 0.07
    }
}

// MARK: - Fly-in

private struct FlyIn: ViewModifier {
    let landed: Bool
    let from: CGSize
    let delay: Double

    func body(content: Content) -> some View {
        content
            .scaleEffect(landed ? 1 : 2.6)
            .offset(landed ? .zero : from)
            .opacity(landed ? 1 : 0)
            .animation(.spring(response: 1.1, dampingFraction: 0.86).delay(delay), value: landed)
    }
}

// MARK: - A card

/// The Pack's card in miniature: the photo, and a pale strip with the name.
private struct WelcomeCard: View {
    let seed: Int
    let face: WallFace
    let clip: AVPlayer?

    private let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)

    var body: some View {
        VStack(spacing: 0) {
            Color.clear
                .overlay {
                    if let clip {
                        SharedPlayerView(player: clip)
                    } else if let image = face.image {
                        Image(uiImage: image).resizable().scaledToFill()
                    } else {
                        ZStack {
                            Color.white
                            PolkaDotPlaceholder(seed: seed)
                            Image(systemName: "pawprint.fill")
                                .font(.system(size: 46))
                                .foregroundStyle(.white)
                                .rotationEffect(.degrees(seed.isMultiple(of: 2) ? 14 : -12))
                        }
                    }
                }
                .clipped()
            if !face.name.isEmpty {
                VStack(alignment: .leading, spacing: 1) {
                    Text(face.name).font(DoggoFont.body(14, weight: .bold)).foregroundStyle(DoggoColor.ink)
                    Text(face.caption).font(DoggoFont.body(10.5, weight: .medium)).foregroundStyle(DoggoColor.inkMuted)
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(DoggoColor.cardWhite)
            }
        }
        .clipShape(shape)
        .background { shape.fill(DoggoColor.cardWhite).shadow(color: DoggoColor.ink.opacity(0.10), radius: 9, y: 5) }
    }
}

/// An AVPlayerLayer bound to a player shared with other cards.
private struct SharedPlayerView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.playerLayer.videoGravity = .resizeAspectFill
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ view: PlayerLayerView, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
    }

    static func dismantleUIView(_ view: PlayerLayerView, coordinator: ()) {
        view.playerLayer.player = nil
    }

    final class PlayerLayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}

// MARK: - Clips

/// The bundled welcome clips, one muted looping player each.
@MainActor
@Observable
final class WelcomeClips {
    private var players: [AVQueuePlayer] = []
    private var loopers: [AVPlayerLooper] = []

    init() {
        let urls = ["mp4", "mov"].flatMap { Bundle.main.urls(forResourcesWithExtension: $0, subdirectory: nil) ?? [] }
            .filter { $0.lastPathComponent.hasPrefix("welcome-") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        for url in urls {
            let player = AVQueuePlayer()
            player.isMuted = true
            // Never touch the shared audio session — silent clips, and the
            // user's own music keeps playing.
            player.preventsDisplaySleepDuringVideoPlayback = false
            loopers.append(AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url)))
            players.append(player)
        }
    }

    /// Nil when no clips are bundled: the card shows its photo.
    func player(for index: Int) -> AVPlayer? {
        players.isEmpty ? nil : players[index % players.count]
    }

    func play() { players.forEach { $0.play() } }
    func pause() { players.forEach { $0.pause() } }
}

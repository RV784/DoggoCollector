//
//  WelcomeCardWall.swift
//  DoggoCollector
//
//  The moving wall behind the Welcome screen (modelled on YouTube Music's
//  sign-in screen): tall rounded cards in columns that drift slowly and
//  forever, alternate columns in opposite directions (the middle one up, its
//  neighbours down). On appear, every card flies in from the viewer — it
//  starts huge and transparent, as if right in front of the lens, and lands
//  in its slot, staggered from the centre outward.
//
//  Cards play short street-dog clips when the app bundles any: drop files
//  named `welcome-*.mp4` / `welcome-*.mov` anywhere under
//  DoggoCollector/Resources/ and they're picked up automatically (the
//  synchronized group copies them into the bundle). Until then, cards show
//  warm Sunny-Fetch dummy art. Each clip gets ONE looping player, shared by
//  every card showing it (an AVPlayer can drive many AVPlayerLayers), so the
//  wall costs at most one decoder per distinct clip, not one per card.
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

struct WelcomeCardWall: View {
    var phase: WelcomeWallPhase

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
                WelcomeCard(seed: column * 31 + index, clip: clips.player(for: column * 7 + index))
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

private struct WelcomeCard: View {
    let seed: Int
    let clip: AVPlayer?

    private static let palettes: [(Color, Color)] = [
        (Color(red: 0.96, green: 0.65, blue: 0.14), Color(red: 0.88, green: 0.56, blue: 0.04)),
        (Color(red: 0.72, green: 0.88, blue: 0.92), Color(red: 0.49, green: 0.72, blue: 0.80)),
        (Color(red: 0.97, green: 0.81, blue: 0.76), Color(red: 0.90, green: 0.60, blue: 0.55)),
        (Color(red: 0.80, green: 0.91, blue: 0.75), Color(red: 0.55, green: 0.74, blue: 0.50)),
        (Color(red: 0.84, green: 0.80, blue: 0.94), Color(red: 0.62, green: 0.56, blue: 0.82)),
        (Color(red: 0.96, green: 0.89, blue: 0.66), Color(red: 0.86, green: 0.70, blue: 0.36)),
    ]
    private static let glyphs = ["🐕", "🐶", "🦮", "🐕‍🦺", "🐩"]

    var body: some View {
        let palette = Self.palettes[abs(seed) % Self.palettes.count]
        Color.clear
            .overlay {
                if let clip {
                    SharedPlayerView(player: clip)
                } else {
                    LinearGradient(colors: [palette.0, palette.1], startPoint: .top, endPoint: .bottom)
                        .overlay {
                            Text(Self.glyphs[abs(seed * 7 + seed / 4) % Self.glyphs.count])
                                .font(.system(size: 64))
                                .scaleEffect(x: seed % 2 == 0 ? 1 : -1)
                                .offset(y: CGFloat(seed % 5) * 6 - 12)
                        }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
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

    /// Nil when no clips are bundled — the card falls back to dummy art.
    func player(for index: Int) -> AVPlayer? {
        players.isEmpty ? nil : players[index % players.count]
    }

    func play() { players.forEach { $0.play() } }
    func pause() { players.forEach { $0.pause() } }
}

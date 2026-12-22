//
//  GalleryPlaybackView.swift
//  DoggoCollector
//
//  Cycles a dog's whole gallery in place: a live photo plays its movie
//  through, a plain photo holds for a beat with a slow zoom, and the view
//  crossfades on to the next one — looping forever while it's on screen.
//
//  Replaces the movie-only LoopingMovieView on cards. That one could only
//  show photos that HAD movies, so a gallery mixing live and plain photos
//  silently skipped every plain one; and its queue-recycling loop stalled on
//  a single-movie gallery, because AVQueuePlayer had already dropped the
//  finished item from `items()` by the time the end notification arrived, so
//  the "is this mine?" guard rejected it and nothing was ever re-enqueued.
//
//  Duration-driven rather than notification-driven: the movie's own duration
//  is read up front and simply slept through. That can't hang the way an
//  end-notification that never arrives can (a failed/missing movie just
//  advances on schedule), and it makes a one-slide gallery loop for free —
//  the run loop comes back around and replays it.
//

import SwiftUI
import AVFoundation

/// One step in a dog's gallery playback. The still is a closure, not bytes:
/// it's only read from the store when its decode isn't already cached, so a
/// remembered sequence (GallerySlideCache) never holds photo data in memory.
struct GallerySlide: Identifiable, Equatable {
    let id: String
    let movieURL: URL?
    /// The movie's byte count: a repaired movie keeps its URL, and this is
    /// what tells a playing card to load it again.
    let movieVersion: Int
    let imageData: () -> Data?

    var isMovie: Bool { movieURL != nil }

    static func == (a: GallerySlide, b: GallerySlide) -> Bool {
        a.id == b.id && a.movieURL == b.movieURL && a.movieVersion == b.movieVersion
    }
}

extension [GallerySlide] {
    /// A lone plain photo is already drawn by the card's still — nothing to play.
    var hasPlayback: Bool { count > 1 || first?.isMovie == true }
}

enum GalleryPlaybackState {
    case playing
    /// Frozen where it is, ready to carry on (camera open, fling, Low Power).
    case paused
    /// Can't be seen: the movie is unloaded too, freeing its decoder.
    case offscreen
}

/// Runs one gallery sequence. Any number of GalleryPlaybackSurfaces can draw
/// it — a grid card draws the photo and its mirrored reflection from the same
/// player, so each movie is decoded once and the two can't drift apart.
@Observable
final class GalleryPlayback {
    private(set) var slides: [GallerySlide] = []
    private(set) var index = 0
    private(set) var zoomedIn = false
    private(set) var isShowingMovie = false

    /// One reused player for the whole sequence — `replaceCurrentItem` per
    /// movie slide rather than a fresh AVPlayer each time. Lazy, so a card
    /// with only photos never makes one.
    @ObservationIgnored private(set) lazy var player: AVPlayer = {
        let player = AVPlayer()
        player.isMuted = true
        return player
    }()
    /// The slide whose movie is loaded, so a pause resumes mid-movie.
    @ObservationIgnored private var loadedMovieID: String?
    @ObservationIgnored private var movieFinished = false
    @ObservationIgnored private var zoomedStillID: String?

    /// How long a plain photo holds. Long enough to read as "resting on this
    /// photo", short enough that a gallery still feels like it's moving.
    private static let stillHold: Double = 2.8
    static let crossfade: Double = 0.45

    var current: GallerySlide? {
        slides.indices.contains(index) ? slides[index] : nil
    }

    /// Runs until cancelled. Every change of slides or state cancels this and
    /// calls it again; it carries on from the current slide.
    func run(_ newSlides: [GallerySlide], state: GalleryPlaybackState, reduceMotion: Bool) async {
        if newSlides != slides {
            unload()
            slides = newSlides
            index = 0
        }
        switch state {
        case .offscreen:
            unload()
            return
        case .paused:
            if loadedMovieID != nil { player.pause() }
            return
        case .playing:
            break
        }
        guard slides.hasPlayback else { return }

        while !Task.isCancelled {
            guard let slide = current else { return }

            if let url = slide.movieURL {
                isShowingMovie = true
                await playThrough(url, id: slide.id)
            } else {
                isShowingMovie = false
                // Coming back from a pause on the same photo: leave its zoom.
                if zoomedStillID != slide.id {
                    zoomedStillID = slide.id
                    zoomedIn = false
                    if !reduceMotion {
                        withAnimation(.easeInOut(duration: Self.stillHold + Self.crossfade)) { zoomedIn = true }
                    }
                }
                try? await Task.sleep(for: .seconds(Self.stillHold))
            }

            guard !Task.isCancelled else { return }
            zoomedStillID = nil
            // One slide: loop it in place rather than advancing to itself,
            // which would fire a pointless crossfade.
            guard slides.count > 1 else { continue }
            index = (index + 1) % slides.count
        }
    }

    func unload() {
        guard loadedMovieID != nil else { return }
        loadedMovieID = nil
        isShowingMovie = false
        player.pause()
        player.replaceCurrentItem(with: nil)
    }

    /// Plays `url` to its end and returns — by its own duration, so a movie
    /// that fails to load costs one short beat instead of stalling the whole
    /// sequence. After a cancel it touches nothing: the next `run` may already
    /// have the player going again.
    private func playThrough(_ url: URL, id: String) async {
        let asset = (loadedMovieID == id ? player.currentItem?.asset : nil) ?? AVURLAsset(url: url)
        let seconds = (try? await asset.load(.duration).seconds) ?? 3
        guard !Task.isCancelled else { return }
        let runtime = seconds.isFinite && seconds > 0.1 ? seconds : 3

        if loadedMovieID != id {
            loadedMovieID = id
            movieFinished = false
            player.replaceCurrentItem(with: AVPlayerItem(asset: asset))
        }
        var position = player.currentTime().seconds
        if movieFinished || !position.isFinite || position >= runtime {
            movieFinished = false
            await player.seek(to: .zero)
            guard !Task.isCancelled else { return }
            position = 0
        }
        player.play()
        try? await Task.sleep(for: .seconds(runtime - position))
        guard !Task.isCancelled else { return }
        player.pause()
        // Rewound on the next pass, not here: its last frame is still showing
        // while the next slide fades in.
        movieFinished = true
    }
}

/// Draws a GalleryPlayback. Holds no playback state of its own.
struct GalleryPlaybackSurface: View {
    let playback: GalleryPlayback
    /// Decode budget for still slides — `.tile` on grid cards, `.card` on the
    /// hero, matching how PhotoDecoder is used everywhere else.
    var decodeSize: PhotoDecoder.Size = .tile

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Overlays on a flexible Color.clear: a photo filling the frame
        // overflows it, and as a plain ZStack child that overflow resized the
        // stack and pushed the movie sideways — a strip of the still showed
        // down one edge of the card.
        Color.clear
            .overlay { still }
            .overlay { movie }
            .animation(.easeInOut(duration: GalleryPlayback.crossfade), value: playback.index)
    }

    private var still: some View {
        ZStack {
            if let current = playback.current,
               let image = PhotoDecoder.image(from: current.imageData(), size: decodeSize, cacheKey: current.id) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    // The slow zoom. Driven off the slide id so each new
                    // still starts from 1.0 again instead of inheriting the
                    // previous slide's scale.
                    .scaleEffect(playback.zoomedIn && !reduceMotion ? 1.09 : 1.0)
                    .id(current.id)
                    .transition(.opacity)
            }
        }
    }

    // Kept mounted (not swapped per slide) so switching between movie slides
    // never re-creates the layer — only its opacity changes.
    @ViewBuilder
    private var movie: some View {
        if playback.slides.contains(where: \.isMovie) {
            PlayerLayerView(player: playback.player)
                .opacity(playback.isShowingMovie ? 1 : 0)
                .allowsHitTesting(false)
        }
    }
}

extension View {
    /// Drives `playback` for as long as this view is on screen. Whatever the
    /// caller asks for, Low Power Mode and an inactive app hold it paused.
    func drivesGalleryPlayback(
        _ playback: GalleryPlayback, slides: [GallerySlide], state: GalleryPlaybackState
    ) -> some View {
        modifier(GalleryPlaybackDriver(playback: playback, slides: slides, requested: state))
    }
}

private struct GalleryPlaybackDriver: ViewModifier {
    let playback: GalleryPlayback
    let slides: [GallerySlide]
    let requested: GalleryPlaybackState

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    private struct RunKey: Equatable {
        let slides: [GallerySlide]
        let state: GalleryPlaybackState
    }

    private var state: GalleryPlaybackState {
        guard requested == .playing else { return requested }
        return scenePhase == .active && !PowerMode.shared.isLow ? .playing : .paused
    }

    func body(content: Content) -> some View {
        content
            .task(id: RunKey(slides: slides, state: state)) {
                await playback.run(slides, state: state, reduceMotion: reduceMotion)
            }
            .onDisappear { playback.unload() }
    }
}

/// A playback with a single surface — the dog gallery's hero.
struct GalleryPlaybackView: View {
    let slides: [GallerySlide]
    var decodeSize: PhotoDecoder.Size = .tile
    var state: GalleryPlaybackState = .playing

    @State private var playback = GalleryPlayback()

    var body: some View {
        GalleryPlaybackSurface(playback: playback, decodeSize: decodeSize)
            .drivesGalleryPlayback(playback, slides: slides, state: state)
    }
}

/// Thin AVPlayerLayer host — same shape as CameraPreviewView, the app's other
/// layer-backed representable.
private struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerLayerUIView {
        let view = PlayerLayerUIView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: PlayerLayerUIView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
    }
}

private final class PlayerLayerUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

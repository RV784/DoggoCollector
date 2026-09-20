//
//  CatchCelebrationView.swift
//  DoggoCollector
//
//  "Gotcha!" — the peak-delight moment. The catch is already saved by the
//  time this shows (CameraViewModel.attemptCatch persists it), so this
//  screen is purely celebratory.
//
//  Lives as a peer state inside CollectionView's own ZStack (not a
//  `.fullScreenCover`) so the card can share `morphNamespace` with the
//  camera panel — the viewfinder morphs directly into this card on capture,
//  continuing the same shutter → card animation chain as the pill → panel one.
//

import SwiftUI

struct CatchCelebrationView: View {
    @Bindable var dog: CaughtDog
    var morphNamespace: Namespace.ID
    var onAddToPack: () -> Void

    @State private var showShare = false
    @State private var showRename = false
    @State private var renameText = ""
    @State private var showEditBreed = false
    @State private var editBreedText = ""
    /// Gates the live-photo movie overlay until the pill→panel→card morph
    /// (decision #5) has settled — this card *is* the geometry-matched
    /// element in that chain, and GalleryPlaybackView is UIKit-backed, the
    /// exact content class that broke the original morph. In practice the
    /// movie data doesn't even exist until CameraViewModel's deferred
    /// patch task lands (~2-4s post-shutter), so this mostly guards
    /// against re-entry with an already-populated dog. Same idiom as
    /// decision #16's ambient-shapes-vs-morph-transaction fix.
    @State private var showLiveMovie = false

    /// The space this screen actually got. The card is sized from it rather
    /// than simply filling the width: on a short display (the Duo's outer
    /// display is only 678pt tall) a full-width square-photo card plus its
    /// caption is taller than the screen, so the card ran under the pinned
    /// buttons. Sizing it against the available HEIGHT keeps the whole
    /// celebration on one screen at every size. At phone width the width cap
    /// still wins, so a regular iPhone is unchanged.
    @State private var containerSize: CGSize = .zero
    /// Measured, because guessing it is what made this wrong the first time:
    /// the header (Scout, "Gotcha!", the name and the two captions) is the
    /// same height at every display size, so on a short display it eats a
    /// fixed ~270pt and only the card can give.
    /// Just the text block; the mascot above it is a known fixed size, folded
    /// in via `mascotBlock` below.
    @State private var captionBlockHeight: CGFloat = 0

    /// The card's width, chosen so the whole celebration fits the display.
    ///
    /// A `DoggoCardView` is a square photo plus a roughly fixed caption block,
    /// so its height is about `width + captionBlock`. Solving that against the
    /// space left under the header (and above the pinned buttons) is what
    /// keeps the dog's name from hiding behind "Add to pack" — which is
    /// exactly what happened on the Duo's 678pt-tall outer display.
    ///
    /// On a normal iPhone the width cap still wins, so this is inert there.
    private var cardWidth: CGFloat {
        let byWidth = containerSize.width - 2 * DoggoSpacing.xl
        guard containerSize.height > 0, captionBlockHeight > 0, byWidth > 0 else { return .infinity }
        // Scout (100) + the stack spacing below it + the scroll's top padding.
        let mascotBlock = 100 + DoggoSpacing.lg + DoggoSpacing.xxl
        let headerHeight = captionBlockHeight + mascotBlock
        let cardCaption: CGFloat = 100    // the card's own name + traits + padding
        let buttonsReserve: CGFloat = 140 // the pinned CTA pair, plus breathing room
        let byHeight = containerSize.height - headerHeight - buttonsReserve - cardCaption
        // Never shrink past the point of being a postage stamp; a little
        // scrolling is better than an unreadable card.
        return min(byWidth, max(byHeight, 200))
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            DoggoColor.launchGradient.ignoresSafeArea()
            AmbientBackgroundShapes().ignoresSafeArea()

            ScrollView {
                VStack(spacing: DoggoSpacing.lg) {
                    ScoutMascot(expression: .happy, size: 100)
                        .phaseAnimator([-6.0, 6.0]) { view, angle in
                            view.rotationEffect(.degrees(angle))
                        } animation: { _ in
                            .easeInOut(duration: 0.5)
                        }
                        .transition(.opacity)

                    VStack(spacing: DoggoSpacing.xs) {
                        Text("Gotcha!")
                            .font(DoggoTextStyle.displayLarge)
                            .foregroundStyle(.white)

                        Button {
                            renameText = dog.name
                            showRename = true
                        } label: {
                            HStack(spacing: DoggoSpacing.xs) {
                                Text("\(dog.name) joined your pack")
                                    .font(DoggoTextStyle.bodyRegular)
                                    .foregroundStyle(.white.opacity(0.9))
                                Image(systemName: "pencil")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.white.opacity(0.7))
                            }
                        }
                        .buttonStyle(.plain)

                        Button {
                            editBreedText = dog.breedLabel
                            showEditBreed = true
                        } label: {
                            HStack(spacing: DoggoSpacing.xs) {
                                Text("\(dog.breedLabel) \u{00B7} not right?")
                                    .font(DoggoTextStyle.caption)
                                    .foregroundStyle(.white.opacity(0.75))
                                Image(systemName: "pencil")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.white.opacity(0.6))
                            }
                        }
                        .buttonStyle(.plain)

                        HStack(spacing: DoggoSpacing.xs) {
                            Image(systemName: "tag.fill")
                            Text("Spot a collar? This might be someone's pet \u{2014} help them find their way home.")
                        }
                        .font(DoggoTextStyle.caption)
                        .foregroundStyle(.white.opacity(0.75))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, DoggoSpacing.xxl)
                    }
                    .transition(.opacity)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { captionBlockHeight = $0 }

                    DoggoCardView(
                        image: PhotoDecoder.image(from: dog.coverImageData, size: .card, cacheKey: dog.coverCacheKey),
                        name: dog.name,
                        breedLabel: dog.breedLabel,
                        serialNumber: dog.serialNumber,
                        traits: dog.traits,
                        placeholderSeed: dog.id.hashValue,
                        slides: showLiveMovie ? dog.gallerySlides(tier: .full) : []
                    )
                    .frame(maxWidth: cardWidth)
                    .matchedGeometryEffect(id: "catchSurface", in: morphNamespace)
                    .rotationEffect(.degrees(-3))
                    .padding(.horizontal, DoggoSpacing.xl)
                    .padding(.vertical, DoggoSpacing.md)
                }
                .padding(.top, DoggoSpacing.xxl)
                .padding(.bottom, 180)
            }

            VStack(spacing: DoggoSpacing.md) {
                PillButton(title: "Add to pack", style: .secondary, action: onAddToPack)
                TextLinkButton(title: "Share instead", color: .white) { showShare = true }
            }
            .padding(.horizontal, DoggoSpacing.xl)
            .padding(.bottom, DoggoSpacing.xl)
            .doggoReadableWidth(DoggoAdaptive.actionBarMaxWidth)
            .contentShape(Rectangle())
            .zIndex(1)
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { containerSize = $0 }
        .task {
            try? await Task.sleep(for: .milliseconds(600))
            showLiveMovie = true
        }
        .sheet(isPresented: $showShare) {
            ShareView(dog: dog)
        }
        .alert("Rename doggo", isPresented: $showRename) {
            TextField("Name", text: $renameText)
            Button("Save") {
                let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { dog.name = trimmed }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Edit breed", isPresented: $showEditBreed) {
            TextField("Breed", text: $editBreedText)
            Button("Save") {
                let trimmed = editBreedText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { dog.setUserEditedBreed(trimmed) }
            }
            Button("Cancel", role: .cancel) {}
        }
    }
}

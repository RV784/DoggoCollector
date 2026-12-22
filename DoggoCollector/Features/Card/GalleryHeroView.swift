//
//  GalleryHeroView.swift
//  DoggoCollector
//
//  The gallery's dominant top image: the dog's whole collection cycling in
//  place, with the name and item count laid over the bottom — the
//  reference's hero treatment.
//
//  The cycling itself is GalleryPlaybackView's job (live photos play their
//  movie, plain photos hold with a slow zoom), so this view is only the
//  chrome around it. It used to run its own separate crossfade loop, which
//  duplicated that logic and could only cycle stills.
//
//  Reduce Motion and single-photo dogs are handled inside GalleryPlaybackView
//  — a lone plain photo renders static, with nothing to cycle and no empty
//  carousel.
//

import SwiftUI

struct GalleryHeroView: View {
    let dog: CaughtDog
    /// Leading/trailing margin for the name overlay — passed in so it stays
    /// in lockstep with the rest of the gallery screen's shared inset.
    var contentInset: CGFloat = DoggoSpacing.xl
    /// The hero's width, passed in from the screen's GeometryReader.
    ///
    /// Not `containerRelativeFrame(.horizontal)`: that resolves against the
    /// enclosing scroll view, whose content size this view contributes to —
    /// a feedback loop that hung the app. An explicit width from a
    /// parent-fixed source cannot loop.
    /// nil = fill the column. An explicit value is only for the split layout,
    /// where the pane width is authoritative.
    var width: CGFloat?
    /// The hero's height, applied INSIDE so the name/count block is laid out
    /// against the height it's actually clipped to.
    ///
    /// Applying `.frame(height:)` at the call site instead let the ZStack size
    /// itself to the playback view, bottom-anchor the text in that (taller)
    /// box, and only then get centred into the smaller frame — which pushed
    /// the item-count line out of the visible area. Deterministic here.
    var height: CGFloat = 430
    var playbackState: GalleryPlaybackState = .playing

    private var photoCount: Int {
        max(dog.sortedPhotos.count, dog.coverImageData == nil ? 0 : 1)
    }

    var body: some View {
        ZStack {
            DoggoColor.chipCream

            // An OVERLAY on a fully-flexible `Color.clear`, not a plain ZStack
            // child. The playback view is UIKit-backed and reports a natural
            // size from its media, and a flexible `.frame(maxWidth:)` does NOT
            // force an inflexible child to shrink — it reports the CHILD's
            // width instead. That made the hero wider than the screen the
            // moment a dog had a real photo (a placeholder catch has no media,
            // which is why this survived the earlier check): the name overlay
            // started off the leading edge and the item count ran off the
            // other. An overlay is proposed its parent's size and can never
            // grow it, so the hero's width is now the column's, full stop —
            // anything the media overhangs is simply clipped.
            Color.clear
                .overlay {
                    GalleryPlaybackView(slides: dog.gallerySlides(tier: .full), decodeSize: .card, state: playbackState)
                }
                .clipped()

            LinearGradient(
                colors: [.black.opacity(0.25), .clear, .clear, .black.opacity(0.6)],
                startPoint: .top,
                endPoint: .bottom
            )

        }
        // BOTH dimensions, pinned to explicit values.
        //
        // The playback view is UIKit-backed and reports a natural size from
        // its media, so an unpinned ZStack sized itself to the PHOTO's width.
        // That made the whole scroll content wider than the screen and shifted
        // every element in the gallery sideways — the dog's name clipped off
        // one edge, the controls off the other. (`.clipped()` hides overflow;
        // it does not shrink it, and `maxWidth: .infinity` is an upper bound,
        // not a clamp.) This bug predates the Duo work; it shows up on a plain
        // iPhone too, and is fixed here rather than left in place.
        .frame(maxWidth: width ?? .infinity)
        .frame(height: height)
        .clipped()
        // An OVERLAY, not a ZStack child. As a child it was a Spacer-greedy
        // VStack plus bottom padding, so it asked for (full height + 16),
        // overflowed the hero and got centred — which pushed the item-count
        // line below the clip and hid it. An overlay is measured against the
        // hero's real bounds, so the inset means what it says.
        .overlay(alignment: .bottomLeading) {
            VStack(alignment: .leading, spacing: 2) {
                Text(dog.name)
                    .font(DoggoFont.display(40, weight: .bold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.35), radius: 8, y: 2)
                HStack(spacing: 6) {
                    Image(systemName: "photo.on.rectangle")
                        .font(.system(size: 13, weight: .semibold))
                    Text("\(photoCount) \(photoCount == 1 ? "Item" : "Items")")
                        .font(DoggoTextStyle.bodySemibold)
                        .contentTransition(.numericText(value: Double(photoCount)))
                        .animation(.snappy, value: photoCount)
                }
                .foregroundStyle(.white.opacity(0.9))
                .shadow(color: .black.opacity(0.3), radius: 6, y: 1)
            }
            // Same margin as the floating bars above/below it, so the name
            // lines up with the controls rather than sitting closer to the
            // edge than they do.
            .padding(.horizontal, contentInset)
            .padding(.bottom, DoggoSpacing.lg)
        }
    }
}

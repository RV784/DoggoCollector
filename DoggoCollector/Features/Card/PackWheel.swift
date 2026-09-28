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
//  "+ New" is the top face and the ranked pack runs below it; the wheel stops
//  at either end. The drum itself (projection, detents, tick, opening hint) is
//  the shared CrownDrum — this file only supplies the faces.
//

import SwiftUI

struct PackWheel: View {
    /// The pack, already ranked likeliest match first.
    let dogs: [CaughtDog]
    /// nil = "New".
    @Binding var selectedDogID: UUID?

    /// A card is a photo with the name beneath it.
    var cardHeight: CGFloat = 76

    /// One face of the wheel: "New" (nil) or a dog.
    private struct PackFace: Identifiable {
        let dog: CaughtDog?
        var id: UUID? { dog?.id }
    }

    private var faces: [PackFace] { [PackFace(dog: nil)] + dogs.map { PackFace(dog: $0) } }

    var body: some View {
        CrownDrum(items: faces, selection: $selectedDogID, faceHeight: cardHeight,
                  accessibilityTitle: "Who's this? Turn to choose",
                  accessibilityName: { $0.dog?.name ?? "New doggo" }) { face in
            GeometryReader { geo in
                // The photo, and the name beneath it, filling the face.
                VStack(spacing: 0) {
                    Group {
                        if let dog = face.dog { avatar(dog) } else { newFace }
                    }
                    .frame(width: geo.size.width - 8, height: geo.size.height - 24)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .padding(.top, 4)
                    Text(face.dog?.name ?? "New")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(DoggoColor.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(width: geo.size.width - 8, height: 20)
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
        }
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

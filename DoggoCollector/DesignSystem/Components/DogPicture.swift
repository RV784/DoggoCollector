//
//  DogPicture.swift
//  DoggoCollector
//
//  A dog's own photo, small: beside a question about that dog, or standing in
//  for the person whose pack it's in.
//

import SwiftData
import SwiftUI

struct DogPicture: View {
    let dog: CaughtDog
    var size: CGFloat = 84

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: size * 0.32, style: .continuous) }

    var body: some View {
        Group {
            if let image = PhotoDecoder.image(from: dog.coverImageData, size: size > 60 ? .thumb : .avatar, cacheKey: dog.coverCacheKey) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                PolkaDotPlaceholder(seed: dog.id.hashValue)
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay { shape.strokeBorder(DoggoColor.cardWhite, lineWidth: max(size * 0.04, 2)) }
        .accessibilityHidden(true)
    }
}

/// The person, as their favourite dog. Before the first one, their initial.
struct PackPicture: View {
    let name: String?
    var size: CGFloat = 84

    @Query(sort: \CaughtDog.caughtAt, order: .reverse) private var dogs: [CaughtDog]

    var body: some View {
        if let dog = dogs.first(where: \.isFavorite) ?? dogs.first(where: \.isActiveWard) ?? dogs.first {
            DogPicture(dog: dog, size: size)
        } else {
            Text(name?.first.map { String($0).uppercased() } ?? "")
                .font(DoggoFont.display(size * 0.46))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(DoggoColor.marigold, in: RoundedRectangle(cornerRadius: size * 0.32, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: size * 0.32, style: .continuous)
                        .strokeBorder(DoggoColor.cardWhite, lineWidth: max(size * 0.04, 2))
                }
                .accessibilityHidden(true)
        }
    }
}

//
//  EmptyStateView.swift
//  DoggoCollector
//
//  The Pack before the first dog: three cards waiting to be filled. The actual
//  catch action lives in the persistent bottom CTA (see CollectionView) so
//  there's only ever one dominant action on screen.
//

import SwiftUI

struct EmptyStateView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isFanned = false

    var body: some View {
        VStack(spacing: DoggoSpacing.xxl) {
            ZStack {
                card(seed: 0).rotationEffect(.degrees(isFanned ? -11 : 0)).offset(x: isFanned ? -52 : 0, y: isFanned ? 12 : 0)
                card(seed: 3).rotationEffect(.degrees(isFanned ? 11 : 0)).offset(x: isFanned ? 52 : 0, y: isFanned ? 12 : 0)
                card(seed: 2, isFront: true)
            }
            .accessibilityHidden(true)

            VStack(spacing: DoggoSpacing.xs) {
                Text("Your pack starts here")
                    .font(DoggoTextStyle.headline)
                    .foregroundStyle(DoggoColor.ink)
                Text("Next time you meet a dog, take a photo.\nThey\u{2019}ll be your first card.")
                    .font(DoggoTextStyle.bodyRegular)
                    .foregroundStyle(DoggoColor.inkMuted)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(DoggoSpacing.xl)
        .frame(maxWidth: .infinity)
        .task {
            guard !reduceMotion else { isFanned = true; return }
            try? await Task.sleep(for: .milliseconds(350))
            withAnimation(.spring(response: 0.6, dampingFraction: 0.7)) { isFanned = true }
        }
    }

    private func card(seed: Int, isFront: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        return VStack(spacing: 0) {
            ZStack {
                PolkaDotPlaceholder(seed: seed)
                if isFront {
                    Image(systemName: "camera.fill").font(.system(size: 34)).foregroundStyle(.white)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Capsule().fill(DoggoColor.chipCream).frame(width: 64, height: 9)
                Capsule().fill(DoggoColor.chipCream).frame(width: 42, height: 7)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
        }
        .frame(width: 132, height: 172)
        .background(DoggoColor.cardWhite)
        .clipShape(shape)
        .background { shape.fill(DoggoColor.cardWhite).shadow(color: DoggoColor.ink.opacity(0.10), radius: 9, y: 5) }
    }
}

#Preview {
    EmptyStateView()
        .background(DoggoColor.cream)
}

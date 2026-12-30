//
//  SymbolTile.swift
//  DoggoCollector
//
//  The picture on a screen with no dog to show yet: loading, empty, asking for
//  something. Where there IS a dog, show the dog (`DogPicture`) instead.
//

import SwiftUI

struct SymbolTile: View {
    enum Tone {
        case marigold, sky, sage, lavender, pink, neutral

        var fg: Color {
            switch self {
            case .marigold: DoggoColor.logFedFg
            case .sky: DoggoColor.recordPhotoFg
            case .sage: DoggoColor.logVaxFg
            case .lavender: DoggoColor.logMedFg
            case .pink: DoggoColor.logInjuryFg
            case .neutral: DoggoColor.inkMuted
            }
        }

        var bg: Color {
            switch self {
            case .marigold: DoggoColor.logFedBg
            case .sky: DoggoColor.recordPhotoBg
            case .sage: DoggoColor.logVaxBg
            case .lavender: DoggoColor.logMedBg
            case .pink: DoggoColor.logInjuryBg
            case .neutral: DoggoColor.statusUnknownBg
            }
        }
    }

    let name: String
    var tone: Tone = .marigold
    var size: CGFloat = 84
    /// Breathes while something is loading.
    var isWorking = false

    var body: some View {
        Image(systemName: name)
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(tone.fg)
            .contentTransition(.symbolEffect(.replace))
            .symbolEffect(.breathe, isActive: isWorking)
            .frame(width: size, height: size)
            .background(tone.bg, in: RoundedRectangle(cornerRadius: size * 0.32, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: size * 0.32, style: .continuous)
                    .strokeBorder(DoggoColor.cardWhite, lineWidth: max(size * 0.04, 2))
            }
            .accessibilityHidden(true)
    }
}

//
//  PosterStudioPanel.swift
//  DoggoCollector
//
//  The poster editor's controls when there's a whole region to give them —
//  the inner display in landscape (right of the fold) and half-folded in
//  portrait (the bottom half, below the standing poster). Every choice is laid
//  out at once: pick a colour, a layout, a hero photo and the poster beside it
//  changes as you go; details and the handwritten line open their editors.
//  One composed piece — header, choices, Share — that only scrolls, as a
//  whole, on a display too short to hold it.
//

import SwiftUI

struct PosterStudioPanel: View {
    @Bindable var poster: Poster
    let images: PosterImages
    let photos: [DogPhoto]
    let dogName: String
    /// Flips once when the ceremony hands off; drives the cascade in.
    var appeared: Bool
    var onShare: () -> Void
    var onDetails: () -> Void
    var onLookFor: () -> Void
    var onAddLine: () -> Void
    var onPickHero: (UUID) -> Void

    private var heroID: UUID? { poster.heroPhotoID ?? (photos.first(where: \.isCover) ?? photos.first)?.id }

    var body: some View {
        GeometryReader { geo in
            // The half-folded (laptop) pose gives a wide, short region: lay the
            // choices out in two columns there instead of one tall list.
            let twoColumns = geo.size.width > 560 && geo.size.height < 520
            // One piece, top to bottom: header, the choices, Share. It only
            // scrolls — all of it together — if a display is too short to hold it.
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header
                        .modifier(PanelCascade(shown: appeared, index: 0))
                    Spacer(minLength: 22)
                    if twoColumns {
                        HStack(alignment: .top, spacing: 28) {
                            VStack(alignment: .leading, spacing: 20) { looks }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            VStack(alignment: .leading, spacing: 20) { words }
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 22) {
                            looks
                            words
                        }
                    }
                    Spacer(minLength: 22)
                    // Close is the system bar's own ✕.
                    shareButton
                        .modifier(PanelCascade(shown: appeared, index: 6))
                }
                .frame(minHeight: geo.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
        }
    }

    /// How it looks: colour, layout.
    @ViewBuilder
    private var looks: some View {
        section("Colour", index: 1) { colourRow }
        if images.layoutChoices.count > 1 {
            section("Layout", index: 2) { layoutRow }
        }
    }

    /// What it shows: the hero photo, then the words.
    @ViewBuilder
    private var words: some View {
        if photos.count > 1 {
            section("Hero photo", index: 3) { heroStrip }
        }
        rows
            .modifier(PanelCascade(shown: appeared, index: 4))
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text("MAKE IT YOURS")
                    .font(PosterFont.nunito(10.5)).tracking(1.8)
                    .foregroundStyle(poster.purpose.eyebrow)
                Text(dogName.isEmpty ? "Your poster" : "\(dogName)\u{2019}s poster")
                    .font(PosterFont.baloo(24))
                    .foregroundStyle(PosterPurpose.ink)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            Spacer(minLength: 0)
        }
    }

    private func section<Content: View>(_ title: String, index: Int, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title.uppercased())
                .font(PosterFont.nunito(10.5)).tracking(1.8)
                .foregroundStyle(poster.purpose.eyebrow)
            content()
        }
        .modifier(PanelCascade(shown: appeared, index: index))
    }

    // MARK: - Choices

    private var colourRow: some View {
        HStack(spacing: 10) {
            ForEach(Array(poster.purpose.accents.enumerated()), id: \.offset) { i, accent in
                Button {
                    withAnimation(.easeOut(duration: 0.3)) { poster.accentIndex = i }
                } label: {
                    PosterAccentGlyph(accent: accent)
                        .frame(width: 42, height: 60)
                        .selectionRing(i == poster.accentIndex, radius: 9)
                }
                .buttonStyle(ScalePressButtonStyle())
                .accessibilityLabel("Colour \(i + 1)")
                .accessibilityAddTraits(i == poster.accentIndex ? .isSelected : [])
            }
        }
        // Room for the selection ring, which draws outside each choice.
        .padding(4)
        .sensoryFeedback(.selection, trigger: poster.accentIndex)
    }

    private var layoutRow: some View {
        HStack(spacing: 14) {
            ForEach(images.layoutChoices, id: \.self) { layout in
                let selected = images.effectiveLayout(poster.layout) == layout
                Button {
                    withAnimation(.easeOut(duration: 0.3)) { poster.layout = layout }
                } label: {
                    VStack(spacing: 6) {
                        PosterThumbnail(model: images.model(for: poster, layout: layout))
                            .frame(width: 62, height: 110)
                            .selectionRing(selected, radius: 7)
                        Text(layout.title)
                            .font(PosterFont.nunito(11, weight: .extraBold))
                            .foregroundStyle(PosterPurpose.ink.opacity(selected ? 1 : 0.6))
                    }
                    // The miniature doesn't hit-test; the whole choice does.
                    .contentShape(Rectangle())
                }
                .buttonStyle(ScalePressButtonStyle())
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(4)
        .sensoryFeedback(.selection, trigger: poster.layoutRaw)
    }

    private var heroStrip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(photos) { photo in
                    Button { onPickHero(photo.id) } label: {
                        PosterPhotoFace(photo: photo)
                            .frame(width: 58, height: 58)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .selectionRing(photo.id == heroID, radius: 12)
                    }
                    .buttonStyle(ScalePressButtonStyle())
                    .accessibilityLabel("Photo")
                    .accessibilityAddTraits(photo.id == heroID ? .isSelected : [])
                }
            }
            .padding(4)
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        .sensoryFeedback(.selection, trigger: poster.heroPhotoID)
    }

    // MARK: - The words

    /// The description, details and the handwritten line open their editors;
    /// the number is a switch. One card.
    private var rows: some View {
        VStack(spacing: 0) {
            if poster.purpose == .missing {
                row(glyph: "eye.fill", title: "What to look for", detail: lookForSummary, action: onLookFor)
                divider
            }
            row(glyph: "character.cursor.ibeam", title: "Edit details", detail: detailsSummary, action: onDetails)
            divider
            row(glyph: "signature", title: "Add a line",
                detail: poster.content.freeLine.isEmpty ? "A line for the message you share" : poster.content.freeLine,
                action: onAddLine)
            divider
            numberRow
        }
        .background(.white.opacity(0.72), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var divider: some View {
        Rectangle().fill(poster.purpose.accent(poster.accentIndex).tint).frame(height: 1).padding(.leading, 58)
    }

    private var detailsSummary: String {
        let c = poster.content
        let parts = [c.name, c.blockLeftBig, c.blockRightValue].filter { !$0.isEmpty }
        return parts.isEmpty ? "Name, where and when, your number" : parts.joined(separator: " \u{00B7} ")
    }

    private var lookForSummary: String {
        let waiting = poster.content.openSuggestions.count
        if waiting > 0 { return "\(waiting) \(waiting == 1 ? "thing" : "things") from the photos to check" }
        return poster.content.blockBottomText.isEmpty ? "Coat, ears, markings, a collar" : poster.content.blockBottomText
    }

    private func row(glyph: String, title: String, detail: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                rowGlyph(glyph)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(PosterFont.baloo(16, weight: .bold))
                        .foregroundStyle(PosterPurpose.ink)
                    Text(detail)
                        .font(PosterFont.nunito(11.5, weight: .bold))
                        .foregroundStyle(PosterPurpose.ink.opacity(0.5))
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(PosterPurpose.ink.opacity(0.3))
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func rowGlyph(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(poster.purpose.accent(poster.accentIndex).deep)
            .contentTransition(.symbolEffect(.replace))
            .frame(width: 32, height: 32)
            .background(poster.purpose.accent(poster.accentIndex).tint, in: Circle())
    }

    private var numberRow: some View {
        Toggle(isOn: Binding(get: { poster.numberVisible },
                             set: { v in withAnimation(.easeOut(duration: 0.25)) { poster.numberVisible = v } })) {
            HStack(spacing: 12) {
                rowGlyph(poster.numberVisible ? "phone.fill" : "bubble.left.fill")
                VStack(alignment: .leading, spacing: 1) {
                    Text("Show my number")
                        .font(PosterFont.baloo(16, weight: .bold))
                        .foregroundStyle(PosterPurpose.ink)
                    Text(poster.numberVisible ? "People call you from the poster" : "People message whoever shared it")
                        .font(PosterFont.nunito(11.5, weight: .bold))
                        .foregroundStyle(PosterPurpose.ink.opacity(0.5))
                        .contentTransition(.interpolate)
                        .lineLimit(1)
                }
            }
        }
        .tint(DoggoColor.marigold)
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    private var shareButton: some View {
        Button(action: onShare) {
            Label("Share to status", systemImage: "square.and.arrow.up")
                .font(PosterFont.baloo(18)).foregroundStyle(Color(hex: 0x2B2013))
                .frame(maxWidth: .infinity).frame(height: 54)
                .background(DoggoColor.marigold, in: RoundedRectangle(cornerRadius: 27))
                .shadow(color: DoggoColor.marigold.opacity(0.45), radius: 12, y: 6)
        }
        .buttonStyle(ScalePressButtonStyle())
    }
}

private extension View {
    /// The selected choice's ring: ink inside a white hairline, the design's
    /// own double-ring selection.
    func selectionRing(_ on: Bool, radius: CGFloat) -> some View {
        overlay {
            if on {
                RoundedRectangle(cornerRadius: radius + 3, style: .continuous)
                    .stroke(PosterPurpose.ink, lineWidth: 2.5)
                    .padding(-4)
            }
        }
        .animation(.snappy(duration: 0.25), value: on)
    }
}

/// Each section rises in a beat after the one above it once the poster lands.
private struct PanelCascade: ViewModifier {
    let shown: Bool
    let index: Int
    func body(content: Content) -> some View {
        content
            .offset(y: shown ? 0 : 14)
            .opacity(shown ? 1 : 0)
            .animation(.spring(response: 0.42, dampingFraction: 0.82).delay(Double(min(index, 8)) * 0.05), value: shown)
    }
}

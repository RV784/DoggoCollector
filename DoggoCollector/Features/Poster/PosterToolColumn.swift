//
//  PosterToolColumn.swift
//  DoggoCollector
//
//  The poster editor's controls on iPhone Duo's tall, narrow poses — the
//  folded outer display, and the inner display flat in portrait. The poster
//  takes the full height; this column sits beside it on the trailing edge:
//
//      Colour · Layout · Photo     ← each turns the column into a crown drum
//      Look for · Details · Line · Number   (Look for: Missing only)
//      Share
//
//  ✕ isn't here: it's a real toolbar item, so iPhone Duo puts it at the top
//  of its vertical bar (this column lives in that bar's lane, under it).
//
//  A sheet here would cover the whole poster, so the pick-one tools never
//  open one: the column itself becomes a drum, and the poster beside it
//  restyles live with every detent. Tap the tool's badge, ✓, or the poster
//  to put the drum away.
//

import SwiftUI

enum PosterDrumTool: String, CaseIterable, Identifiable {
    case colour, layout, hero
    var id: String { rawValue }

    var title: String {
        switch self {
        case .colour: return "Colour"
        case .layout: return "Layout"
        case .hero: return "Photo"
        }
    }

    var glyph: String {
        switch self {
        case .colour: return "paintpalette.fill"
        case .layout: return "rectangle.3.group.fill"
        case .hero: return "photo.fill"
        }
    }
}

struct PosterToolColumn: View {
    @Bindable var poster: Poster
    let images: PosterImages
    let photos: [DogPhoto]
    @Binding var activeTool: PosterDrumTool?
    /// Flips once when the ceremony hands off; drives the cascade in.
    var appeared: Bool
    var onShare: () -> Void
    var onDetails: () -> Void
    var onLookFor: () -> Void
    var onAddLine: () -> Void
    var onPickHero: (UUID) -> Void

    /// The hero choice while the drum turns — applied once it settles, since
    /// each hero change re-runs the cutout.
    @State private var pendingHero: UUID?

    private static let swap = Animation.spring(response: 0.42, dampingFraction: 0.82)

    var body: some View {
        GeometryReader { geo in
            let faceWidth = min(geo.size.width - 20, 84)
            VStack(spacing: PosterStage.columnSpacing) {
                // Anchored to the foot, above Share, so the top of the lane
                // stays clear for the system's status items and ✕.
                ZStack(alignment: .bottom) {
                    if let tool = activeTool {
                        drumStage(tool, faceWidth: faceWidth)
                            .transition(.opacity.combined(with: .scale(scale: 0.94)))
                    } else {
                        toolList
                            .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    }
                }
                .frame(maxHeight: .infinity)

                // Close is the system bar's own ✕, above this column.
                shareButton
                    .modifier(Cascade(shown: appeared, index: 8))
            }
            .frame(width: geo.size.width)
        }
        .task(id: pendingHero) {
            guard let id = pendingHero else { return }
            try? await Task.sleep(for: .milliseconds(380))
            guard !Task.isCancelled else { return }
            onPickHero(id)
        }
    }

    // MARK: - The tools

    private var drumTools: [PosterDrumTool] {
        PosterDrumTool.allCases.filter { tool in
            switch tool {
            case .colour: return true
            case .layout: return images.layoutChoices.count > 1
            case .hero: return photos.count > 1
            }
        }
    }

    private var toolList: some View {
        // Labels when there's room; icons alone on the shortest displays.
        ViewThatFits(in: .vertical) {
            tools(labeled: true)
            tools(labeled: false)
        }
    }

    private func tools(labeled: Bool) -> some View {
        VStack(spacing: labeled ? 14 : 10) {
            ForEach(Array(drumTools.enumerated()), id: \.element) { i, tool in
                toolButton(tool.glyph, label: tool.title, labeled: labeled) {
                    withAnimation(Self.swap) { activeTool = tool }
                }
                .modifier(Cascade(shown: appeared, index: i + 1))
            }
            if poster.purpose == .missing {
                toolButton("eye.fill", label: "Look for", labeled: labeled, action: onLookFor)
                    .overlay(alignment: .topTrailing) {
                        // Something from the photos is waiting for a yes.
                        if !poster.content.openSuggestions.isEmpty {
                            Circle().fill(DoggoColor.marigold).frame(width: 11, height: 11)
                                .overlay { Circle().stroke(.white, lineWidth: 1.5) }
                                .allowsHitTesting(false)
                        }
                    }
                    .modifier(Cascade(shown: appeared, index: 3))
            }
            toolButton("character.cursor.ibeam", label: "Details", labeled: labeled, action: onDetails)
                .modifier(Cascade(shown: appeared, index: 4))
            toolButton("signature", label: "Line", labeled: labeled, action: onAddLine)
                .modifier(Cascade(shown: appeared, index: 5))
            toolButton(poster.numberVisible ? "phone.fill" : "bubble.left.fill",
                       label: poster.numberVisible ? "Number" : "Message", labeled: labeled) {
                withAnimation(.easeOut(duration: 0.25)) { poster.numberVisible.toggle() }
            }
            .modifier(Cascade(shown: appeared, index: 6))
        }
    }

    private func toolButton(_ glyph: String, label: String, labeled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: glyph)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(PosterPurpose.ink)
                    .contentTransition(.symbolEffect(.replace))
                    .glassCircleChrome(size: 44)
                if labeled {
                    Text(label)
                        .font(PosterFont.nunito(10.5, weight: .extraBold))
                        .foregroundStyle(PosterPurpose.ink.opacity(0.72))
                        .contentTransition(.interpolate)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
        }
        .buttonStyle(ScalePressButtonStyle())
        .accessibilityLabel(label)
    }

    private func circleButton(_ glyph: String, label: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: glyph)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint)
                .glassCircleChrome(size: PosterStage.columnCloseSize)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var shareButton: some View {
        Button(action: onShare) {
            Image(systemName: "square.and.arrow.up")
                .font(.system(size: 19, weight: .bold))
                .foregroundStyle(Color(hex: 0x2B2013))
                .frame(width: PosterStage.columnShareSize, height: PosterStage.columnShareSize)
                .background(DoggoColor.marigold, in: Circle())
                .shadow(color: DoggoColor.marigold.opacity(0.5), radius: 10, y: 5)
        }
        .buttonStyle(ScalePressButtonStyle())
        .accessibilityLabel("Share to status")
    }

    // MARK: - The drum

    private func drumStage(_ tool: PosterDrumTool, faceWidth: CGFloat) -> some View {
        VStack(spacing: 10) {
            // The tool's badge, lit — tap to put the drum away.
            Button { withAnimation(Self.swap) { activeTool = nil } } label: {
                VStack(spacing: 4) {
                    Image(systemName: tool.glyph)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Color(hex: 0x2B2013))
                        .frame(width: 44, height: 44)
                        .background(DoggoColor.marigold, in: Circle())
                    Text(tool.title)
                        .font(PosterFont.nunito(10.5, weight: .extraBold))
                        .foregroundStyle(PosterPurpose.ink.opacity(0.72))
                }
            }
            .buttonStyle(ScalePressButtonStyle())
            .accessibilityLabel("Done choosing \(tool.title.lowercased())")

            drum(tool)
                .frame(width: faceWidth)
                .frame(maxHeight: .infinity)

            circleButton("checkmark", label: "Done", tint: DoggoColor.marigold) {
                withAnimation(Self.swap) { activeTool = nil }
            }
        }
    }

    @ViewBuilder
    private func drum(_ tool: PosterDrumTool) -> some View {
        switch tool {
        case .colour:
            CrownDrum(items: poster.purpose.accents.indices.map(AccentChoice.init),
                      selection: accentSelection, faceHeight: 96,
                      accessibilityTitle: "Colour. Turn to choose",
                      accessibilityName: { "Colour \($0.id + 1)" }) { choice in
                PosterAccentGlyph(accent: poster.purpose.accent(choice.id))
                    .padding(7)
            }
        case .layout:
            CrownDrum(items: images.layoutChoices.map(LayoutChoice.init),
                      selection: layoutSelection, faceHeight: 112,
                      accessibilityTitle: "Layout. Turn to choose",
                      accessibilityName: { $0.id.title }) { choice in
                VStack(spacing: 3) {
                    PosterThumbnail(model: images.model(for: poster, layout: choice.id))
                    Text(choice.id.title)
                        .font(PosterFont.nunito(9.5, weight: .extraBold))
                        .foregroundStyle(PosterPurpose.ink.opacity(0.75))
                }
                .padding(.vertical, 6)
            }
        case .hero:
            CrownDrum(items: photos, selection: heroSelection, faceHeight: 76,
                      accessibilityTitle: "Hero photo. Turn to choose",
                      accessibilityName: { _ in "Photo" }) { photo in
                PosterPhotoFace(photo: photo)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .padding(4)
            }
        }
    }

    // MARK: - Selections

    private struct AccentChoice: Identifiable { let id: Int }
    private struct LayoutChoice: Identifiable { let id: PosterLayout }

    private var accentSelection: Binding<Int> {
        Binding(get: { poster.accentIndex },
                set: { value in withAnimation(.easeOut(duration: 0.3)) { poster.accentIndex = value } })
    }

    private var layoutSelection: Binding<PosterLayout> {
        Binding(get: { images.effectiveLayout(poster.layout) },
                set: { value in withAnimation(.easeOut(duration: 0.3)) { poster.layout = value } })
    }

    private var heroSelection: Binding<UUID> {
        Binding(get: { pendingHero ?? poster.heroPhotoID ?? (photos.first(where: \.isCover) ?? photos.first)?.id ?? UUID() },
                set: { pendingHero = $0 })
    }
}

/// The chrome's entrance: each control pops in a beat after the last, with
/// the ceremony's own pop spring, once the finished poster lands.
private struct Cascade: ViewModifier {
    let shown: Bool
    let index: Int
    func body(content: Content) -> some View {
        content
            .scaleEffect(shown ? 1 : 0.6)
            .opacity(shown ? 1 : 0)
            .animation(.spring(response: 0.38, dampingFraction: 0.68).delay(Double(index) * 0.04), value: shown)
    }
}

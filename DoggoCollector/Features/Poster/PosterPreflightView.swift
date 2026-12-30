//
//  PosterPreflightView.swift
//  DoggoCollector
//
//  The pre-flight — the studio's idle state. Every photo of the dog goes into
//  the source set; you pick what the poster is for, and make it.
//
//  On a phone it's the v2 design's single dark column (a 4-up grid led by
//  "+ From gallery", purpose chips, "Make the poster").
//
//  On iPhone Duo it follows the editor's rule — the poster's place first, the
//  controls beside it:
//    · The card the poster will occupy holds the dog's photos. On Make, they
//      lift off that very card into the orbit — the ceremony happens where
//      the photos already are.
//    · The purpose choice is three live miniatures of the dog's own poster —
//      Missing, Found, Adopt — so you choose by looking.
//    · Make sits where Share will. ✕ is a real toolbar item, so the system
//      puts it at the top of its vertical bar (or top-right).
//

import SwiftUI
import PhotosUI

struct PosterPreflightView: View {
    let dog: CaughtDog
    let photos: [DogPhoto]
    @Binding var purpose: PosterPurpose
    @Binding var heroPhotoID: UUID?
    @Binding var pickerItems: [PhotosPickerItem]
    var isImporting: Bool
    /// Shared with the ceremony's swarm so each grid photo flies from its exact
    /// cell into the orbit (matched geometry).
    var tileNS: Namespace.ID
    let stage: PosterStage
    /// A miniature of the dog's poster for each purpose (built as soon as the
    /// photos and traits resolve; empty until then).
    let previews: [PosterPurpose: PosterRenderModel]
    var onMake: () -> Void
    var onClose: () -> Void

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 7), count: 4)

    private var heroID: UUID? { heroPhotoID ?? dog.coverPhoto?.id }

    private static let surface = Color(hex: 0x1B1611)
    private static let cardFill = Color(hex: 0x241D17)
    private static let cream = Color(hex: 0xFFF6E7)
    private static let muted = Color(hex: 0x8E7D64)

    var body: some View {
        switch stage.mode {
        case .phone:
            // The studio lays out in screen coordinates, so the safe area is
            // added back here explicitly.
            ZStack {
                Self.surface.ignoresSafeArea()
                content
                    .padding(.leading, 22 + stage.insets.leading)
                    .padding(.trailing, 22 + stage.insets.trailing)
                    .padding(.top, 8 + stage.insets.top)
                    .padding(.bottom, 16 + stage.insets.bottom)
            }
        case .column, .split, .tabletop:
            ZStack(alignment: .topLeading) {
                Self.surface.ignoresSafeArea()
                photoCard.placed(in: stage.posterRect)
                Group {
                    if stage.mode == .column { purposeColumn } else { purposePanel }
                }
                .placed(in: stage.controlsRect)
            }
            .ignoresSafeArea(.container)
        }
    }

    // MARK: - iPhone Duo: the photos, on the poster's card

    private var photoCard: some View {
        let shape = RoundedRectangle(cornerRadius: stage.cornerRadius, style: .continuous)
        let count = max(2, Int((stage.posterRect.width - 28) / 104))
        return VStack(alignment: .leading, spacing: 3) {
            Text("\(dog.name)\u{2019}s photos")
                .font(PosterFont.baloo(22))
                .foregroundStyle(Self.cream)
            Text("\(photos.count) on file \u{00B7} tap one to lead the poster")
                .font(PosterFont.nunito(12, weight: .bold))
                .foregroundStyle(Self.muted)
                .lineLimit(1).minimumScaleFactor(0.8)
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: count), spacing: 6) {
                    fromGalleryTile(square: true)
                    ForEach(photos) { photo in
                        photoTile(photo, square: true)
                    }
                }
                .padding(.top, 12)
                .padding(.bottom, 16)
            }
            .scrollIndicators(.hidden)
        }
        // Clear of the card's concentric top corners.
        .padding(.horizontal, 16)
        .padding(.top, max(20, stage.cornerRadius * 0.45))
        .frame(width: stage.posterRect.width, height: stage.posterRect.height, alignment: .topLeading)
        .background(Self.cardFill, in: shape)
        .clipShape(shape)
        .overlay(shape.strokeBorder(.white.opacity(0.06), lineWidth: 1))
    }

    // MARK: - iPhone Duo: what it's for

    /// Landscape and half-folded: the question, three miniatures side by side,
    /// then [✕] [Make the poster].
    private var purposePanel: some View {
        GeometryReader { geo in
            let spacing: CGFloat = 14
            let byWidth = (geo.size.width - 2 * spacing) / 3
            let byHeight = max(geo.size.height - 250, 60) * 9 / 16
            let thumbWidth = max(min(byWidth, byHeight), 40)
            VStack(alignment: .leading, spacing: 0) {
                Spacer(minLength: 0)
                Text("MAKE A POSTER")
                    .font(PosterFont.nunito(10.5)).tracking(1.8)
                    .foregroundStyle(Self.muted)
                Text("What\u{2019}s it for?")
                    .font(PosterFont.baloo(28))
                    .foregroundStyle(Self.cream)
                Text("Every photo of \(dog.name) goes in \u{2014} you can change anything after.")
                    .font(PosterFont.nunito(13, weight: .bold))
                    .foregroundStyle(Self.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 18).frame(maxHeight: 30)
                HStack(spacing: spacing) {
                    ForEach(PosterPurpose.allCases, id: \.self) { p in
                        purposeThumb(p, width: thumbWidth)
                    }
                }
                .frame(maxWidth: .infinity)
                Spacer(minLength: 18)
                // Close is the system bar's own ✕.
                makeButton
            }
        }
        .sensoryFeedback(.selection, trigger: purpose)
    }

    /// The folded display and flat portrait: the three miniatures stacked in
    /// the column, the Make circle at its foot — where the editor's Share will
    /// be.
    private var purposeColumn: some View {
        GeometryReader { geo in
            // Three miniatures (each with its label) plus the Make circle must
            // fit the lane's height, not just its width.
            let perThumb = (geo.size.height - PosterStage.columnShareSize - 5 * PosterStage.columnSpacing) / 3 - 22
            let thumbWidth = max(min(geo.size.width - 22, 96, perThumb * PosterView.width / PosterView.height), 32)
            VStack(spacing: PosterStage.columnSpacing) {
                Spacer(minLength: 0)
                ForEach(PosterPurpose.allCases, id: \.self) { p in
                    purposeThumb(p, width: thumbWidth)
                }
                Spacer(minLength: 0)
                Button(action: onMake) {
                    Image(systemName: "wand.and.stars")
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(Color(hex: 0x2B2013))
                        .frame(width: PosterStage.columnShareSize, height: PosterStage.columnShareSize)
                        .background(DoggoColor.marigold, in: Circle())
                        .shadow(color: DoggoColor.marigold.opacity(0.6), radius: 12, y: 5)
                }
                .buttonStyle(ScalePressButtonStyle())
                .accessibilityLabel("Make the poster")
            }
            .frame(width: geo.size.width)
        }
        .sensoryFeedback(.selection, trigger: purpose)
    }

    /// One purpose, as a live miniature of the dog's poster in that style.
    private func purposeThumb(_ p: PosterPurpose, width: CGFloat) -> some View {
        let selected = p == purpose
        let radius = width * 0.085
        return Button {
            withAnimation(.snappy(duration: 0.3)) { purpose = p }
        } label: {
            VStack(spacing: 6) {
                Group {
                    if let model = previews[p] {
                        PosterThumbnail(model: model)
                    } else {
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .fill(.white.opacity(0.06))
                    }
                }
                .frame(width: width, height: width * PosterView.height / PosterView.width)
                .overlay {
                    RoundedRectangle(cornerRadius: radius + 4, style: .continuous)
                        .stroke(DoggoColor.marigold, lineWidth: 2.5)
                        .padding(-4)
                        .opacity(selected ? 1 : 0)
                }
                .scaleEffect(selected ? 1 : 0.93)
                .opacity(selected ? 1 : 0.55)
                Text(p.title)
                    .font(PosterFont.nunito(12, weight: .extraBold))
                    .foregroundStyle(selected ? Self.cream : Self.muted)
            }
            // The miniature itself doesn't hit-test (PosterThumbnail), so the
            // whole card must be the button's tap area — not just its label.
            .contentShape(Rectangle())
        }
        .buttonStyle(ScalePressButtonStyle())
        .accessibilityLabel("\(p.title) poster")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var makeButton: some View {
        Button(action: onMake) {
            Text("Make the poster")
                .font(PosterFont.baloo(19))
                .foregroundStyle(Color(hex: 0x2B2013))
                .frame(maxWidth: .infinity)
                .frame(height: 54)
                .background(DoggoColor.marigold, in: RoundedRectangle(cornerRadius: 27))
                .shadow(color: DoggoColor.marigold.opacity(0.7), radius: 14, y: 7)
        }
        .buttonStyle(ScalePressButtonStyle())
    }

    // MARK: - Phone (the v2 design's single column)

    private var content: some View {
            VStack(alignment: .leading, spacing: 0) {
                topRow
                    .padding(.bottom, 22)

                Text("Make a poster\nfor \(dog.name)")
                    .font(PosterFont.baloo(29))
                    .foregroundStyle(Color(hex: 0xFFF6E7))
                    .fixedSize(horizontal: false, vertical: true)

                Text("Every photo of \(dog.name) in the app goes in. We read the coat, ears and collar off the clearest ones. You can change anything after.")
                    .font(PosterFont.nunito(13.5, weight: .bold))
                    .foregroundStyle(Color(hex: 0x8E7D64))
                    .lineSpacing(3)
                    .padding(.top, 8)

                ScrollView {
                    LazyVGrid(columns: columns, spacing: 7) {
                        fromGalleryTile()
                        ForEach(photos) { photo in
                            photoTile(photo)
                        }
                    }
                    .padding(.top, 18)
                    .padding(.bottom, 12)
                }

                purposeChips
                    .padding(.top, 4)

                Button(action: onMake) {
                    Text("Make the poster")
                        .font(PosterFont.baloo(19))
                        .foregroundStyle(Color(hex: 0x2B2013))
                        .frame(maxWidth: .infinity)
                        .frame(height: 60)
                        .background(DoggoColor.marigold, in: RoundedRectangle(cornerRadius: 30))
                        .shadow(color: DoggoColor.marigold.opacity(0.9), radius: 17, y: 9)
                }
                .buttonStyle(ScalePressButtonStyle())
                .padding(.top, 16)
            }
    }

    private var topRow: some View {
        HStack {
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color(hex: 0xEFE3D2))
                    .frame(width: 34, height: 34)
                    .background(Color.white.opacity(0.1), in: Circle())
            }
            Spacer()
            Text("\(photos.count) photo\(photos.count == 1 ? "" : "s") on file")
                .font(PosterFont.nunito(13, weight: .extraBold))
                .foregroundStyle(Color(hex: 0x8E7D64))
            Spacer()
            Color.clear.frame(width: 34, height: 34)
        }
    }

    private func fromGalleryTile(square: Bool = false) -> some View {
        PhotosPicker(selection: $pickerItems, maxSelectionCount: nil, matching: .images) {
            VStack(spacing: 3) {
                if isImporting {
                    ProgressView().tint(Color(hex: 0xC3B49B))
                } else {
                    Text("+").font(.system(size: 20, weight: .regular)).foregroundStyle(Color(hex: 0xC3B49B))
                    Text("FROM\nGALLERY")
                        .font(PosterFont.nunito(8.5)).tracking(0.8)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Color(hex: 0x8E7D64))
                }
            }
            .frame(maxWidth: .infinity)
            .modifier(TileShape(square: square))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(style: StrokeStyle(lineWidth: 1.5, dash: [4]))
                .foregroundStyle(Color.white.opacity(0.3)))
        }
        .disabled(isImporting)
    }

    private func photoTile(_ photo: DogPhoto, square: Bool = false) -> some View {
        Button { heroPhotoID = photo.id } label: {
            Color.clear
                .modifier(TileShape(square: square))
                .overlay {
                    if let img = PhotoDecoder.image(from: photo.imageData, size: .tile, cacheKey: photo.id.uuidString) {
                        Image(uiImage: img).resizable().scaledToFill()
                    } else {
                        PolkaDotPlaceholder(seed: photo.id.hashValue)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(alignment: .topLeading) {
                    if photo.id == heroID {
                        badge("HERO")
                    }
                }
                .overlay {
                    if photo.id == heroID {
                        RoundedRectangle(cornerRadius: 10).stroke(DoggoColor.marigold, lineWidth: 2)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(photo.id == heroID ? "Lead photo" : "Lead the poster with this photo")
        // The source each swarm tile flies out of in the ceremony.
        .matchedGeometryEffect(id: "swarmtile-\(photo.id)", in: tileNS, isSource: true)
    }

    private func badge(_ text: String) -> some View {
        Text(text)
            .font(PosterFont.nunito(8.5)).tracking(1)
            .foregroundStyle(Color(hex: 0x2B2013))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(DoggoColor.marigold, in: RoundedRectangle(cornerRadius: 5))
            .padding(6)
    }

    private var purposeChips: some View {
        HStack(spacing: 8) {
            ForEach(PosterPurpose.allCases, id: \.self) { p in
                let active = p == purpose
                Button { withAnimation(.easeOut(duration: 0.2)) { purpose = p } } label: {
                    Text(active ? "Purpose \u{00B7} \(p.title)" : p.title)
                        .font(PosterFont.nunito(12, weight: .extraBold))
                        .foregroundStyle(active ? Color(hex: 0x17110B) : Color(hex: 0xC3B49B))
                        .padding(.horizontal, 13).padding(.vertical, 7)
                        .background {
                            if active {
                                RoundedRectangle(cornerRadius: 14).fill(Color(hex: 0xFFF6E7))
                            } else {
                                RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.07))
                                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.14), lineWidth: 1))
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(p.title) poster")
                .accessibilityAddTraits(active ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
    }
}

/// A grid tile: square on the Duo's photo card, the design's fixed 74pt row on
/// a phone.
private struct TileShape: ViewModifier {
    let square: Bool
    func body(content: Content) -> some View {
        if square {
            content.aspectRatio(1, contentMode: .fit)
        } else {
            content.frame(height: 74)
        }
    }
}

//
//  PosterStage.swift
//  DoggoCollector
//
//  Where the poster sits, and where its controls go, on whatever display the
//  studio is on. The poster itself is a fixed 9:16 artifact (PosterView, 540×960)
//  — what changes between an iPhone and the three iPhone Duo poses is only the
//  STAGE around it. One pure resolver decides that stage, and the pre-flight,
//  the ceremony and the editor all read the same answer, so the card is in the
//  identical place in every phase and never moves on a hand-off.
//
//    .phone    — a tall screen (iPhone): the poster fills the width, full-bleed,
//                pinned to the top; controls in a bottom bar. (Unchanged.)
//    .column   — folded outer display, or the inner display flat in portrait:
//                the poster as a card fitted to the full height, a tool column
//                beside it on the trailing edge.
//    .split    — the inner display in landscape: the poster left of the fold,
//                a studio panel right of it.
//    .tabletop — the inner display in portrait, half-folded like a laptop: the
//                poster standing in the top half, controls in the bottom half
//                (Apple: "top region for distance viewing, bottom region for
//                interactive controls").
//
//  Everything here is in SCREEN coordinates (origin = the display's top-left),
//  so a layer that ignores the safe area can place things with plain offsets.
//

import SwiftUI

/// What the resolver needs to know, read by `PosterStageInput.measure(_:)`.
/// `nonisolated` + Sendable because `onGeometryChange(for:)` requires it.
nonisolated struct PosterStageInput: Equatable, Sendable {
    /// The whole display the studio covers.
    var screenSize: CGSize = .zero
    var insets: EdgeInsets = EdgeInsets()
    /// The fold's reserved region, in screen coordinates, when one is active.
    var fold: CGRect?
}

struct PosterStage: Equatable {
    enum Mode: Equatable { case phone, column, split, tabletop }

    var mode: Mode
    /// The whole display.
    var screen: CGSize
    var insets: EdgeInsets
    /// The poster's frame. Always exactly 9:16.
    var posterRect: CGRect
    /// The region the controls live in (unused by `.phone`, whose views keep
    /// their own safe-area layout).
    var controlsRect: CGRect

    /// Everything but the phone lays the studio out around the stage rects.
    var isStudioLayout: Bool { mode != .phone }
    var scale: CGFloat { posterRect.width / PosterView.width }
    /// The poster card's corner radius (0 on the full-bleed phone).
    var cornerRadius: CGFloat
    /// Where the ceremony's Skip sits — the spot its successor lands in (the
    /// phone's ✕; Share on iPhone Duo, whose ✕ is the system bar's).
    var skipCenter: CGPoint
    /// iPhone Duo moved the system's bars to the side (the folded display,
    /// and the inner display in landscape).
    var barsVertical: Bool { insets.trailing > 24 || insets.leading > 24 }

    var cornerRadii: RectangleCornerRadii {
        RectangleCornerRadii(topLeading: cornerRadius, bottomLeading: cornerRadius,
                             bottomTrailing: cornerRadius, topTrailing: cornerRadius)
    }

    /// On iPhone Duo the poster is a card this far from the display's edges,
    /// its corners concentric with the display's own.
    static let edgeInset: CGFloat = 8
    static let margin: CGFloat = 16
    /// The narrowest the tool column beside the poster may get.
    static let minColumnWidth: CGFloat = 80
    /// The close circle (✕) in the column, and the Share circle under it.
    static let columnCloseSize: CGFloat = 44
    static let columnShareSize: CGFloat = 54
    static let columnSpacing: CGFloat = 12
    /// Where our controls may start in the system's vertical bar: below the
    /// status items and the bar's own ✕ (the same lane position the Gotcha
    /// screen's crown wheel uses, decision #47).
    static let laneControlsTop: CGFloat = 236

    static func resolve(_ input: PosterStageInput, hinge: DoggoHingeStatus, displayCorner: CGFloat?) -> PosterStage {
        let insets = input.insets
        let screen = input.screenSize
        let w = screen.width, h = screen.height
        let m = margin
        let e = edgeInset
        let aspect = PosterView.width / PosterView.height
        let top = max(insets.top, m)
        let bottom = max(insets.bottom, m)
        let lead = max(insets.leading, m)
        let trail = max(insets.trailing, m)
        // Concentric with the display: its corner, less the card's inset.
        func radius(for rect: CGRect) -> CGFloat {
            if let displayCorner, displayCorner > e { return displayCorner - e }
            return rect.width * 0.085
        }

        // A tall iPhone: the poster fills the width, full-bleed. It sits just
        // low enough that its kicker clears the Dynamic Island (the studio
        // hides the status bar; the island is hardware).
        if h >= w * 1.9 || w <= 0 {
            let s = w / PosterView.width
            let kickerTop = PosterView.Metrics.for(.missing).kickerY * s
            let y = max(0, insets.top + 2 - kickerTop)
            let rect = CGRect(x: 0, y: y, width: w, height: w / aspect)
            let controls = CGRect(x: insets.leading, y: insets.top,
                                  width: w - insets.leading - insets.trailing, height: h - insets.top - insets.bottom)
            let close = CGPoint(x: 18 + 27, y: h - insets.bottom - 8 - 27)
            return PosterStage(mode: .phone, screen: screen, insets: insets, posterRect: rect,
                               controlsRect: controls, cornerRadius: 0, skipCenter: close)
        }

        let fold = input.fold
        let isLandscape = w > h

        if isLandscape {
            // The fold runs top to bottom; with no fold reported, split in half.
            // The card hugs the display's leading edge, concentric with its
            // corners; the controls sit right of the fold.
            let vertical = fold.flatMap { $0.height > $0.width ? $0 : nil }
            let leftEnd = vertical?.minX ?? w / 2
            let rightStart = vertical?.maxX ?? w / 2
            let rect = hug(width: leftEnd - e - m, height: h - 2 * e, x: e, y: e)
            // Landscape reports no bottom inset, but the home indicator still
            // runs across the bottom of the right pane — keep clear of it.
            let controlsBottom = max(bottom, 28)
            let controls = CGRect(x: rightStart + m + 8, y: top + 8,
                                  width: w - rightStart - m - 8 - trail, height: h - top - 8 - controlsBottom)
            return PosterStage(mode: .split, screen: screen, insets: insets, posterRect: rect,
                               controlsRect: controls, cornerRadius: radius(for: rect),
                               skipCenter: CGPoint(x: controls.midX, y: controls.maxY - 27))
        }

        // Portrait, half-folded: the fold runs side to side. The hinge check
        // keeps a flat display from reading as a laptop if it still reports a
        // (zero-depth) crease.
        if let crease = fold, crease.width > crease.height, hinge != .fullyOpen {
            let posterArea = CGRect(x: e, y: e, width: w - 2 * e, height: crease.minY - e - m)
            let controls = CGRect(x: lead, y: crease.maxY + m, width: w - lead - trail,
                                  height: h - crease.maxY - m - bottom)
            let rect = fit(in: posterArea)
            return PosterStage(mode: .tabletop, screen: screen, insets: insets, posterRect: rect,
                               controlsRect: controls, cornerRadius: radius(for: rect),
                               skipCenter: CGPoint(x: controls.midX, y: controls.maxY - 27))
        }

        // Portrait (folded outer, or flat inner): the card runs top to bottom,
        // hugging the leading edge. Where the system's bar is on the side (the
        // folded display), the tool column lives in that bar's own lane, under
        // its ✕; where the bars stay on top (the inner display), the column
        // takes whatever width is left beside the card.
        let rect: CGRect
        let controls: CGRect
        if insets.trailing > 24 {
            rect = hug(width: w - e - insets.trailing - 4, height: h - 2 * e, x: e, y: e)
            let laneTop = max(top, laneControlsTop)
            controls = CGRect(x: w - insets.trailing, y: laneTop, width: insets.trailing,
                              height: h - laneTop - bottom)
        } else {
            rect = hug(width: w - e - minColumnWidth, height: h - 2 * e, x: e, y: e)
            controls = CGRect(x: rect.maxX, y: top + 8, width: w - rect.maxX - insets.trailing,
                              height: h - top - 8 - bottom)
        }
        return PosterStage(mode: .column, screen: screen, insets: insets, posterRect: rect,
                           controlsRect: controls, cornerRadius: radius(for: rect),
                           skipCenter: CGPoint(x: controls.midX, y: controls.maxY - columnShareSize / 2))
    }

    /// The largest 9:16 rect within `width`×`height`, pinned at (x, y).
    private static func hug(width: CGFloat, height: CGFloat, x: CGFloat, y: CGFloat) -> CGRect {
        let aspect = PosterView.width / PosterView.height
        let wide = max(min(width, height * aspect), 1)
        return CGRect(x: x, y: y, width: wide, height: wide / aspect)
    }

    /// The largest 9:16 rect that fits `area`, centred in it.
    private static func fit(in area: CGRect) -> CGRect {
        let aspect = PosterView.width / PosterView.height
        let width = max(min(area.width, area.height * aspect), 1)
        let height = width / aspect
        return CGRect(x: area.midX - width / 2, y: area.midY - height / 2, width: width, height: height)
    }
}

// MARK: - Measuring

extension PosterStageInput {
    /// Reads the stage's inputs off a full-screen reader that ignores the safe
    /// area: its size is the display and its origin the display's corner (so
    /// the fold's frame is already in screen coordinates).
    ///
    /// The insets are NOT that reader's `safeAreaInsets` — a reader that
    /// ignores the safe area reports none. They're the gaps between the
    /// display and `safeFrame`, the global frame of a view that respects it.
    static func measure(_ proxy: GeometryProxy, safeFrame: CGRect) -> PosterStageInput {
        var fold: CGRect?
        if #available(iOS 27.1, *) {
            fold = proxy.reservedRegions(kind: .division).first?.frame
        }
        let screen = proxy.frame(in: .global)
        var insets = EdgeInsets()
        if safeFrame.width > 0 {
            insets = EdgeInsets(top: max(safeFrame.minY - screen.minY, 0),
                                leading: max(safeFrame.minX - screen.minX, 0),
                                bottom: max(screen.maxY - safeFrame.maxY, 0),
                                trailing: max(screen.maxX - safeFrame.maxX, 0))
        }
        // Rounded to the half-point: raw values jitter by ~1e-13 between
        // layout passes, which would read as a new stage every pass.
        return PosterStageInput(screenSize: proxy.size.halfPointRounded,
                                insets: insets.halfPointRounded,
                                fold: fold?.halfPointRounded)
    }
}

extension View {
    /// Places a view at `rect` inside a screen-sized, top-leading layer.
    /// Padding, not `.offset`: an offset only moves the drawing, so safe areas
    /// (the home indicator, the keyboard) would be measured where the view
    /// was LAID OUT — the screen's corner — not where it's shown.
    func placed(in rect: CGRect) -> some View {
        frame(width: rect.width, height: rect.height)
            .padding(.leading, rect.minX)
            .padding(.top, rect.minY)
    }
}

// MARK: - Stable measurements

private extension CGFloat {
    var halfPointRounded: CGFloat { (self * 2).rounded() / 2 }
}

private extension CGSize {
    var halfPointRounded: CGSize { CGSize(width: width.halfPointRounded, height: height.halfPointRounded) }
}

private extension EdgeInsets {
    var halfPointRounded: EdgeInsets {
        EdgeInsets(top: top.halfPointRounded, leading: leading.halfPointRounded,
                   bottom: bottom.halfPointRounded, trailing: trailing.halfPointRounded)
    }
}

extension CGRect {
    /// Rounded to the half-point, so sub-pixel jitter never reads as a change.
    var halfPointRounded: CGRect {
        CGRect(x: minX.halfPointRounded, y: minY.halfPointRounded,
               width: width.halfPointRounded, height: height.halfPointRounded)
    }
}

// MARK: - The card-mode ground

/// The screen behind the poster card in the card modes: the poster's own
/// ground with a soft deep-tone edge — the same composition as the shared
/// image (PosterRenderer), so the screen reads as what gets sent.
struct PosterStageBackdrop: View {
    let accent: PosterAccent

    var body: some View {
        ZStack {
            Rectangle().fill(accent.groundGradient)
            RadialGradient(colors: [.clear, accent.deep.opacity(0.10)],
                           center: .center, startRadius: 220, endRadius: 720)
        }
        .ignoresSafeArea()
    }
}

/// The phone's screen behind its full-bleed poster: the poster's top colour
/// above it (the strip under the Dynamic Island) and its bottom colour below,
/// so both edges run seamlessly into the screen.
struct PosterPhoneBackdrop: View {
    let accent: PosterAccent
    let posterRect: CGRect

    var body: some View {
        ZStack(alignment: .top) {
            (accent.grounds.last ?? .white)
            (accent.grounds.first ?? .white)
                .frame(height: posterRect.minY + posterRect.height / 2)
        }
        .ignoresSafeArea()
    }
}

/// The poster, scaled into its stage rect — full-bleed on a phone, a sheet
/// beside the tool column, a rounded card in the Duo's split poses. One helper
/// so the ceremony and the editor draw it identically (the hand-off stays
/// invisible).
struct PosterCard<Content: View>: View {
    let stage: PosterStage
    let accent: PosterAccent
    /// The ceremony keeps the card's own ground (and its lift) hidden until
    /// the colour floods in, so the orbit happens on the dark stage.
    var groundOpacity: Double = 1
    @ViewBuilder var content: Content

    var body: some View {
        let shape = UnevenRoundedRectangle(cornerRadii: stage.cornerRadii, style: .continuous)
        content
            .frame(width: PosterView.width, height: PosterView.height)
            .scaleEffect(stage.scale, anchor: .topLeading)
            .frame(width: stage.posterRect.width, height: stage.posterRect.height, alignment: .topLeading)
            .clipShape(shape)
            .background {
                if stage.isStudioLayout {
                    shape.fill(accent.grounds.last ?? .white)
                        .shadow(color: accent.deep.opacity(0.28), radius: 20, y: 10)
                        .opacity(groundOpacity)
                }
            }
            .offset(x: stage.posterRect.minX, y: stage.posterRect.minY)
    }
}

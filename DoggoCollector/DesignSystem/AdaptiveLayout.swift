//
//  AdaptiveLayout.swift
//  DoggoCollector
//
//  Layout decisions derived from AVAILABLE SPACE — never from a device, an
//  orientation, or a fold pose. This is the whole iPhone Duo adoption story in
//  one file: the outer display is compact width, the inner display is regular
//  width, and every pose in between falls out of that plus the fold's geometry.
//
//  Two rules this file exists to enforce, both straight from Apple's
//  "Designing for iPhone Duo" HIG:
//
//    1. "Avoid fixed widths and display-specific dependencies." Nothing here
//       reads UIScreen; callers hand in the width they actually got.
//    2. "In a grid-style layout, prefer an even number of columns so content
//       divides cleanly" either side of the fold.
//
//  EVERYTHING here is a no-op at phone width. A regular iPhone (393–440pt)
//  takes the same branch it always did, so none of this can regress it.
//

import SwiftUI

enum DoggoAdaptive {

    // MARK: - Grids

    /// Column count for a grid of collectible cards, chosen from the width the
    /// grid actually received.
    ///
    /// Always EVEN. An even count puts a gutter — not a card — over the centre
    /// of the display, which is exactly where the fold lands when the device is
    /// partially closed, so content divides cleanly without any pose-specific
    /// branching.
    ///
    /// Every current iPhone, and the Duo's outer display (434pt of content),
    /// land in the first bucket and get the historical 2 columns.
    static func gridColumns(forContentWidth width: CGFloat) -> Int {
        switch width {
        case ..<520: return 2   // every phone today + Duo outer display
        case ..<860: return 4   // Duo inner display
        default: return 6       // Split View on a very wide arrangement
        }
    }

    /// The widest a single column of reading-style content (a form, a list, a
    /// centred empty state) should be allowed to grow.
    ///
    /// Without this, a full-width button on the inner display is ~900pt wide —
    /// technically correct and genuinely unpleasant.
    static let readableWidth: CGFloat = 640

    /// The widest the floating bottom action bar should grow: exactly the
    /// width it has on a compact display.
    ///
    /// iPhone Duo's outer display is 466pt wide, less the bar's own 16pt
    /// margin either side. So the "Catch a doggo" button is the SAME size
    /// folded and unfolded — open the device and it doesn't stretch, it just
    /// moves. Every current iPhone is narrower than this, so the cap never
    /// binds there and those layouts are untouched.
    ///
    /// It doubles as the app's fold-avoidance strategy for its single most
    /// important control: capped to this and kept on the trailing side, the
    /// button never reaches the centre of the inner display, so it can't be
    /// split by the fold — the HIG's "keep interactive elements out of the
    /// fold", with no pose branching.
    static let actionBarMaxWidth: CGFloat = 466 - 2 * DoggoSpacing.lg

    /// How much room the app's own vertical control rail occupies on iPhone
    /// Duo, so scrolling content can be inset clear of it.
    ///
    /// The rail floats in the content area (it is app chrome, not a system bar
    /// item), so without this inset the buttons sit ON TOP of cards and photos.
    /// Widest rail button (58) plus its padding either side.
    static let railWidth: CGFloat = 58 + 2 * DoggoSpacing.sm

    /// The width at which a layout has room to show two things side by side —
    /// the inner display, essentially. Shared so the gallery's split and the
    /// viewfinder's placement can't drift apart.
    static let wideWidth: CGFloat = 700

    // MARK: - The viewfinder

    /// The viewfinder's aspect ratio, width over height: a 4:3 frame held
    /// upright, the same proportions a phone camera shoots at. FIXED,
    /// everywhere, on every display and in every pose.
    ///
    /// The panel IS the live preview — the chrome floats on top of it — so its
    /// shape is the shape of the frame you're composing. A viewfinder that
    /// changed proportions between one screen and the next would mean the same
    /// dog framed two different ways, so this is a constant and the available
    /// space only ever decides how BIG it gets, never what shape it is.
    static let viewfinderAspect: CGFloat = 3.0 / 4.0

    /// The largest 9:16 viewfinder that fits `container`, keeping `inset`
    /// clear on every side.
    ///
    /// Width-led on a phone (the tall aspect runs out of width first, so it
    /// takes the full inset width); height-led once the display is wide, where
    /// it would otherwise grow past the bottom of the screen. Never edge to
    /// edge: the inset is kept on all four sides so the panel always floats.
    ///
    /// `container` is expected to come from a GeometryReader INSIDE the safe
    /// area, so the vertical bar on iPhone Duo is already excluded and the
    /// panel can't slide under it.
    static func viewfinderSize(in container: CGSize, inset: CGFloat) -> CGSize {
        let maxWidth = max(container.width - 2 * inset, 0)
        let maxHeight = max(container.height - 2 * inset, 0)
        guard maxWidth > 0, maxHeight > 0 else { return .zero }

        var width = maxWidth
        var height = width / viewfinderAspect
        if height > maxHeight {
            height = maxHeight
            width = height * viewfinderAspect
        }
        return CGSize(width: width, height: height)
    }

    /// The viewfinder's corner radius, concentric with the display's own.
    ///
    /// Takes the screen's corner and steps in by the app's standard margin, so
    /// the curve stays parallel to the display's. Deliberately NOT each
    /// screen's own inset: the gallery sits 30 from the edge and Pack sits 16,
    /// and subtracting those gave the same viewfinder two different corner
    /// radii — the gallery's read visibly squarer. It is one control, so it
    /// gets one shape wherever it opens from.
    ///
    /// The floor matters on a display whose corner can't be resolved: 32 still
    /// reads as a rounded panel rather than a rectangle with filed edges.
    static func viewfinderCornerRadius(displayCorner: CGFloat?) -> CGFloat {
        guard let displayCorner, displayCorner > 0 else { return 32 }
        return max(displayCorner - DoggoSpacing.lg, 32)
    }

    // The viewfinder is ALWAYS anchored to the button it grew out of, at every
    // size. Centring it on a wide display was tried and looked adrift — the
    // morph travelled a long way to somewhere the eye wasn't, and the panel
    // lost its relationship to the control that opened it.
}

// MARK: - Readable width

/// Caps and centres reading-style content once the container gets wide, and is
/// a complete no-op below the cap — so every existing iPhone layout is
/// byte-for-byte unchanged.
private struct ReadableWidthModifier: ViewModifier {
    let maxWidth: CGFloat

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: maxWidth)
            .frame(maxWidth: .infinity)
    }
}

extension View {
    /// Keeps a column of content at a comfortable reading width on the inner
    /// display instead of stretching it edge to edge. No-op at phone width.
    func doggoReadableWidth(_ maxWidth: CGFloat = DoggoAdaptive.readableWidth) -> some View {
        modifier(ReadableWidthModifier(maxWidth: maxWidth))
    }
}

extension View {
    /// Gives a Spacer-centred state (loading / empty / error) enough height to
    /// read as centred on screen while it lives inside otherwise
    /// intrinsically-sized scroll content.
    ///
    /// Takes its height from the scroll container rather than from the main
    /// screen, which is ambiguous on a two-display device.
    func doggoCenteredScrollState() -> some View {
        containerRelativeFrame(.vertical) { height, _ in height * 0.6 }
    }
}

// MARK: - Reserved regions (the fold, and the cameras)

/// What the app needs to know about the fold, flattened out of SwiftUI's
/// `ReservedRegion` API so call sites don't each need an availability dance.
///
/// `nil`/empty on every non-folding device and on iOS 27.0, where the API
/// doesn't exist yet — the deployment target is 27.0, so every use of it is
/// behind `#available`.
/// `nonisolated` because `onGeometryChange(for:)` requires a `Sendable` value
/// type, and this file's default actor isolation would otherwise pin the
/// `Equatable` conformance to the main actor.
nonisolated struct DoggoFold: Equatable, Sendable {
    /// The fold's rect in the reporting view's local space. Non-nil only while
    /// the device is actually partially folded (it has zero width when flat).
    var divisionFrame: CGRect?

    static let none = DoggoFold(divisionFrame: nil)

    var isActive: Bool { divisionFrame != nil }

    /// Width available on the leading side of the fold, given the container's
    /// full width. Falls back to the whole width when there's no active fold.
    func leadingRegionWidth(inTotalWidth width: CGFloat) -> CGFloat {
        guard let frame = divisionFrame, frame.minX > 0 else { return width }
        return min(frame.minX, width)
    }

    /// The same, for the trailing side — where the action bar lives.
    func trailingRegionWidth(inTotalWidth width: CGFloat) -> CGFloat {
        guard let frame = divisionFrame, frame.maxX < width else { return width }
        return max(width - frame.maxX, 0)
    }
}

extension View {
    /// Reports the active fold region for this view, if the device has one.
    ///
    /// Wraps `GeometryProxy.reservedRegions(kind: .division)` — iOS 27.1+ — so
    /// callers get a plain value and a guaranteed-empty result everywhere else.
    func onFoldChange(_ action: @escaping (DoggoFold) -> Void) -> some View {
        onGeometryChange(for: DoggoFold.self) { proxy in
            if #available(iOS 27.1, *) {
                // Only ACTIVE regions come back by default, which is what we
                // want: a flat display reports nothing rather than a zero-width
                // rect we'd have to special-case.
                let frame = proxy.reservedRegions(kind: .division).first?.frame
                return DoggoFold(divisionFrame: frame)
            } else {
                return .none
            }
        } action: { action($0) }
    }
}

// MARK: - Which edge the system put its bars on

/// The screen edge iPhone Duo has moved system bars to, or `nil` on a
/// conventional single-screen iPhone where bars stay horizontal.
///
/// This is what lets the app's own floating chrome follow the platform without
/// converting it to system bars. The HIG is emphatic that side placement is
/// "one of the core patterns of iPhone Duo" and that controls should keep
/// their relative positions across poses — but it's equally emphatic that
/// "labels that include text stay in a horizontal bar." So symbol-only circles
/// move to the rail; labelled pills ("Catch a doggo", "Care Mode") don't.
///
/// On every current iPhone this resolves to `nil`, so the rail branch can't
/// fire and those layouts are untouched.
nonisolated struct DoggoBarEdge: Equatable, Sendable {
    var edge: HorizontalEdge?

    static let none = DoggoBarEdge(edge: nil)

    var isVertical: Bool { edge != nil }

    /// SwiftUI alignment for a rail pinned to this edge.
    var alignment: Alignment {
        switch edge {
        case .leading: .leading
        case .trailing, nil: .trailing
        }
    }
}

extension View {
    /// Reports the edge the system has moved its bars to.
    ///
    /// SwiftUI's own `\.toolbarVerticalEdge` is the authoritative source, but
    /// it's only populated for a view that actually owns a toolbar — and the
    /// screens that need this (Pack home, the gallery) deliberately don't have
    /// one. So this reads the observable consequence instead: bars on the side
    /// produce a horizontal safe-area inset, and a conventional iPhone in
    /// portrait has none.
    func onBarEdgeChange(_ action: @escaping (DoggoBarEdge) -> Void) -> some View {
        modifier(BarEdgeReader(action: action))
    }
}

private struct BarEdgeReader: ViewModifier {
    let action: (DoggoBarEdge) -> Void

    func body(content: Content) -> some View {
        content.onGeometryChange(for: DoggoBarEdge.self) { proxy in
            let insets = proxy.safeAreaInsets
            // A notch/Dynamic Island never produces a horizontal inset this
            // large in portrait, so this threshold cleanly separates "bars are
            // on the side" from ordinary rounded-corner padding.
            let threshold: CGFloat = 24
            if insets.trailing > threshold { return DoggoBarEdge(edge: .trailing) }
            if insets.leading > threshold { return DoggoBarEdge(edge: .leading) }
            return .none
        } action: { action($0) }
    }
}

// MARK: - Immersive surfaces

extension View {
    /// Marks a surface as full-bleed: the system keeps its bars horizontal
    /// rather than moving them to the side, so visual, non-scrolling content
    /// can use the entire display width.
    ///
    /// The HIG explicitly sanctions this — "Consider using the full display
    /// width for interfaces where bars aren't necessary... which works well for
    /// visual, immersive interfaces that don't scroll" — and just as explicitly
    /// says not to do it anywhere else ("In general, don't override the default
    /// bar placement"). So this is only on the photo viewer, the poster studio,
    /// the shelter pass and the share sheet, never on a browse or detail screen.
    func doggoImmersiveSurface() -> some View {
        Group {
            if #available(iOS 27.1, *) {
                self.toolbarVerticalBehavior(.disabled)
            } else {
                self
            }
        }
    }
}

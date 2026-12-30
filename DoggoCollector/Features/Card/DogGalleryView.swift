//
//  DogGalleryView.swift
//  DoggoCollector
//
//  A dog's own screen, modelled 1:1 on Photos' "People & Pets": a dominant
//  cycling hero, a varied-tile mosaic of every photo, and three floating
//  glass controls at each edge.
//
//  Replaces CardDetailView as the destination for a tapped dog. CardDetailView
//  itself is retained untouched in the codebase — its About panel and the
//  insight panel get repurposed from it later.
//
//  Two morphs live here, deliberately on separate namespaces so they can
//  never interfere:
//
//  1. `morphNamespace` — the camera. The exact peer-layer pattern from
//     CollectionView's "Catch a doggo" pill (CLAUDE.md decision #5): geometry
//     rides a trivial background shape, the live preview is a separate
//     crossfading peer layer, never geometry-matched itself.
//  2. `careNamespace` — the Care transition. Tapping Care flies the mosaic
//     into a small fanned stack beside the button while the Guardian dossier
//     takes the grid's place; tapping the stack reverses it. Symmetric for
//     free, since both directions share these ids.
//

import SwiftUI
import SwiftData
import PhotosUI

struct DogGalleryView: View {
    @Bindable var dog: CaughtDog

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(GuardianEntitlementStore.self) private var entitlements
    @Environment(DisplayMetrics.self) private var displayMetrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Only for the freemium free-ward count (decision #25).
    @Query private var catches: [CaughtDog]

    @Namespace private var morphNamespace
    @Namespace private var careNamespace
    /// The Photos-style tile→viewer zoom. Kept separate from the other two
    /// namespaces so the three transitions can never interfere.
    @Namespace private var zoomNamespace

    private enum Surface { case gallery, camera }
    @State private var surface: Surface = .gallery
    /// One palette per on-screen photo; the background steps through them.
    @State private var photoPalettes: [BackgroundPalette] = []
    /// Photos currently on screen (mosaic tiles ≥40% visible, plus the cover
    /// while the hero shows) — the background takes its colours from these.
    @State private var visiblePhotoIDs: Set<UUID> = []
    @State private var heroVisible = true
    /// The live feed mounts only once the panel has finished growing. Keeping
    /// `AVCaptureSession` startup out of the morph's transaction is what stops
    /// it stuttering — and, on an earlier build, freezing outright.
    @State private var showCameraFeed = false
    @State private var careMode = false

    /// The photo whose full-screen viewer is pushed. nil = grid only.
    @State private var viewerPhoto: DogPhoto?

    @State private var showPledgeSheet = false
    @State private var showLogSheet = false
    @State private var showShelterPass = false
    /// Set while the poster studio is up. The cover is bound to the purpose
    /// itself: with a separate flag, the first poster opened on a stale one.
    @State private var posterPurpose: PosterPurpose?
    @State private var showRename = false
    @State private var renameText = ""
    @State private var showEditBreed = false
    @State private var editBreedText = ""
    @State private var photosPickerItems: [PhotosPickerItem] = []
    @State private var isImporting = false
    @State private var toastMessage: String?

    /// How many mosaic tiles physically fly into the stack. The rest fade
    /// toward it — flying 200 tiles is what would make this stutter, and
    /// past ~5 the stack is visually full anyway.
    private static let flyingTileCount = 5

    /// The one leading/trailing margin every element on this screen shares —
    /// the floating bars, the hero name, the camera panel, and the dossier
    /// sections. A touch more than DoggoSpacing.xl (24) so the whole screen
    /// breathes a little wider than the app's default content margin.
    private let screenInset: CGFloat = 30

    /// The size this screen actually got, and the fold if there is one — every
    /// adaptive decision below comes from these, never from `UIScreen`.
    @State private var containerSize: CGSize = .zero
    /// The horizontal safe-area insets, so the hero can bleed past them.
    ///
    /// The GeometryReader sits inside the safe area, so `geo.size.width` stops
    /// at the vertical bar — sizing the hero to that left a cream gutter down
    /// the trailing edge. But simply making the hero WIDER grows the scroll
    /// content and shifts the whole screen sideways. So the hero takes the
    /// full width and then pulls it back in with matching NEGATIVE padding:
    /// it draws edge to edge while its parent still measures it at the
    /// container width.
    @State private var hInsets: (leading: CGFloat, trailing: CGFloat) = (0, 0)

    // No `bleedWidth` either: the hero fills its column and bleeds past the
    // safe area with the negative padding at its call site, for the same
    // reason.
    @State private var fold: DoggoFold = .none
    /// Which edge iPhone Duo moved system bars to, or nil on a conventional
    /// iPhone. Symbol-only chrome follows it; the labelled Care Mode pill
    /// stays a horizontal bottom control, per the HIG.
    @State private var barEdge: DoggoBarEdge = .none

    /// Mosaic column count, from the width the grid actually has.
    ///
    /// The mosaic is full-bleed, so this is the container width. Even counts on
    /// a wide display keep a gutter — not a photo — over the fold; the classic
    /// 3 stays on every phone and on the Duo's outer display, where it's the
    /// reference layout and there's no fold to divide anything.
    private var mosaicColumns: Int {
        let width = isSplitLayout ? splitPaneWidth : containerSize.width
        return width < 520 ? 3 : DoggoAdaptive.gridColumns(forContentWidth: width)
    }

    /// The hero's height. 430 is the design's value and the FLOOR — shrinking
    /// it clipped the item-count line under the mosaic, so this only ever
    /// grows, and only on a container tall enough to warrant it. Every phone
    /// and both Duo displays land on exactly 430, unchanged.
    private var heroHeight: CGFloat {
        guard containerSize.height > 0 else { return 430 }
        return min(max(430, containerSize.height * 0.5), 560)
    }

    /// The viewfinder's corners — the same fixed, device-concentric smooth
    /// rounded rect as CollectionView's panel, so the camera looks identical
    /// whichever button opened it. Fixed rather than `ConcentricRectangle`,
    /// which re-resolves every frame of the morph and made it hitch — see
    /// CollectionView's `panelShape`.
    private var galleryPanelShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: panelCornerRadius, style: .continuous)
    }

    /// The same radius the Pack screen's viewfinder uses — one control, one
    /// shape, whichever button opened it.
    private var panelCornerRadius: CGFloat {
        DoggoAdaptive.viewfinderCornerRadius(displayCorner: displayMetrics.displayCornerRadius)
    }

    /// The mosaic's width: the display, less the rail it must stay clear of.
    /// On a wide display a ward's dossier sits BESIDE the gallery instead of
    /// replacing it — the inner display has room for both, and swapping one
    /// for the other wastes most of it.
    ///
    /// The HIG's arrangement-view guidance is the model here ("a layout that
    /// places two views side by side translates directly to a split
    /// arrangement"), but `ArrangementView` itself is explicitly documented as
    /// unusable inside a scrollable container, and both panes here scroll. So
    /// this is a plain split of two independently-scrolling columns, which is
    /// the same result with predictable layout behaviour.
    /// Permanent on a wide display for a ward — not a mode you toggle into.
    /// The inner display has room for the gallery AND the dossier, so showing
    /// one at a time wastes most of it.
    private var isSplitLayout: Bool { dog.isWard && containerSize.width >= DoggoAdaptive.wideWidth }

    // No `mosaicWidth`. Every computed value for it disagreed with the width
    // the column actually had, and any mismatch makes the grid narrower than
    // its column and CENTRES it — the stray margin that kept reappearing
    // either side of the photos. Outside the split the mosaic just fills its
    // column; inside it, the pane width is passed explicitly.

    private var panelMaxWidth: CGFloat {
        let available = containerSize.width > 0 ? containerSize.width : DoggoAdaptive.actionBarMaxWidth
        let leading = fold.leadingRegionWidth(inTotalWidth: available)
        return min(DoggoAdaptive.actionBarMaxWidth, leading) - 2 * bottomBarInset
    }

    /// The viewfinder: always 9:16, always inset from every edge, always
    /// anchored to the camera button it grew out of. `containerSize` already
    /// excludes the vertical bar, so it keeps clear of it with no
    /// pose-specific arithmetic.
    private var viewfinder: CGSize {
        DoggoAdaptive.viewfinderSize(in: containerSize, inset: bottomBarInset)
    }

    private var photos: [DogPhoto] { dog.sortedPhotos }

    /// The visible photos in gallery order, cover first while the hero shows.
    private var paletteSourcePhotos: [DogPhoto] {
        let all = photos
        let cover = heroVisible ? all.first(where: \.isCover) ?? all.first : nil
        let tiles = all.filter { visiblePhotoIDs.contains($0.id) && $0.id != cover?.id }
        return (cover.map { [$0] } ?? []) + tiles
    }
    private var paletteKey: String {
        paletteSourcePhotos.map(\.id.uuidString).joined(separator: "|") + "#\(photos.count)"
    }
    private var wardCount: Int {
        catches.filter { $0.isWard && !$0.receivedViaHandover }.count
    }
    /// Slightly looser than the camera morph — this one carries many tiles at
    /// once and a stiff spring makes a crowd of them look mechanical.
    private var careAnimation: Animation { .spring(response: 0.55, dampingFraction: 0.86, blendDuration: 0) }

    var body: some View {
        // A GeometryReader, NOT an `.onGeometryChange` on the ZStack.
        //
        // Measuring the stack and then sizing things inside it from that
        // measurement is a feedback loop — the hero, the mosaic and the camera
        // panel all take their width from it, and their own width demands feed
        // straight back into it. That pinned the layout engine at 100% CPU and
        // hung the app the moment this screen opened. A GeometryReader's size
        // is fixed by its PARENT, so nothing inside can grow it.
        // Same fix, same reason, as CollectionView.
        GeometryReader { geo in
        ZStack(alignment: .bottom) {
            LivingBackground(cycling: photoPalettes, isPaused: surface == .camera)
                // Takes its colours from the photos currently on screen, one
                // photo after another (DogPalette), re-derived as
                // the user scrolls — briefly debounced so a fling doesn't
                // recompute for every tile.
                .task(id: paletteKey) {
                    try? await Task.sleep(for: .milliseconds(250))
                    guard !Task.isCancelled else { return }
                    let onScreen = paletteSourcePhotos
                    photoPalettes = onScreen.isEmpty
                        ? [await DogPalette.palette(for: dog)]
                        : await DogPalette.palettesPerPhoto(onScreen)
                }
                // Probe rides the fixed background: reading it from the root
                // let the bars' own layout feed back into the measurement.
                .onBarEdgeChange { barEdge = $0 }


            // Only the scrolling content bleeds under the status bar (so the
            // hero runs full height). The bars stay INSIDE the safe area —
            // ignoring it on the whole ZStack pushed them out too, which is
            // what left every floating control jammed against the screen
            // edge and forced a magic .padding(.top, 60) to compensate.
            scrollContent
                // The hero is full-bleed media, so it bleeds past the safe
                // area on EVERY edge — not just .top. On iPhone Duo the bars
                // sit on the SIDE, so bleeding only the top left a cream
                // gutter down the trailing edge with the status bar floating
                // in it. The bars below stay inside the safe area, which is
                // what keeps the controls reachable.
                .ignoresSafeArea()
                // No blur or allowsHitTesting here: a modifier that switches on
                // a ScrollView while it's being pulled makes SwiftUI add the
                // top safe area to it again, for good (same as CollectionView).
                // The blur is on the content; the scrim below blocks touches.

            // Blur is purely visual — without this scrim, taps in the dimmed
            // margin fall through to the content underneath (the same bug
            // CollectionView's camera panel already had to fix).
            if surface == .camera {
                Color.clear
                    .contentShape(Rectangle())
                    .ignoresSafeArea()
                    .onTapGesture { closeCamera() }
            }

            // The camera button is a floating bottom-leading control on EVERY
            // device — it is the source of the camera morph, and a toolbar is
            // a separate hosting context that geometry cannot animate across.
            // Removed entirely while the camera is up — never just hidden —
            // because leaving a second live `matchedGeometryEffect` source for
            // "gallerySurface" in the hierarchy is what broke this screen once
            // already (decision #27).
            ZStack {
                if surface == .gallery {
                    if barEdge.isVertical {
                        barColumnControls
                    } else {
                        bottomBar
                    }
                }
            }

            // Stable anchor for the camera panel (see decision #5 — wrapping
            // the conditional in its own ZStack stops SwiftUI sliding it in
            // from a screen edge).
            ZStack {
                if surface == .camera {
                    cameraPanel
                        .frame(width: viewfinder.width, height: viewfinder.height)
                        .frame(maxWidth: .infinity, maxHeight: .infinity,
                               alignment: barEdge.isVertical ? .bottomTrailing : .bottomLeading)
                        .padding(.horizontal, bottomBarInset)
                        .padding(.bottom, bottomBarInset)
                }
            }
            // Shares the camera button's frame, so the panel's bottom edge
            // lines up with the button it grew out of.
            .ignoresSafeArea(.container, edges: bottomBarSafeAreaEdges)
        }
        .frame(width: geo.size.width, height: geo.size.height)
        .onAppear {
            containerSize = geo.size
            hInsets = (geo.safeAreaInsets.leading, geo.safeAreaInsets.trailing)
        }
        .onChange(of: geo.size) { _, newValue in
            containerSize = newValue
            hInsets = (geo.safeAreaInsets.leading, geo.safeAreaInsets.trailing)
        }
        .onFoldChange { fold = $0 }
        // Care mode (photos collapsed into the stack) only exists in the
        // single-column layout. The split already shows the dossier beside
        // the photos, so arriving there — e.g. unfolding the Duo while in
        // Care mode — expands the photos back out instead of carrying the
        // collapsed state into a layout that has no use for it.
        .onChange(of: isSplitLayout) { _, isSplit in
            if isSplit && careMode { setCareMode(false) }
        }
        .toast(message: $toastMessage)
        .trackScreen("dog_gallery")
        .navigationBarBackButtonHidden(true)
        // A REAL toolbar, so the system places these in iPhone Duo's vertical
        // bar instead of us floating them beside it. The bar's background is
        // hidden so the hero still reads as full-bleed underneath it.
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { dismiss() } label: { Label("Back", systemImage: "chevron.left") }
                    .tint(DoggoColor.marigold)
            }
            ToolbarItem(placement: .topBarTrailing) { galleryOverflowMenu.tint(DoggoColor.marigold) }
            ToolbarItem(placement: .topBarTrailing) { addPhotosButton.tint(DoggoColor.marigold) }
            ToolbarItem(placement: .topBarTrailing) { posterButton.tint(DoggoColor.marigold) }
            // On iPhone Duo the camera and the care action join the vertical
            // bar too, as symbol-only items (the HIG keeps TEXT-bearing items
            // horizontal, so these drop their labels here and keep them only
            // for the overflow menu and VoiceOver). On a conventional iPhone
            // they stay the floating bottom bar they have always been.
            if let phone = dog.assignedClinicPhone, let url = telURL(phone) {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { UIApplication.shared.open(url) } label: {
                        Label("Call clinic", systemImage: "phone.fill")
                    }
                    .tint(DoggoColor.callGreen)
                }
            }
        }
        .sheet(isPresented: $showPledgeSheet) {
            GuardianPledgeSheet(dog: dog, wardCount: wardCount) {
                toastMessage = "You're now \(dog.name)'s Guardian \u{2713}"
                // Drop straight into the dossier they just unlocked. In the
                // split the dossier is already on screen beside the photos.
                if !isSplitLayout {
                    withAnimation(careAnimation) { careMode = true }
                }
            }
        }
        .sheet(isPresented: $showLogSheet) {
            LogInteractionSheet(dog: dog) { toastMessage = $0 }
        }
        .fullScreenCover(isPresented: $showShelterPass) { ShelterPassView(dog: dog) }
        .fullScreenCover(item: $posterPurpose) { PosterStudioView(dog: dog, purpose: $0) }
        .navigationDestination(item: $viewerPhoto) { photo in
            PhotoViewerView(dog: dog, initialPhotoID: photo.id, zoomNamespace: zoomNamespace)
        }
        .alert("Rename doggo", isPresented: $showRename) {
            TextField("Name", text: $renameText)
                .autocorrectionDisabled()   // "Laddu" is not "Lady"
            Button("Save") {
                let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    dog.name = trimmed
                    EventTracker.track("dog_renamed", ["dog_id": .id(dog.id), "where": "gallery"])
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Edit breed", isPresented: $showEditBreed) {
            TextField("Breed", text: $editBreedText)
                .autocorrectionDisabled()
            Button("Save") {
                let trimmed = editBreedText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    dog.setUserEditedBreed(trimmed)
                    EventTracker.track("breed_edited", ["dog_id": .id(dog.id), "breed": .string(trimmed), "where": "gallery"])
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .onChange(of: photosPickerItems) { _, items in
            guard !items.isEmpty else { return }
            Task { await importPhotos(items) }
        }
        }
    }

    // MARK: - Scrolling content

    @ViewBuilder
    private var scrollContent: some View {
        if isSplitLayout {
            // Care on the LEADING side, the photos on the TRAILING side: the
            // photos sit under the vertical bar's gallery controls (add
            // photo, poster, camera), and the dossier — the thing you read
            // and act on — lands where reading starts.
            HStack(spacing: 0) {
                ScrollView {
                    GuardianDossierView(dog: dog) { toastMessage = $0 }
                        .padding(.horizontal, screenInset)
                        .padding(.vertical, DoggoSpacing.lg)
                        .padding(.bottom, 120)
                        .blur(radius: surface == .camera ? 6 : 0)
                }
                .scrollIndicators(.hidden)
                .frame(width: leftPaneWidth)

                // The crease. Empty by construction, so no control can land
                // on it while the device is partially folded.
                if foldGap > 0 {
                    Color.clear.frame(width: foldGap)
                }

                ScrollView {
                    VStack(spacing: 0) {
                        heroView
                        mosaic
                            .frame(width: galleryPaneWidth)
                            .padding(.top, 3)
                    }
                    // The clip rides the SCROLLING content, so only the top
                    // corners are ever on screen — the panel reads as a
                    // rounded top that carries on downward, and the bottom
                    // corners sit far below the last photo.
                    .clipShape(galleryPanelInsetShape)
                    .padding(.top, galleryPanelInset)
                    .padding(.trailing, galleryPanelInset)
                    .padding(.bottom, 120)
                    .blur(radius: surface == .camera ? 6 : 0)
                }
                .scrollIndicators(.hidden)
                // The photos run on under the vertical bar to the screen's
                // true trailing edge — the bar's glass controls float over
                // them, like they do over the hero on the folded display.
                // Widened frame + matching NEGATIVE padding: the column draws
                // wider but still MEASURES as `rightPaneWidth`, so it can't
                // grow the HStack and shove the dossier sideways (decision
                // #35, rules 6-7).
                .frame(width: rightPaneWidth + hInsets.trailing)
                .padding(.trailing, -hInsets.trailing)
            }
            .transition(.opacity)
        } else {
            ScrollView {
                VStack(spacing: 0) {
                    heroView

                    if careMode {
                        GuardianDossierView(dog: dog) { toastMessage = $0 }
                            // Same leading/trailing inset as the hero name and
                            // the floating bar.
                            .padding(.horizontal, screenInset)
                            .padding(.vertical, DoggoSpacing.lg)
                            // The REAL safe-area insets (0 on a portrait
                            // iPhone; clears iPhone Duo's side bar). Not
                            // `.safeAreaPadding(.horizontal)` — with no length
                            // that adds the system's default padding (~16pt),
                            // which pushed the dossier ~46pt in while the hero
                            // name and bottom controls sit at 30.
                            .padding(.leading, hInsets.leading)
                            .padding(.trailing, hInsets.trailing)
                            .doggoReadableWidth()
                            .transition(.asymmetric(
                                insertion: .opacity.combined(with: .offset(y: 28)),
                                removal: .opacity
                            ))
                    } else {
                        // Butted straight against the hero — no gap, matching
                        // the reference where the mosaic reads as continuing
                        // the image rather than sitting in its own section.
                        mosaic
                            .frame(maxWidth: .infinity)
                            .padding(.top, 3)
                    }
                }
                .padding(.bottom, 120)
                .blur(radius: surface == .camera ? 6 : 0)
            }
            .scrollIndicators(.hidden)
        }
    }

    /// The left pane's width.
    ///
    /// When the device is partially folded this is the fold's leading edge, so
    /// the two panes land either side of the crease and NOTHING interactive
    /// sits on it — the HIG's "keep interactive elements out of the fold".
    /// Flat, it's a straight half.
    ///
    /// No `railWidth` subtraction here: `containerSize` comes from a
    /// GeometryReader INSIDE the safe area, which already excludes the
    /// vertical bar. Subtracting it again is what left a wide dead strip
    /// between the dossier and the bar.
    private var leftPaneWidth: CGFloat {
        if let fold = fold.divisionFrame, fold.minX > 0 { return fold.minX }
        return max(containerSize.width / 2, 0)
    }

    /// The crease itself — zero when the device is flat.
    private var foldGap: CGFloat { fold.divisionFrame?.width ?? 0 }

    private var rightPaneWidth: CGFloat {
        max(containerSize.width - leftPaneWidth - foldGap, 0)
    }

    /// Kept for the mosaic's column count, which only needs a rough pane size.
    private var splitPaneWidth: CGFloat { galleryPaneWidth }

    /// Inside the split layout the photos stop being edge-to-edge media and
    /// become an inset rounded panel, so the two columns read as a matched
    /// pair rather than one bled image butted against one padded list.
    ///
    /// The same inset on the top and on the trailing (screen) edge — the
    /// photos run on under the vertical bar but stop this far short of the
    /// display edge, matching the dossier's top padding across the fold.
    /// Nothing on the leading edge: the fold already separates the columns.
    private var galleryPanelInset: CGFloat { DoggoSpacing.lg }

    /// The photo panel's own width: the pane plus the strip under the
    /// vertical bar it bleeds into, less the trailing inset.
    ///
    /// An explicit width is only safe because the pane width is authoritative
    /// here (it comes from the fold, or from half the container) — outside the
    /// split both the hero and the mosaic still simply fill their column.
    private var galleryPaneWidth: CGFloat {
        max(rightPaneWidth + hInsets.trailing - galleryPanelInset, 0)
    }

    /// Top-leading faces the fold (a plain 28); top-trailing meets the
    /// display's own rounded corner, so it takes the concentric radius — the
    /// display corner less the top inset — to keep an even gap around it.
    private var galleryPanelInsetShape: UnevenRoundedRectangle {
        let outer = max((displayMetrics.displayCornerRadius ?? 0) - galleryPanelInset, 28)
        return UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: outer, style: .continuous)
    }

    private var heroView: some View {
        GalleryHeroView(dog: dog,
                        contentInset: screenInset,
                        // nil outside the split: fill the column, then bleed
                        // past the safe area with the negative padding below.
                        // A computed width here disagreed with the column's
                        // real width and shifted the whole hero sideways.
                        width: isSplitLayout ? galleryPaneWidth : nil,
                        height: heroHeight,
                        playbackState: !heroVisible ? .offscreen : surface == .camera ? .paused : .playing)
            // Full-width mode draws edge to edge but measures as the container
            // width, so it can't shift the rest of the screen. In split mode
            // the pane already has an explicit width, so no bleed.
            .padding(.leading, isSplitLayout ? 0 : -hInsets.leading)
            .padding(.trailing, isSplitLayout ? 0 : -hInsets.trailing)
            .onScrollVisibilityChange(threshold: 0.3) { heroVisible = $0 }
    }

    private var mosaic: some View {
        MosaicLayout(columns: mosaicColumns, spacing: 3) {
            ForEach(Array(photos.enumerated()), id: \.element.id) { index, photo in
                mosaicTile(photo, index: index)
            }
        }
        .padding(.top, 3)
    }

    private func mosaicTile(_ photo: DogPhoto, index: Int) -> some View {
        Button { viewerPhoto = photo } label: {
            Color.clear
                .overlay {
                    if let image = PhotoDecoder.image(from: photo.imageData, size: .tile, cacheKey: photo.id.uuidString) {
                        Image(uiImage: image).resizable().scaledToFill()
                    } else {
                        PolkaDotPlaceholder(seed: photo.id.hashValue)
                    }
                }
                .clipped()
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Photo \(index + 1) of \(photos.count)")
        // The zoom transition's source: this tile is what the viewer enlarges
        // out of and shrinks back into.
        .matchedTransitionSource(id: photo.id, in: zoomNamespace)
        .onScrollVisibilityChange(threshold: 0.4) { visible in
            if visible { visiblePhotoIDs.insert(photo.id) } else { visiblePhotoIDs.remove(photo.id) }
        }
        // Only the first few tiles carry the shared id — those are the
        // ones that physically fly into the stack (the Care transition).
        .matchedGeometryEffect(
            id: index < Self.flyingTileCount ? "carePhoto-\(photo.id)" : "carePhotoIdle-\(photo.id)",
            in: careNamespace,
            isSource: !careMode
        )
    }

    // MARK: - Toolbar content
    //
    // Plain labels, no `.glassCircleChrome()`: a native toolbar already gives
    // each item its own glass circle, and stacking ours on top renders two
    // overlapping circles (decision #14's bug, relearned).

    private var galleryOverflowMenu: some View {
        Menu {
            Button("Rename", systemImage: "pencil") {
                renameText = dog.name
                showRename = true
            }
            Button("Edit breed", systemImage: "pencil") {
                editBreedText = dog.breedLabel
                showEditBreed = true
            }
            // Lifecycle actions are Guardian-only and only meaningful while
            // the ward is still active.
            if dog.isWard && dog.wardStatus == .active {
                Divider()
                Button("Adopted", systemImage: "heart.fill") { archiveWard(as: .adopted) }
                Button("Passed away", systemImage: "leaf.fill") { archiveWard(as: .passed) }
                Button("Lost contact", systemImage: "questionmark.circle") { archiveWard(as: .lostContact) }
            }
        } label: {
            // The ellipsis stays reserved for overflow, per the HIG.
            Label("More", systemImage: "ellipsis")
        }
    }

    /// A Guardian adds photos to a dog any time, not just at the catch.
    private var addPhotosButton: some View {
        PhotosPicker(selection: $photosPickerItems, maxSelectionCount: nil, matching: .images) {
            if isImporting {
                ProgressView()
            } else {
                Label("Add photos", systemImage: "plus")
            }
        }
        .disabled(isImporting)
    }

    private func telURL(_ phone: String) -> URL? {
        let digits = phone.filter { $0.isNumber || $0 == "+" }
        return digits.isEmpty ? nil : URL(string: "tel://\(digits)")
    }

    // MARK: - Bottom bar

    /// The two primary controls where iPhone Duo puts its vertical bar: the
    /// care action, and the camera below it, each its own circle with a real
    /// gap between them rather than one clubbed-together control.
    ///
    /// Floating rather than `ToolbarItem`s, deliberately. The system would
    /// happily stack them at the foot of its bar, but a toolbar is a separate
    /// hosting context and `matchedGeometryEffect` cannot animate across one —
    /// as a toolbar item the camera could never grow into the viewfinder. This
    /// sits in the same column, on the same margins, and keeps the morph.
    private var barColumnControls: some View {
        VStack(spacing: DoggoSpacing.md) {
            careCircleButton
            if careMode { photoStack } else { cameraButton }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.trailing, bottomBarInset)
        .padding(.bottom, bottomBarInset)
        .ignoresSafeArea(.container, edges: .bottom)
        // Slides the column across the strip the system's bar occupies, so it
        // lines up under the Map and Care buttons instead of beside them. An
        // offset, never `.ignoresSafeArea(.trailing)`, which would resize this
        // layer and shift every other layer on the screen (see CollectionView).
        .offset(x: hInsets.trailing)
    }

    /// The circular form of the care action, for the vertical-bar column.
    private var careCircleButton: some View {
        Button(action: careAction) {
            Image(systemName: careGlyph)
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(DoggoColor.marigold)
                .glassCircleChrome(size: 58)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(careTitle)
    }

    /// The bar's contents, kept as their own property. Inlined into the
    /// modifier chain below, the whole expression stopped type-checking within
    /// the compiler's budget.
    @ViewBuilder
    private var bottomBarContent: some View {
        HStack(spacing: DoggoSpacing.md) {
            // The photo stack is the Care transition's landing target, so it
            // has to stay beside the button that reverses it — and it is the
            // only way back out of Care mode, on every device.
            //
            // The camera button stays a floating control rather than a toolbar
            // item: it carries the camera morph's `matchedGeometryEffect`
            // anchor, and a toolbar is a separate hosting context that geometry
            // can't animate across (the same reason the Gotcha card can't live
            // in a sheet, decision #5).
            if careMode {
                photoStack
            } else {
                cameraButton
            }

            // On iPhone Duo the care action is a real ToolbarItem in the
            // vertical bar, so showing it here too would double it up.
            if !barEdge.isVertical {
                centerButton
            }
        }
    }

    private var bottomBar: some View {
        GlassEffectContainer { bottomBarContent }
            // Capped and leading-aligned for the same reason CollectionView's
            // action bar is: on the inner display an uncapped Care Mode pill
            // grows to ~900pt and straddles the fold. No-op at phone width.
            .frame(maxWidth: panelMaxWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Same margin on the side as on the bottom, measured from the
            // true screen edges — exactly how the Pack screen's "Catch a
            // doggo" bar sits.
            .padding(.horizontal, bottomBarInset)
            .padding(.bottom, bottomBarInset)
            .ignoresSafeArea(.container, edges: bottomBarSafeAreaEdges)
    }

    /// The bottom controls (and the camera panel they grow into) sit at a
    /// fixed margin from the TRUE screen edges on every device — the same
    /// rule as the Pack screen's action bar. Padding above the safe area
    /// instead stacked the margin on top of the ~34pt home-indicator inset
    /// and left the Care pill and camera button floating ~50pt up.
    /// Explicitly typed, not an inline ternary at the call sites: `[]` on its
    /// own gives the type-checker nothing to work with, and inside these
    /// view-builder chains it blew the expression's time budget outright.
    private var bottomBarSafeAreaEdges: Edge.Set { .bottom }

    private var bottomBarInset: CGFloat {
        barEdge.isVertical ? DoggoSpacing.xl : DoggoSpacing.lg
    }

    /// For a ward it's a menu that also offers the Guardian-only Shelter
    /// Pass; a non-ward goes straight to the poster.
    @ViewBuilder
    private var posterButton: some View {
        if dog.isWard {
            Menu {
                Button { openPoster() } label: { Label("Make poster", systemImage: "photo.artframe") }
                Button { showShelterPass = true } label: { Label("Make shelter pass", systemImage: "doc.text.fill") }
            } label: {
                Label("Make poster or shelter pass", systemImage: "photo.artframe")
            }
        } else {
            Button { openPoster() } label: {
                Label("Make poster", systemImage: "photo.artframe")
            }
        }
    }

    /// Visually identical to the Share button on the other side — same glass
    /// circle, same size, just a camera glyph. It additionally carries the
    /// morph's geometry anchor; that's safe here because this is plain
    /// SwiftUI content (an SF Symbol in a glass circle), not the UIKit-backed
    /// kind decision #5 forbids geometry-matching. `.glassEffectTransition`
    /// stops the glass material running its own transition and fighting the
    /// frame interpolation.
    /// Structurally identical to the Share button on the other side (same
    /// `Button` + `glassCircleChrome`), so the two read as a matched pair —
    /// with the morph's geometry anchor added on an inert layer behind it.
    ///
    /// Both details are load-bearing. `glassCircleChrome` applies
    /// `.glassEffect(.interactive)`, which consumes touches itself, so the
    /// tap has to be owned by a real `Button` wrapping it (an
    /// `onTapGesture` on a parent gets swallowed by the glass and the button
    /// goes dead — observed twice while building this). And the shared id
    /// rides `Color.clear`, never the button: `matchedGeometryEffect`
    /// replaces a view's layout geometry, which is exactly decision #5's
    /// rule about keeping the anchor on a trivial shape.
    private var cameraButton: some View {
        Button { openCamera() } label: {
            Image(systemName: "camera.fill")
                .foregroundStyle(DoggoColor.marigold)
                .glassCircleChrome(size: 58)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Take a photo of \(dog.name)")
        .background(
            Color.clear
                .matchedGeometryEffect(id: "gallerySurface", in: morphNamespace)
        )
    }

    /// The 5 flown tiles, fanned. Each keeps the shared id from its mosaic
    /// position, so SwiftUI interpolates the flight itself.
    private var photoStack: some View {
        ZStack {
            ForEach(Array(photos.prefix(Self.flyingTileCount).enumerated().reversed()), id: \.element.id) { index, photo in
                Group {
                    if let image = PhotoDecoder.image(from: photo.imageData, size: .avatar, cacheKey: photo.id.uuidString) {
                        Image(uiImage: image).resizable().scaledToFill()
                    } else {
                        PolkaDotPlaceholder(seed: photo.id.hashValue)
                    }
                }
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(.white, lineWidth: 1.5))
                .shadow(color: .black.opacity(0.18), radius: 3, y: 2)
                .rotationEffect(.degrees(Double(index) * -5))
                .offset(x: CGFloat(index) * 2.5, y: CGFloat(index) * -2)
                .matchedGeometryEffect(id: "carePhoto-\(photo.id)", in: careNamespace, isSource: careMode)
            }
        }
        .frame(width: 58, height: 58)
        .contentShape(Rectangle())
        .onTapGesture { setCareMode(false) }
        .accessibilityElement()
        .accessibilityLabel("Back to photos")
        .accessibilityAddTraits(.isButton)
    }

    // One definition of the care action — what it does, what it's called, what
    // it looks like — shared by the labelled pill and the circle, so the two
    // forms can't drift apart.

    private var careTitle: String {
        if isSplitLayout || careMode { "Log Interaction" }
        else if dog.isWard { "Care" }
        else { "Care Mode" }
    }

    private var careGlyph: String {
        if isSplitLayout || careMode { "checkmark.circle.fill" }
        else if dog.isWard { "heart.text.square.fill" }
        else { "pawprint.fill" }
    }

    private func careAction() {
        if isSplitLayout || careMode { showLogSheet = true }
        else if dog.isWard { setCareMode(true) }
        else { showPledgeSheet = true }
    }

    /// Care Mode → Care → Log Interaction, depending on where this dog is.
    private var centerButton: some View {
        PillButton(title: careTitle, systemImage: careGlyph, action: careAction)
    }

    // MARK: - Camera panel

    private var cameraPanel: some View {
        ZStack {
            // A SOURCE, not a follower. As `isSource: false` this panel was
            // waiting to adopt the camera button's geometry — but the bottom
            // controls are removed from the hierarchy the moment the camera
            // opens, so the source vanished in the same transaction and the
            // panel simply appeared at its own frame with no morph at all.
            // Two sources under one id, in branches that are never both on
            // screen, is the pattern the Pack screen's pill uses: SwiftUI
            // interpolates from the outgoing one to the incoming one.
            // Shadow on this plain shape only — on the whole ZStack it
            // re-rasterized the live feed's layer every frame of the morph.
            galleryPanelShape
                .fill(Color.black)
                .shadow(color: .black.opacity(0.25), radius: 24, y: 8)
                .matchedGeometryEffect(id: "gallerySurface", in: morphNamespace)

            if showCameraFeed {
                // Overlay on a flexible Color.clear: always exactly the panel's
                // size, never grows it — see CollectionView's cameraPanel.
                Color.clear
                    .overlay {
                        CameraView(
                            onClose: { closeCamera() },
                            galleryDog: dog,
                            onAddedToGallery: {
                                closeCamera()
                                toastMessage = "Photo added to \(dog.name)'s gallery \u{2713}"
                            }
                        )
                    }
                    .clipShape(galleryPanelShape)
                    .transition(.opacity)
            }
        }
    }

    // MARK: - Actions

    private func openCamera() {
        EventTracker.track("camera_opened", ["source": "gallery", "dog_id": .id(dog.id)])
        withAnimation(DoggoMotion.cameraOpen) { surface = .camera }
        // The panel grows, then — once the growth is visually complete — the
        // feed fades up on top of it, so camera setup never costs a mid-morph frame.
        DispatchQueue.main.asyncAfter(deadline: .now() + DoggoMotion.cameraOpenDuration * DoggoMotion.feedRevealFraction) {
            guard surface == .camera else { return }
            withAnimation(DoggoMotion.feedReveal) { showCameraFeed = true }
        }
    }

    /// Default the poster's purpose from context: a ward you look after most
    /// likely needs a Missing poster; a dog you've merely logged, a Found one.
    /// The purpose is changeable on the pre-flight screen either way.
    private func openPoster() {
        EventTracker.track("poster_studio_opened", ["dog_id": .id(dog.id), "is_ward": .bool(dog.isWard)])
        posterPurpose = dog.isWard ? .missing : .found
    }

    private func closeCamera() {
        showCameraFeed = false
        withAnimation(DoggoMotion.cameraClose) { surface = .gallery }
    }

    private func setCareMode(_ on: Bool) {
        // Under Reduce Motion the tiles don't fly — the two states just
        // crossfade (standing rule for every animated element here).
        if on != careMode { EventTracker.track(on ? "dossier_opened" : "dossier_closed", ["dog_id": .id(dog.id)]) }
        withAnimation(reduceMotion ? .easeInOut(duration: 0.25) : careAnimation) {
            careMode = on
        }
    }

    private func archiveWard(as status: WardStatus) {
        dog.wardStatus = status
        MedicationReminder.cancelAll(for: dog)
        EventTracker.track("ward_status_changed", ["dog_id": .id(dog.id), "status": .string(dog.wardStatusRaw)])
        toastMessage = status.archiveToast
        if careMode { setCareMode(false) }
    }

    private func importPhotos(_ items: [PhotosPickerItem]) async {
        isImporting = true
        defer { isImporting = false }
        var nextIndex = (dog.sortedPhotos.last?.sortIndex ?? -1) + 1
        var added = 0
        for item in items {
            guard let raw = try? await item.loadTransferable(type: Data.self) else { continue }
            // Downscale on import exactly like medical records do — a
            // library pick can be 48MP+, which is the oversize class that
            // caused this app's jetsam kills (memory_crash_fixes.md).
            let data = PhotoDecoder.image(from: raw, size: .document)?
                .jpegData(compressionQuality: 0.85) ?? raw
            let photo = DogPhoto(
                imageData: data,
                dateTaken: .now,
                isCover: false,
                sortIndex: nextIndex,
                dog: dog
            )
            modelContext.insert(photo)
            nextIndex += 1
            added += 1
        }
        photosPickerItems = []
        guard added > 0 else { return }
        try? modelContext.save()
        EventTracker.track("photos_added", ["dog_id": .id(dog.id), "count": .int(added),
                                            "source": "photo_library", "is_ward": .bool(dog.isWard)])
        toastMessage = "\(added) photo\(added == 1 ? "" : "s") added \u{2713}"
    }
}

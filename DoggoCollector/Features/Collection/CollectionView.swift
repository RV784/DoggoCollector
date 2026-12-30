//
//  CollectionView.swift
//  DoggoCollector
//
//  "Your Pack" — the daily-open home screen. Collector-first: no streak,
//  just what you've actually caught.
//

import SwiftUI
import SwiftData

private enum SurfaceState {
    case idle
    case camera
    case celebration
}

struct CollectionView: View {
    /// The launch wall is still on top.
    var isCovered = false

    @Environment(AccountAuthProvider.self) private var authProvider
    @Environment(\.scenePhase) private var scenePhase
    @Environment(DisplayMetrics.self) private var displayMetrics
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \CaughtDog.caughtAt, order: .reverse) private var catches: [CaughtDog]

    @Namespace private var morphNamespace
    @State private var surfaceState: SurfaceState = .idle
    /// Dogs whose cards are on screen, and one background palette per photo
    /// they're showing — the background steps through them (LivingBackground).
    @State private var visibleDogIDs: Set<UUID> = []
    @State private var packPalettes: [BackgroundPalette] = []
    @State private var playbackGate = PackPlaybackGate()
    /// The whole display, safe areas included — cards scroll under those too.
    @State private var screenSize: CGSize = .zero
    /// The finished burst waiting to be placed on the Gotcha screen
    /// (decision #45) — nothing's saved until the user says who it is.
    @State private var catchDraft: CatchDraft?
    @State private var toastMessage: String?
    /// Pack itself is showing, not a screen pushed on top of it.
    @State private var isOnScreen = false
    @State private var asksToShareForTraining = false
    /// Gates the live camera feed so it appears only AFTER the pill has finished
    /// growing into the panel — the morph reads as "grow the button, then switch
    /// to the viewfinder." Also keeps all camera-session work out of the morph
    /// animation (nothing heavy mounts until the growth is done).
    @State private var showCameraFeed = false
    /// Scroll-driven: the "Catch a doggo" pill collapses to a circle (matching
    /// the paw button) when scrolling down, expands back to a pill scrolling up.
    @State private var catchCollapsed = false
    /// Captured at the top on first layout; the collapse is measured as
    /// distance from here, so it doesn't depend on the device's safe-area
    /// baseline or on which sign the offset happens to move in.
    @State private var scrollBaseline: CGFloat?
    /// The previous scrolled-distance, so we can tell scroll direction and
    /// expand the instant the user scrolls back up (not only at the top).
    @State private var lastScrolled: CGFloat = 0

    // MARK: Adaptive layout (see DesignSystem/AdaptiveLayout.swift)
    //
    // Everything that used to be derived from `UIScreen.main` is measured from
    // the container instead. On a two-display device "the main screen" is
    // ambiguous — and on the Duo's inner display it was resolving to the OUTER
    // display's width, which left the catch pill stranded a few hundred points
    // from the paw button it's supposed to sit beside.

    /// The size this screen actually got.
    @State private var containerSize: CGSize = .zero
    /// How much room the system's vertical bar takes on the trailing edge, so
    /// the action bar can reach out under it to the screen's true edge.
    @State private var trailingInset: CGFloat = 0
    /// The fold, when the device has one and it's currently active.
    @State private var fold: DoggoFold = .none

    /// Width available to the scrolling content, inside its horizontal padding.
    /// Derived from `containerSize`, which comes from a GeometryReader whose
    /// size nothing inside this screen can influence (see `body`).
    private var contentWidth: CGFloat { max(containerSize.width - 2 * DoggoSpacing.lg, 0) }

    /// Even column count, chosen from the width the grid actually has.
    private var gridColumns: [GridItem] {
        Array(
            repeating: GridItem(.flexible(), spacing: DoggoSpacing.md),
            count: DoggoAdaptive.gridColumns(forContentWidth: contentWidth)
        )
    }

    /// How wide the bottom bar — and the camera panel that morphs out of it —
    /// is allowed to grow.
    ///
    /// Capped, and kept on the leading side, so the app's primary control never
    /// reaches the centre of the inner display where the fold lands. At phone
    /// width the cap never binds, so this is a no-op on a regular iPhone.
    /// The bar's width, COMPUTED rather than measured.
    ///
    /// Measuring it was a feedback loop: the pill's explicit width is derived
    /// from the bar, and the bar was sized by its content, so the two chased
    /// each other and pinned the layout engine at 100% CPU. The cap and the
    /// padding fully determine this, so there's nothing to measure.
    private var actionBarWidth: CGFloat { actionBarMaxWidth }

    private var actionBarMaxWidth: CGFloat {
        let trailingRegion = fold.trailingRegionWidth(inTotalWidth: actionBarAvailableWidth)
        let usable = max(trailingRegion - DoggoSpacing.lg - actionBarTrailingInset, 0)
        guard usable > 0 else { return DoggoAdaptive.actionBarMaxWidth }
        return min(DoggoAdaptive.actionBarMaxWidth, usable)
    }

    /// Whether the system has moved its bars to the trailing edge.
    ///
    /// Read straight off the inset we already measure, by the same rule (and
    /// threshold) `DoggoBarEdge` uses: a notch or Dynamic Island never produces
    /// a horizontal inset this large, so anything bigger is a vertical bar.
    /// Cheaper than a second geometry probe for the one fact this screen needs.
    private var barsAreVertical: Bool { trailingInset > 24 }

    /// The full width the action bar may draw into — the display itself, not
    /// the safe area inside it.
    ///
    /// iPhone Duo's vertical bar sits at the trailing edge, ABOVE this row
    /// rather than beside it, so stopping the button at the safe-area line
    /// left a wide empty strip down the right of the screen. The button runs
    /// out under the bar to the screen's true edge instead.
    private var actionBarAvailableWidth: CGFloat {
        let base = containerSize.width > 0 ? containerSize.width : DoggoAdaptive.actionBarMaxWidth
        return base + (barsAreVertical ? trailingInset : 0)
    }

    /// Slides the row out across the strip the system's vertical bar occupies,
    /// so the button reaches the screen's true trailing edge.
    ///
    /// An OFFSET, not `.ignoresSafeArea(.trailing)`. Ignoring the inset
    /// genuinely resizes the layer, which made it the widest thing in the
    /// screen's ZStack — the stack grew to fit it, the fixed frame outside
    /// centred that oversized stack, and every other layer shifted left by
    /// half the difference (the greeting and the cards ran off the leading
    /// edge). An offset moves what is DRAWN and never changes what was laid
    /// out, so nothing else can be dragged around by it.
    ///
    /// The bottom edge stays a genuine `ignoresSafeArea`: that layer is only
    /// a row tall, so growing it can't make it the tallest child.
    private var actionBarTrailingOffset: CGFloat {
        barsAreVertical ? trailingInset : 0
    }

    /// The width the action-bar LAYER reports, between its two margins.
    ///
    /// A fixed frame, not `maxWidth: .infinity`. The button inside carries an
    /// explicit width (it has to, for the pill↔circle collapse to interpolate)
    /// and that width now deliberately exceeds the safe area — and a FLEXIBLE
    /// frame given an inflexible child reports the CHILD's width, not the
    /// proposal. That made this layer the widest thing in the screen's ZStack,
    /// grew the stack, and shifted the greeting and the cards off the leading
    /// edge. A fixed frame reports exactly what it's told and simply lets the
    /// button overhang, which is the whole point.
    private var actionBarLayerWidth: CGFloat {
        max(containerSize.width - DoggoSpacing.lg - actionBarTrailingInset, 0)
    }

    /// The trailing margin, from the true screen edge.
    ///
    /// Wider where the system's vertical bar is, because that's what centres
    /// the collapsed circle in the BAR'S own column: it ends up in the
    /// bottom-right corner in line with the Map and Care buttons above it,
    /// reading as the bottom of that group rather than as a stray control
    /// floating next to it. On a conventional iPhone there is no such column,
    /// so it matches the leading margin and the pill is evenly inset.
    private var actionBarTrailingInset: CGFloat {
        barsAreVertical ? DoggoSpacing.xl : DoggoSpacing.lg
    }

    /// The bottom margin, from the true screen edge. Matches the trailing one,
    /// so the collapsed circle sits in a square corner: on iPhone Duo that
    /// puts it the same distance below the bar as it is inside it, in line
    /// with the system's own bottom-of-the-bar control; on a conventional
    /// iPhone it's the same 16 as the leading and trailing edges, which is
    /// what makes the expanded button evenly inset on all three sides.
    private var actionBarBottomInset: CGFloat { actionBarTrailingInset }

    /// The camera panel's clip shape: a smooth (continuous) rounded rect at
    /// the device-concentric radius — the display's own corner less the
    /// panel's inset, read once from `DisplayMetrics`.
    ///
    /// Deliberately a FIXED radius, not `ConcentricRectangle`: that shape
    /// re-resolves its corners against the container on every layout pass,
    /// and during the morph that's every frame — with the radius itself
    /// shifting as the growing panel nears the screen edges. That's what made
    /// the morph hitch just as it "took the shape" of the viewfinder. A
    /// constant has nothing to resolve or settle. The pill wears the same
    /// shape; a radius over half its height is clamped to half, so it still
    /// renders as a capsule (and a circle when collapsed), and the clamp lifts
    /// smoothly as it grows.
    private var panelShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: panelCornerRadius, style: .continuous)
    }

    /// The display's own corner minus the panel's inset — a uniform gap to the
    /// screen edge. Read fresh from `DisplayMetrics`, which now re-resolves on
    /// every display change (a value cached at launch is wrong on the Duo's
    /// other display after a fold). Falls back to 32.
    private var panelCornerRadius: CGFloat {
        DoggoAdaptive.viewfinderCornerRadius(displayCorner: displayMetrics.displayCornerRadius)
    }

    /// The viewfinder's size — always 9:16, always inset from every edge.
    /// `containerSize` comes from a GeometryReader inside the safe area, so
    /// iPhone Duo's vertical bar is already excluded and the panel keeps clear
    /// of it without any pose-specific arithmetic.
    private var viewfinder: CGSize {
        DoggoAdaptive.viewfinderSize(in: containerSize, inset: DoggoSpacing.lg)
    }

    private var hasWards: Bool { catches.contains { $0.isWard } }
    private var activeWards: [CaughtDog] { catches.filter(\.isActiveWard) }
    private var dosesDueTodayCount: Int { TodaysCare.dueTodayCount(for: catches) }

    private let mechanic = PackCollectorMechanic()

    // Matches the reference morph: a fairly stiff, grounded spring — not the
    // softer springs used for ordinary UI feedback elsewhere in the app.
    // Ease-out curves shared with DogGalleryView's camera — see DoggoMotion.
    private let morphAnimation: Animation = DoggoMotion.morph
    private let morphOpenAnimation: Animation = DoggoMotion.cameraOpen
    private let morphCloseAnimation: Animation = DoggoMotion.cameraClose
    // The pill↔circle collapse — a springy little bounce, its own animation
    // so it never entangles with the camera morph's transaction. The low
    // damping is what gives the settle its overshoot/bounce.
    private let collapseAnimation: Animation = .spring(response: 0.42, dampingFraction: 0.7, blendDuration: 0)

    /// Retained as the action bar's height (it was sized to match the paw
    /// button that used to sit beside the pill).
    private let pawButtonSize: CGFloat = 58
    /// Both circular buttons shrink a touch once collapsed, back to full size
    /// when expanded.
    private let collapsedButtonSize: CGFloat = 46
    /// The pill's expanded width — screen minus the bar's horizontal padding,
    /// the paw button, and the gap between them. Explicit (not a greedy fill)
    /// so the collapse interpolates smoothly in both directions.
    /// Care moved into the navigation bar, so the pill owns the whole action
    /// bar now. Still explicit rather than greedy, so the pill↔circle collapse
    /// interpolates smoothly in both directions.
    private var fullCatchWidth: CGFloat {
        max(actionBarWidth, collapsedButtonSize)
    }

    var body: some View {
        NavigationStack {
            // A GeometryReader, NOT an `.onGeometryChange` on the ZStack.
            //
            // Sizing anything inside the stack from a measurement OF the stack
            // is a feedback loop: the catch pill needs an explicit width (so
            // the pill↔circle collapse interpolates), that width demands space,
            // the stack grows to fit it, the measurement grows, the pill grows
            // again — and the content ends up hundreds of points wider than the
            // display, spilling off both edges. A GeometryReader's own size is
            // fixed by its PARENT, so nothing inside can inflate it. That's
            // what makes it a safe source of truth.
            GeometryReader { geo in
            ZStack(alignment: .bottom) {
                LivingBackground(cycling: packPalettes, isPaused: surfaceState != .idle)
                    .task(id: packPaletteKey) {
                        // Debounced so a fling doesn't recompute per card.
                        try? await Task.sleep(for: .milliseconds(250))
                        guard !Task.isCancelled else { return }
                        let photos = packPalettePhotos
                        packPalettes = photos.isEmpty ? [] : await DogPalette.palettesPerPhoto(photos)
                    }

                ScrollView {
                    VStack(alignment: .leading, spacing: DoggoSpacing.xl) {
                        header
                            .padding(.horizontal, DoggoSpacing.lg)
                        if catches.isEmpty {
                            EmptyStateView()
                                .padding(.top, DoggoSpacing.xxl)
                                .padding(.horizontal, DoggoSpacing.lg)
                                .doggoReadableWidth()
                        } else {
                            if hasWards {
                                wardsSection
                            }
                            allCatchesSection
                                .padding(.horizontal, DoggoSpacing.lg)
                        }
                    }
                    // Starts the greeting beside the Map and Care buttons, not
                    // under them: the system begins the list below its bar,
                    // whose left side is empty here. Where the buttons sit on
                    // the side (iPhone Duo) there's no such row to reclaim.
                    // Negative padding on the CONTENT; the ScrollView and its
                    // insets are left alone (Rule 11).
                    .padding(.top, geo.safeAreaInsets.trailing > 24
                             ? DoggoSpacing.lg : -Self.headerRise)
                    .padding(.bottom, DoggoSpacing.lg + 110)
                    .onGeometryChange(for: CGFloat.self) { proxy in
                        proxy.frame(in: .named("packScroll")).minY
                    } action: { newValue in
                        updateCatchCollapse(offset: newValue)
                        playbackGate.moved(to: newValue)
                    }
                    .blur(radius: surfaceState == .camera ? 6 : 0)
                }
                .coordinateSpace(.named("packScroll"))
                // Belt-and-braces against a phantom top inset: with the nav bar
                // hidden, the scroll content should start right under the status
                // bar, not below a reserved (invisible) bar's height.
                .contentMargins(.top, 0, for: .scrollContent)
                .onScrollPhaseChange { _, phase in
                    if phase == .idle { playbackGate.settle() }
                }
                // Nothing here may change with `surfaceState`. If a modifier on
                // the ScrollView itself (blur, allowsHitTesting) switches while
                // the user is pulling the list, SwiftUI adds the top safe area
                // to it AGAIN, and that gap above the greeting never goes away.
                // So the blur is on the content, and the scrim below blocks
                // touches.

                // Blur alone is purely visual — without this, taps in the
                // dimmed margin around the panel fall straight through to
                // the (blurred but still interactive) cards underneath.
                // This invisible scrim catches those taps and dismisses the
                // camera. It stays up behind the celebration too, where it only
                // keeps touches off the list.
                if surfaceState != .idle {
                    Color.clear
                        .contentShape(Rectangle())
                        .ignoresSafeArea()
                        .onTapGesture {
                            if surfaceState == .camera { closeCamera() }
                        }
                }

                // Stable anchor for the idle pill — wrapping the conditional
                // in its own ZStack (rather than conditionally rendering
                // `catchButton` directly in this outer ZStack) keeps SwiftUI
                // from sliding it in from a screen edge when it reappears.
                ZStack {
                    if surfaceState == .idle {
                        GlassEffectContainer {
                            // Everything is pinned TRAILING, so the button
                            // collapses into a circle in the bottom-right
                            // corner rather than shrinking away to the left.
                            // The doses chip slides in beside it, on its
                            // leading side (matchedGeometryEffect animates it
                            // down from its floating spot above).
                            HStack(spacing: DoggoSpacing.md) {
                                Spacer(minLength: 0)
                                if catchCollapsed, dosesDueTodayCount > 0 {
                                    todaysCareChip(collapsed: true)
                                        .matchedGeometryEffect(id: "dosesChip", in: morphNamespace)
                                }
                                catchButton(collapsed: catchCollapsed)
                            }
                        }
                    }
                }
                // Capped to its compact-display width and pinned trailing. At
                // phone width the cap can't bind, so the button simply spans
                // the screen with the same 16pt margin on all three sides.
                // Open iPhone Duo and it stays that size and that distance
                // from the trailing edge — it moves to the right half of the
                // display rather than stretching across it, which also keeps
                // it clear of the fold.
                .frame(maxWidth: actionBarMaxWidth, alignment: .trailing)
                .frame(width: actionBarLayerWidth, alignment: .trailing)
                .padding(.leading, DoggoSpacing.lg)
                .padding(.trailing, actionBarTrailingInset)
                // The outer ZStack is inset by the safe area, so a plain
                // .padding(.bottom, lg) here stacks on top of that inset (~34pt)
                // and the gap below the buttons ends up much larger than the
                // matching gap on the leading/trailing. Reach past it and pad
                // from the true screen edge so all three match.
                .padding(.bottom, actionBarBottomInset)
                .ignoresSafeArea(.container, edges: .bottom)
                .offset(x: actionBarTrailingOffset)

                // The "N doses due today" chip's *expanded* home — floating just
                // above the pill. When the pill collapses it hands off (via the
                // shared matchedGeometryEffect id) to the copy beside the circle.
                ZStack {
                    if surfaceState == .idle, dosesDueTodayCount > 0, !catchCollapsed {
                        HStack {
                            todaysCareChip(collapsed: false)
                                .matchedGeometryEffect(id: "dosesChip", in: morphNamespace)
                            Spacer(minLength: 0)
                        }
                    }
                }
                // Same capped, trailing-pinned region as the bar, so the chip
                // sits above the button's leading edge instead of drifting off
                // to the far side of a wide display.
                .frame(maxWidth: actionBarMaxWidth, alignment: .trailing)
                .frame(width: actionBarLayerWidth, alignment: .trailing)
                .padding(.leading, DoggoSpacing.lg)
                .padding(.trailing, actionBarTrailingInset)
                // Share the button bar's coordinate frame (true screen edge, not
                // the safe-area line) so the chip stays the same ~8pt above the
                // pill now that the pill sits lower.
                .padding(.bottom, 90)
                .ignoresSafeArea(.container, edges: .bottom)
                .offset(x: actionBarTrailingOffset)


                // Stable anchor for the active camera panel. Shares the pill's
                // coordinate frame (true screen edge) so the panel's bottom lines
                // up with the pill it morphs out of, not ~34pt higher.
                ZStack {
                    if surfaceState == .camera {
                        cameraPanel
                            .frame(width: viewfinder.width, height: viewfinder.height)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                            .padding(.horizontal, DoggoSpacing.lg)
                            .padding(.bottom, actionBarBottomInset)
                    }
                }
                // Bottom only, unlike the button above it. The button is a
                // single row that can pass safely UNDER the vertical bar, but
                // the viewfinder is tall enough to reach the Map and Care
                // buttons in it — so it stays inside the safe area and sits
                // beside the bar rather than behind it.
                .ignoresSafeArea(.container, edges: .bottom)

                // Stable anchor for the post-catch celebration — the
                // viewfinder continues the same morph chain straight into
                // the card shown here, rather than cutting to a modal.
                ZStack {
                    if surfaceState == .celebration, let catchDraft {
                        CatchCelebrationView(
                            draft: catchDraft,
                            catches: catches,
                            morphNamespace: morphNamespace,
                            onFinish: finishCatch
                        )
                        // Not ignoring the safe area: only its background
                        // bleeds; the content stays clear of the nav bar and,
                        // on iPhone Duo, the system's vertical bar.
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            // Adapt to the space we actually have — not to a device, an
            // orientation, or a fold pose (Apple's core guidance for Duo).
            .onDisappear { isOnScreen = false }
            .onAppear {
                isOnScreen = true
                containerSize = geo.size
                screenSize = fullSize(of: geo)
                trailingInset = geo.safeAreaInsets.trailing
            }
            .onChange(of: geo.size) { _, newValue in
                containerSize = newValue
                screenSize = fullSize(of: geo)
                trailingInset = geo.safeAreaInsets.trailing
            }
            .onFoldChange { fold = $0 }
            }
            .navigationBarTitleDisplayMode(.inline)
            // Map and Care are REAL toolbar items, not floating custom views.
            //
            // That's the whole reason they land in iPhone Duo's vertical bar:
            // the system only places controls there if they belong to a
            // navigation container's bar ("controls on the side include both
            // system and app elements" — HIG). Custom views floating in the
            // content area, however carefully positioned, sit BESIDE that bar
            // rather than in it.
            //
            // Two gotchas this cost real time to find:
            //  * `.toolbar(.hidden, for: .navigationBar)` suppresses toolbar
            //    items entirely — they render nowhere. The bar has to be
            //    visible. It costs nothing here: with no title and .inline,
            //    it's an empty transparent bar and the scrolling "Your Pack"
            //    header doesn't move.
            //  * `.axisBehavior(.verticalPreferred)` is iOS 27.1-only, so it
            //    would need an availability guard. It isn't needed: a
            //    symbol-only item goes vertical on its own.
            //
            // `.topBarTrailing` rather than `.bottomBar`: bottom-bar items
            // render as a floating capsule ON TOP of the "Catch a doggo" pill
            // on a regular iPhone. Top-trailing is clean on both, and puts
            // these two where the HIG wants navigation — the top of the
            // vertical axis.
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if surfaceState == .celebration {
                    // The Gotcha screen's own way out — nothing's saved yet,
                    // so this throws the burst away. A real toolbar item, so
                    // on iPhone Duo it moves into the system's vertical bar
                    // like every other bar control (decision #46). Map and
                    // Care step aside while it's up.
                    ToolbarItem(placement: .topBarLeading) {
                        Button { finishCatch(.discarded) } label: {
                            Label("Discard photos", systemImage: "xmark")
                                .labelStyle(.iconOnly)
                        }
                        .tint(DoggoColor.ink)
                    }
                } else {
                    ToolbarItem(placement: .topBarTrailing) {
                        NavigationLink(value: MapDestination()) {
                            Label("Map", systemImage: "mappin")
                        }
                        .tint(DoggoColor.marigold)
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        NavigationLink(value: CareDestination()) {
                            Label("Care", systemImage: "pawprint.fill")
                        }
                        .tint(DoggoColor.marigold)
                    }
                }
            }
            // Restore left-edge swipe-back on every pushed screen — all of
            // them hide the system back button, which otherwise kills the
            // gesture. Map opts out (see InteractiveSwipeBack.isSuppressed).
            .enableInteractiveSwipeBack()
            // "3 photos added to Pepper ✓" after a burst goes to an existing dog.
            .toast(message: $toastMessage)
            // The gallery replaces CardDetailView as a tapped dog's screen.
            // CardDetailView is retained in the codebase (its About panel and
            // the insight panel get repurposed from it later), just no longer
            // routed to.
            .navigationDestination(for: CaughtDog.self) { dog in
                DogGalleryView(dog: dog)
            }
            .navigationDestination(for: ProfileDestination.self) { _ in ProfileView() }
            .navigationDestination(for: CareDestination.self) { _ in CareView() }
            .navigationDestination(for: MapDestination.self) { _ in MapView() }
            .navigationDestination(for: PastWardsDestination.self) { _ in PastWardsView() }
            .navigationDestination(for: TodaysCareDestination.self) { _ in TodaysCareView() }
            .navigationDestination(for: WardsDestination.self) { _ in WardsScreen() }
        }
        .trackScreen("pack")
        .task(id: canAskToShareForTraining) {
            // Well clear of the Gotcha card settling back into its button.
            guard canAskToShareForTraining, (try? await Task.sleep(for: .seconds(1.5))) != nil,
                  await TrainingShare.shared.confirmShouldAsk(), !Task.isCancelled else { return }
            asksToShareForTraining = true
        }
        .sheet(isPresented: $asksToShareForTraining) { TrainingConsentSheet() }
        .task {
            // Order matters: lift legacy single photos into the gallery
            // first, so the repair pass below sees (and can shrink) the
            // DogPhoto rows it just created rather than only the legacy field.
            await GalleryMigration.run(dogs: catches, context: modelContext)
            await PhotoStoreRepair.run(dogs: catches, context: modelContext)
            await MedicationReminder.sweep(dogs: catches)
            await publishNeighborhoodPresence()
            // Last: it re-encodes videos, so it can take a while the first time.
            await LiveMovieRepair.run(dogs: catches, context: modelContext)
        }
        // With CloudKit sync (decision #18), schedules can now arrive on
        // this device from another one — a sweep only at launch would miss
        // them for the rest of a long-lived session. Re-running on every
        // return to foreground is the plan's own "cheap version" of
        // reconciliation; a real CloudKit-push-triggered wakeup is out of
        // scope for this pass.
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase == .active else { return }
            Task {
                await MedicationReminder.sweep(dogs: catches)
                await publishNeighborhoodPresence()
            }
        }
    }

    /// Once, after the first dog, and only while Pack is at rest: never over
    /// the camera, the Gotcha screen, another screen or the launch wall.
    private var canAskToShareForTraining: Bool {
        TrainingShare.shared.shouldAsk && !catches.isEmpty && surfaceState == .idle
            && isOnScreen && !isCovered && scenePhase == .active
    }

    /// Consent-gated, hash-debounced — cheap to fire from every lifecycle
    /// edge (launch, foregrounding, and each catch landing in the grid);
    /// NeighborhoodPublisher itself decides whether anything changed.
    private func publishNeighborhoodPresence() async {
        await NeighborhoodPublisher.publishIfNeeded(
            catches: catches,
            displayName: authProvider.currentUsername,
            accountID: authProvider.accountID
        )
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: DoggoSpacing.xs) {
                Text(mechanic.greeting(username: authProvider.currentUsername ?? "friend"))
                    .font(DoggoTextStyle.eyebrow)
                    .foregroundStyle(DoggoColor.inkMuted)
                    .lineLimit(1)
                Text(mechanic.homeTitle)
                    .font(DoggoTextStyle.displayLarge)
                    .foregroundStyle(DoggoColor.ink)
            }
            Spacer(minLength: 0)
        }
        // Clear of the Map and Care buttons it sits beside, so a long
        // username is cut short instead of running under them.
        .padding(.trailing, barsAreVertical ? 0 : Self.barButtonsWidth)
    }

    /// How far above the bar's lower edge the greeting starts.
    private static let headerRise: CGFloat = 50
    /// The Map and Care capsule plus a gap.
    private static let barButtonsWidth: CGFloat = 116

    // MARK: - Sections (Apple-Music-style Home)

    /// Plain section title (no "see all" affordance).
    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(DoggoTextStyle.headline)
            .foregroundStyle(DoggoColor.ink)
    }

    /// The hero section: active wards as large cards that scroll horizontally
    /// and bleed off the trailing edge (Apple Music "Top Picks"). Visible once
    /// any pledge has ever happened; if every ward is archived the carousel is
    /// replaced by a quiet link into the full wards screen.
    private var wardsSection: some View {
        VStack(alignment: .leading, spacing: DoggoSpacing.md) {
            NavigationLink(value: WardsDestination()) {
                HStack(spacing: DoggoSpacing.xs) {
                    Text("Guardian Wards")
                        .font(DoggoTextStyle.headline)
                        .foregroundStyle(DoggoColor.ink)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(DoggoColor.inkMuted)
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, DoggoSpacing.lg)

            if activeWards.isEmpty {
                NavigationLink(value: WardsDestination()) {
                    Text("No active wards \u{00B7} View past \u{2192}")
                        .font(DoggoTextStyle.bodySemibold)
                        .foregroundStyle(DoggoColor.marigold)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, DoggoSpacing.lg)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: DoggoSpacing.md) {
                        ForEach(activeWards) { dog in
                            NavigationLink(value: dog) { wardCard(dog) }
                                .buttonStyle(ScalePressButtonStyle())
                                .onScrollVisibilityChange(threshold: 0.4) { trackVisibility(dog, $0) }
                        }
                    }
                    .padding(.horizontal, DoggoSpacing.lg)
                }
                .scrollClipDisabled()
            }
        }
    }

    /// A larger take on the standard grid card, with the ward's status and
    /// (when owed) a doses-due nudge integrated onto the card itself — the
    /// sterilization badge balancing the GUARDIAN tag across the top, the
    /// doses chip riding in the glass footer beside the name.
    private func wardCard(_ dog: CaughtDog) -> some View {
        let dueToday = TodaysCare.dueTodayCount(for: [dog])
        return packCard { playbackState in
            DoggoCardView(
                image: PhotoDecoder.image(from: dog.coverImageData, size: .card, cacheKey: dog.coverCacheKey),
                name: dog.name,
                breedLabel: dog.breedLabel,
                serialNumber: dog.serialNumber,
                isCompact: true,
                placeholderSeed: dog.id.hashValue,
                showsGuardianTag: true,
                // The bigger ward cards warrant the crisper full-size movie
                // transcode; there are only ever a few on screen.
                slides: dog.gallerySlides(tier: .full),
                playbackState: playbackState
            )
        }
        .overlay(alignment: .topLeading) {
            StatusBadge.Compact(status: dog.sterilization)
                // Inset to clear the rounded (radius 36) card corner.
                .padding(DoggoSpacing.md)
        }
        .overlay(alignment: .bottomTrailing) {
            if dueToday > 0 {
                dosesDueChip(count: dueToday)
                    .padding(.horizontal, DoggoSpacing.lg)
                    .padding(.vertical, DoggoSpacing.lg)
            }
        }
        .frame(width: wardCardWidth)
    }

    /// Amber "N doses due" capsule — the one actionable nudge worth surfacing
    /// on the card face.
    private func dosesDueChip(count: Int) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "pills.fill")
                .font(.system(size: 11, weight: .semibold))
            Text(count == 1 ? "1 dose due" : "\(count) doses due")
                .font(DoggoTextStyle.caption)
                .contentTransition(.numericText(value: Double(count)))
                .animation(.snappy, value: count)
        }
        .foregroundStyle(DoggoColor.statusAttnAccent)
        .padding(.horizontal, DoggoSpacing.sm)
        .padding(.vertical, 4)
        .background(DoggoColor.statusAttnBg, in: Capsule())
    }

    /// The full collection: every catch (wards included) in the standard
    /// 2-column grid.
    private var allCatchesSection: some View {
        VStack(alignment: .leading, spacing: DoggoSpacing.md) {
            sectionHeader("All Catches")
            LazyVGrid(columns: gridColumns, spacing: DoggoSpacing.md) {
                ForEach(catches) { dog in
                    NavigationLink(value: dog) {
                        packCard { playbackState in
                            DoggoCardView(
                                image: PhotoDecoder.image(from: dog.coverImageData, size: .tile, cacheKey: dog.coverCacheKey),
                                name: dog.name,
                                breedLabel: dog.breedLabel,
                                serialNumber: dog.serialNumber,
                                isCompact: true,
                                placeholderSeed: dog.id.hashValue,
                                showsGuardianTag: dog.isActiveWard,
                                // Every live photo in this dog's gallery, cheap
                                // .tile transcodes, played in sequence on a loop.
                                slides: dog.gallerySlides(tier: .tile),
                                playbackState: playbackState
                            )
                        }
                    }
                    .buttonStyle(.plain)
                    .onScrollVisibilityChange(threshold: 0.4) { trackVisibility(dog, $0) }
                }
            }
        }
    }

    private func packCard<Card: View>(@ViewBuilder _ card: @escaping (GalleryPlaybackState) -> Card) -> some View {
        PackCardSlot(gate: playbackGate, screenSize: screenSize, isCovered: surfaceState != .idle, card: card)
    }

    private func fullSize(of geo: GeometryProxy) -> CGSize {
        let insets = geo.safeAreaInsets
        return CGSize(width: geo.size.width + insets.leading + insets.trailing,
                      height: geo.size.height + insets.top + insets.bottom)
    }

    // MARK: - Background colours from the cards on screen

    private func trackVisibility(_ dog: CaughtDog, _ visible: Bool) {
        if visible { visibleDogIDs.insert(dog.id) } else { visibleDogIDs.remove(dog.id) }
    }

    /// The photos the on-screen cards are cycling through (first two of each
    /// visible dog's gallery), in pack order, capped at 12.
    private var packPalettePhotos: [DogPhoto] {
        Array(catches.filter { visibleDogIDs.contains($0.id) }
            .flatMap { $0.sortedPhotos.prefix(2) }
            .prefix(12))
    }
    private var packPaletteKey: String {
        packPalettePhotos.map(\.id.uuidString).joined(separator: "|")
    }

    /// One card + a peek of the next, so the carousel reads as scrollable.
    /// Measured from the container, and capped so a single ward card doesn't
    /// become absurdly large on the inner display.
    private var wardCardWidth: CGFloat {
        let base = contentWidth > 0 ? contentWidth : DoggoAdaptive.actionBarMaxWidth
        return min(base * 0.72, 360)
    }

    // MARK: - The morphing surface (peer-layer pattern)
    //
    // Each state below is its own "box": a simple-shape background layer
    // carrying the shared `matchedGeometryEffect` id, plus a content layer
    // that just crossfades in/out via opacity. Geometry (position/size)
    // interpolation between the two fixed-size boxes is handled entirely by
    // matchedGeometryEffect — no manually-tracked corner-radius state needed.
    // Critically, the live camera preview never carries the geometry effect
    // itself (that made the morph look broken); it's pure crossfade content
    // sitting on top of a plain black rounded rect that does the growing.
    // The chain extends one step further on capture: the camera panel's
    // background hands the "catchSurface" id off to the Gotcha! card itself
    // (see CatchCelebrationView), so pill → viewfinder → card is one
    // continuous morph rather than a hard cut to a modal.

    /// The hero "Catch a doggo" control, bottom-leading, and the source of the
    /// camera morph. `collapsed` swaps it between the full-width labelled bar
    /// and an icon-only square.
    ///
    /// It wears `panelShape` — the SAME device-concentric shape as the
    /// viewfinder it grows into — so the morph only ever interpolates a frame,
    /// never a shape. A corner radius wider than half the side is clamped to
    /// half, so the collapsed square still renders as a circle for free.
    private func catchButton(collapsed: Bool) -> some View {
        Button(action: openCamera) {
            DoggoColor.marigold.opacity(0.85)
                .clipShape(panelShape)
                .overlay {
                    Group {
                        if collapsed {
                            Image(systemName: "camera.fill")
                        } else {
                            HStack(spacing: DoggoSpacing.sm) {
                                Image(systemName: "camera.fill")
                                Text("Catch a doggo")
                            }
                        }
                    }
                    .font(DoggoTextStyle.bodySemibold)
                    .foregroundStyle(DoggoColor.cream)
                    .transition(.opacity)
                }
                .glassEffect(.clear.tint(DoggoColor.marigold).interactive(), in: panelShape)
                .glassEffectTransition(.identity)
                .matchedGeometryEffect(id: "catchSurface", in: morphNamespace)
                .frame(width: collapsed ? collapsedButtonSize : fullCatchWidth,
                       height: collapsed ? collapsedButtonSize : pawButtonSize)
        }
        .buttonStyle(ScalePressButtonStyle())
    }

    /// Collapse while scrolling down, expand the instant you scroll back up —
    /// and always the pill near the top. Direction is read from the change in
    /// distance-from-the-top-baseline (not the raw offset), so it's immune to
    /// which sign the scroll coordinate uses; the ±4 threshold ignores jitter.
    private func updateCatchCollapse(offset: CGFloat) {
        let baseline = scrollBaseline ?? offset
        if scrollBaseline == nil { scrollBaseline = offset }
        // Signed distance scrolled INTO the content (offset goes negative as you
        // scroll down here). Using a signed value — not abs() — means an
        // overscroll PAST the top (pull-to-refresh rubber-band) reads as a
        // negative "into content", i.e. < 40, so it stays expanded instead of
        // toggling as the abs() distance grew and then sprang back.
        let intoContent = baseline - offset
        let delta = intoContent - lastScrolled
        lastScrolled = intoContent

        if intoContent < 40 {
            setCatchCollapsed(false) // near the top / overscrolling: always full pill
        } else if delta < -4 {
            setCatchCollapsed(false) // moving back toward the top → scrolling up
        } else if delta > 4 {
            setCatchCollapsed(true)  // moving away from the top → scrolling down
        }
    }

    private func setCatchCollapsed(_ value: Bool) {
        guard catchCollapsed != value else { return }
        withAnimation(collapseAnimation) { catchCollapsed = value }
    }

    /// `collapsed` shrinks the "N doses due today" pill into a
    /// `collapsedButtonSize` circle (just the pills glyph), to sit beside the
    /// collapsed catch/paw circles; the shared matchedGeometryEffect id morphs
    /// it between the two forms.
    private func todaysCareChip(collapsed: Bool) -> some View {
        NavigationLink(value: TodaysCareDestination()) {
            Group {
                if collapsed {
                    Image(systemName: "pills.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(DoggoColor.logMedFg)
                        .frame(width: collapsedButtonSize, height: collapsedButtonSize)
                        .background(DoggoColor.cardWhite, in: Circle())
                        .overlay(Circle().stroke(DoggoColor.statusAttnBorder, lineWidth: 1.5))
                } else {
                    HStack(spacing: DoggoSpacing.sm) {
                        Image(systemName: "pills.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(DoggoColor.logMedFg)
                            .frame(width: 24, height: 24)
                            .background(DoggoColor.logMedBg, in: RoundedRectangle(cornerRadius: 8))
                        Text(dosesDueTodayCount == 1 ? "1 dose due today" : "\(dosesDueTodayCount) doses due today")
                            .font(DoggoTextStyle.bodySemibold)
                            .contentTransition(.numericText(value: Double(dosesDueTodayCount)))
                            .animation(.snappy, value: dosesDueTodayCount)
                            .foregroundStyle(DoggoColor.ink)
                        Image(systemName: "arrow.right")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(DoggoColor.marigold)
                    }
                    .padding(.horizontal, DoggoSpacing.md)
                    .padding(.vertical, DoggoSpacing.sm)
                    .background(DoggoColor.cardWhite, in: Capsule())
                    .overlay(Capsule().stroke(DoggoColor.statusAttnBorder, lineWidth: 1.5))
                }
            }
            .shadow(color: .black.opacity(0.08), radius: 8, y: 3)
        }
        .buttonStyle(.plain)
    }

    private var cameraPanel: some View {
        ZStack {
            // The shadow rides this plain shape, not the whole panel — on the
            // ZStack it re-rasterized the live feed's layer every frame.
            panelShape
                .fill(Color.black)
                .shadow(color: .black.opacity(0.25), radius: 24, y: 8)
                .matchedGeometryEffect(id: "catchSurface", in: morphNamespace)

            // Mounted only once the growth is finished (showCameraFeed) — the
            // black rounded rect grows first, then the live viewfinder fades in
            // on top of it. Delaying the mount also keeps the AVCaptureSession
            // startup entirely out of the morph animation.
            if showCameraFeed {
                // An overlay on a flexible Color.clear is proposed exactly the
                // panel's size and can never grow it. As a plain ZStack child
                // the camera's content (bracket + safety tip + bars) could ask
                // for more height than the 4:3 panel on a narrower phone, grow
                // the stack past its frame, and eat the bottom margin.
                Color.clear
                    .overlay {
                        CameraView(
                            onClose: closeCamera,
                            onCaught: handleCaught,
                            // The stack's thumbnails fly into the Gotcha deck
                            // on the same namespace as the rest of the morph.
                            shotNamespace: morphNamespace
                        )
                    }
                    .clipShape(panelShape)
                    .transition(.opacity)
            }
        }
    }

    private func openCamera() {
        EventTracker.track("camera_opened", ["source": "pack"])
        withAnimation(morphOpenAnimation) { surfaceState = .camera }
        // Mount the live feed only once the growth is visually complete, so
        // the camera view's setup never costs a frame mid-morph.
        DispatchQueue.main.asyncAfter(deadline: .now() + DoggoMotion.cameraOpenDuration * DoggoMotion.feedRevealFraction) {
            guard surfaceState == .camera else { return }
            withAnimation(DoggoMotion.feedReveal) { showCameraFeed = true }
        }
    }

    private func closeCamera() {
        EventTracker.track("camera_closed", ["source": "pack"])
        showCameraFeed = false
        withAnimation(morphCloseAnimation) { surfaceState = .idle }
    }

    private func handleCaught(_ draft: CatchDraft) {
        EventTracker.track("burst_finished", ["shots": .int(draft.shots.count),
                                              "breed_guess": .optional(draft.breed?.breedName),
                                              "breed_confidence": .optional(draft.breed?.confidence)])
        catchDraft = draft
        // The feed stays mounted into the transition: its shot-stack
        // thumbnails are the geometry the Gotcha deck's cards fly out of
        // (decision #43). Hiding it first, outside the animation, removed
        // them un-animated — the photos blinked out and the empty black
        // panel sat there until the celebration appeared. The panel leaves
        // with `surfaceState` anyway; reset the flag once it has.
        withAnimation(morphAnimation) {
            surfaceState = .celebration
        } completion: {
            showCameraFeed = false
        }
    }

    private func finishCatch(_ outcome: CatchCelebrationView.Outcome) {
        switch outcome {
        case .addedNew:
            returnToIdle()
        case .addedTo(let dog, let count):
            returnToIdle()
            toastMessage = count == 1 ? "Added to \(dog.name) \u{2713}" : "\(count) photos added to \(dog.name) \u{2713}"
        case .discarded:
            EventTracker.track("catch_discarded", ["shots": .int(catchDraft?.shots.count ?? 0)])
            catchDraft?.discard()
            withAnimation(morphAnimation) { surfaceState = .idle }
        }
    }

    private func returnToIdle() {
        withAnimation(morphAnimation) { surfaceState = .idle }
        // A fresh catch may have changed this device's locality aggregates.
        Task { await publishNeighborhoodPresence() }
    }
}

struct ProfileDestination: Hashable {}
struct CareDestination: Hashable {}
struct MapDestination: Hashable {}
struct PastWardsDestination: Hashable {}
struct TodaysCareDestination: Hashable {}
struct WardsDestination: Hashable {}

#Preview {
    CollectionView()
        .environment(AccountAuthProvider(local: UsernameAuthProvider(modelContext: try! ModelContainer(for: UserProfile.self, CaughtDog.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)).mainContext)))
        .modelContainer(for: [UserProfile.self, CaughtDog.self], inMemory: true)
}

/// Read by each card slot rather than by the Pack screen, so starting or
/// ending a fling doesn't re-render the whole screen.
@Observable
private final class PackPlaybackGate {
    /// The list is moving too fast to watch the cards, so they hold still.
    private(set) var isFlinging = false

    @ObservationIgnored private var last: (offset: CGFloat, time: TimeInterval)?

    /// Speed comes from the list's own movement: the velocity that
    /// `onScrollPhaseChange` offers was sometimes 0 on a hard flick.
    func moved(to offset: CGFloat) {
        let now = ProcessInfo.processInfo.systemUptime
        guard let last else { self.last = (offset, now); return }
        let elapsed = now - last.time
        guard elapsed > 0.03 else { return }   // several frames, to smooth it
        self.last = (offset, now)
        guard elapsed < 0.3 else { return }    // first move after a rest
        let speed = abs(offset - last.offset) / elapsed   // points per second
        // Two thresholds, so hovering around one doesn't flicker.
        if speed > 1500, !isFlinging { isFlinging = true }
        if speed < 600, isFlinging { isFlinging = false }
    }

    func settle() {
        last = nil
        if isFlinging { isFlinging = false }
    }
}

/// Tells one Pack card whether to play. It watches its own frame against the
/// display because `onScrollVisibilityChange` only sees the nearest scroll
/// view: a ward stays "visible" in its carousel after the whole carousel has
/// scrolled away.
private struct PackCardSlot<Card: View>: View {
    let gate: PackPlaybackGate
    let screenSize: CGSize
    let isCovered: Bool
    @ViewBuilder let card: (GalleryPlaybackState) -> Card

    @State private var isOnScreen = false

    var body: some View {
        card(!isOnScreen ? .offscreen : isCovered || gate.isFlinging ? .paused : .playing)
            .onGeometryChange(for: Bool.self) { [screenSize] proxy in
                let frame = proxy.frame(in: .global)
                let seen = frame.intersection(CGRect(origin: .zero, size: screenSize))
                // A sliver isn't worth a video decoder.
                return !seen.isNull && seen.width * seen.height > frame.width * frame.height * 0.1
            } action: { isOnScreen = $0 }
    }
}

//
//  CatchCelebrationView.swift
//  DoggoCollector
//
//  "Gotcha!" — where a finished burst gets placed (decision #45). Nothing is
//  saved yet when this appears: the user flicks through the photos, then
//  says who this is — a new doggo (pre-named, rename optional) or one
//  already in the pack, ranked likeliest-first. Only then is the draft
//  committed. The ✕ throws the burst away.
//
//  Lives as a peer state inside CollectionView's own ZStack (not a
//  `.fullScreenCover`) so it shares `morphNamespace` with the camera
//  (decision #43): the viewfinder panel grows into this screen's background
//  ("catchSurface"), while every photo flies out of the camera's shot stack
//  into the deck ("shot-<id>").
//

import SwiftUI
import SwiftData

struct CatchCelebrationView: View {
    enum Outcome {
        case addedNew(CaughtDog)
        case addedTo(CaughtDog, photoCount: Int)
        case discarded
    }

    @Bindable var draft: CatchDraft
    /// The pack, for "is this someone you already have?".
    let catches: [CaughtDog]
    var morphNamespace: Namespace.ID
    var onFinish: (Outcome) -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(DisplayMetrics.self) private var displayMetrics

    /// nil = a new doggo; otherwise the existing dog these photos belong to.
    @State private var selectedDogID: UUID?
    @State private var palettes: [BackgroundPalette]
    @State private var showRename = false
    @State private var renameText = ""
    @State private var showEditBreed = false
    @State private var editBreedText = ""
    @State private var isCommitting = false
    @State private var fold: DoggoFold = .none

    init(draft: CatchDraft, catches: [CaughtDog], morphNamespace: Namespace.ID,
         onFinish: @escaping (Outcome) -> Void) {
        self.draft = draft
        self.catches = catches
        self.morphNamespace = morphNamespace
        self.onFinish = onFinish
        // Usually already cached by the camera's per-shot analysis, so the
        // screen opens straight in the burst's colours.
        let keys = draft.shots.reversed().map(\.id.uuidString)
        _palettes = State(initialValue: DogPalette.cachedPalettes(forKeys: keys) ?? [.sunny])
    }

    private static let selectAnimation = Animation.spring(response: 0.3, dampingFraction: 0.82)

    private var matches: [(dog: CaughtDog, score: Double)] { draft.rankedMatches(from: catches) }
    private var selectedDog: CaughtDog? { selectedDogID.flatMap { id in catches.first { $0.id == id } } }
    /// A top match of the same recognised breed gets a gentle "Looks like…?"
    /// nudge. Living nearby isn't enough: that puts it on nearly every street
    /// dog, and a wrong yes adds these photos to someone else.
    private var suggestedMatch: CaughtDog? {
        guard let top = matches.first, top.score >= 2, selectedDogID == nil,
              let breed = draft.breed?.breedName, breed != "mixed_or_uncertain",
              top.dog.classifiedBreedRaw == breed else { return nil }
        return top.dog
    }

    var body: some View {
        // A GeometryReader, so the layout choice (one column or two panes) is
        // made from the space the PARENT gives this screen — never from a
        // measurement of its own content (CLAUDE.md rule 1).
        GeometryReader { geo in
            let size = geo.size
            // iPhone Duo with the system's bars on the side (folded, or open
            // in landscape): "Who's this?" becomes the crown wheel in that
            // bar's column (decision #47). Same threshold as DoggoBarEdge —
            // a notch or island never produces a side inset this large.
            let lane = geo.safeAreaInsets.trailing
            let wheel = lane > 24
            Group {
                if Self.isWide(size) {
                    twoPane(size: size, wheel: wheel)
                } else {
                    // Short displays (the Duo's folded outer screen is 678pt)
                    // give the deck every point they can: smaller title,
                    // tighter spacing, no collar note.
                    singleColumn(compact: size.height < 720, wheel: wheel)
                }
            }
            .frame(width: size.width, height: size.height)
            .overlay(alignment: .topTrailing) {
                if wheel {
                    let insets = geo.safeAreaInsets
                    let fullHeight = size.height + insets.top + insets.bottom
                    // Below the system's clock / status / ✕ at the top of the
                    // bar, down to just above the bottom edge.
                    let top: CGFloat = 236
                    let height = max(fullHeight - top - 28, 180)
                    let width = min(lane - 16, 64)
                    PackWheel(dogs: matches.map(\.dog), selectedDogID: $selectedDogID)
                        .frame(width: width, height: height)
                        // An offset, not ignoresSafeArea: it draws the wheel
                        // out into the bar's lane without resizing this
                        // layer (CLAUDE.md rule 6).
                        .offset(x: (lane + width) / 2, y: top - insets.top)
                        .transition(.opacity)
                }
            }
        }
        // The camera panel grows into this: the living background, in the
        // burst's own colours, clipped to the display's corners so the grow
        // (and the shrink back into the pill) reads as one shape. Only the
        // background bleeds; the content stays inside the safe area — which
        // on iPhone Duo keeps it clear of the system's vertical bar.
        .trackScreen("gotcha")
        .background {
            LivingBackground(cycling: palettes)
                .clipShape(RoundedRectangle(cornerRadius: displayMetrics.displayCornerRadius ?? 0, style: .continuous))
                .ignoresSafeArea()
                .matchedGeometryEffect(id: "catchSurface", in: morphNamespace)
                .task(id: draft.id) {
                    var computed: [BackgroundPalette] = []
                    for shot in draft.shots.reversed() {
                        guard let jpeg = shot.jpeg else { continue }
                        computed.append(await DogPalette.palette(forImageData: jpeg, key: shot.id.uuidString))
                    }
                    if !computed.isEmpty { palettes = computed }
                }
        }
        .onFoldChange { fold = $0 }
        .alert("Name this doggo", isPresented: $showRename) {
            TextField("Name", text: $renameText)
                .autocorrectionDisabled()   // "Laddu" is not "Lady"
            Button("Save") {
                let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { draft.name = trimmed }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Edit breed", isPresented: $showEditBreed) {
            TextField("Breed", text: $editBreedText)
                .autocorrectionDisabled()
            Button("Save") {
                let trimmed = editBreedText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { draft.editBreed(trimmed) }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    // MARK: - Layouts
    //
    // The photos are the star, so the deck is never given a guessed height:
    // everything else takes exactly what it needs and the deck FILLS the rest
    // (it fits the largest 3:4 card into whatever frame it gets).

    /// Two panes once there's real width — the unfolded Duo on its side:
    /// photos on one half, "Who's this?" on the other.
    private static func isWide(_ size: CGSize) -> Bool {
        size.width >= DoggoAdaptive.wideWidth && size.width > size.height
    }

    private func singleColumn(compact: Bool, wheel: Bool) -> some View {
        VStack(spacing: compact ? DoggoSpacing.sm : DoggoSpacing.md) {
            header(compact: compact)
                .transition(.opacity)
            deck
                .padding(.horizontal, DoggoSpacing.lg)
            whoIsThis(compact: compact, wheel: wheel)
                .transition(.opacity)
            // Same width and inset as "Who's this?", so the text and the
            // button share one leading edge.
            addButton
                .padding(.horizontal, DoggoSpacing.lg)
                .frame(maxWidth: DoggoAdaptive.actionBarMaxWidth + 2 * DoggoSpacing.lg)
        }
        .padding(.top, DoggoSpacing.sm)
        .padding(.bottom, DoggoSpacing.md)
    }

    private func twoPane(size: CGSize, wheel: Bool) -> some View {
        // Split at the fold when the device reports one, so nothing sits on
        // the crease; otherwise down the middle.
        let leading = fold.isActive ? fold.leadingRegionWidth(inTotalWidth: size.width) : size.width / 2
        let crease = fold.divisionFrame.map { max($0.width, 0) } ?? 0
        return HStack(spacing: 0) {
            deck
                .padding(DoggoSpacing.lg)
                .frame(width: leading)
            Color.clear.frame(width: crease)
            VStack(spacing: DoggoSpacing.lg) {
                Spacer(minLength: 0)
                header(compact: false)
                whoIsThis(compact: false, wide: true, wheel: wheel)
                addButton
                    .padding(.horizontal, DoggoSpacing.lg)
                    .frame(maxWidth: DoggoAdaptive.actionBarMaxWidth + 2 * DoggoSpacing.lg)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: 480)
            .frame(maxWidth: .infinity)
            .transition(.opacity)
        }
    }

    private var deck: some View {
        PhotoDeckView(cards: draft.deckCards, namespace: morphNamespace)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var addButton: some View {
        PillButton(title: primaryTitle, style: .primary, action: commit)
            .disabled(isCommitting)
            .animation(Self.selectAnimation, value: selectedDogID)
            .transition(.opacity)
    }

    // MARK: - Header

    private func header(compact: Bool) -> some View {
        VStack(spacing: compact ? 0 : DoggoSpacing.xs) {
            Text("Gotcha!")
                .font(compact ? DoggoTextStyle.displayMedium : DoggoTextStyle.displayLarge)
                .foregroundStyle(DoggoColor.ink)
            Text(draft.photoCount == 1 ? "1 photo" : "\(draft.photoCount) photos \u{00B7} flick through")
                .font(DoggoTextStyle.caption)
                .foregroundStyle(DoggoColor.inkMuted)
        }
    }

    // MARK: - Who's this?

    private func whoIsThis(compact: Bool, wide: Bool = false, wheel: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: compact ? DoggoSpacing.sm : DoggoSpacing.md) {
            HStack(alignment: .firstTextBaseline) {
                // The question answers itself as you choose.
                Text(selectedDog.map { "Oh, it's \($0.name)!" } ?? "Who's this?")
                    .font(DoggoTextStyle.headline)
                    .foregroundStyle(DoggoColor.ink)
                    .contentTransition(.interpolate)
                    .animation(Self.selectAnimation, value: selectedDogID)
                Spacer()
                if let suggestedMatch {
                    Button {
                        withAnimation(Self.selectAnimation) { selectedDogID = suggestedMatch.id }
                    } label: {
                        Text("Looks like \(suggestedMatch.name)?")
                            .font(DoggoTextStyle.caption.weight(.semibold))
                            .foregroundStyle(DoggoColor.marigoldDark)
                    }
                    .buttonStyle(.plain)
                    .transition(.opacity)
                }
            }
            .padding(.horizontal, DoggoSpacing.lg)

            if wheel {
                // The pack is on the wheel in the side bar.
                EmptyView()
            } else if wide {
                // Two-pane: the pane has height to spare, so the pack wraps
                // into a grid (scrolling if it's big) instead of one long row
                // — a row with clipping off spilled over the deck and under
                // the system's vertical bar.
                ScrollView(.vertical) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 76), spacing: DoggoSpacing.sm)],
                              spacing: DoggoSpacing.md) {
                        choices
                    }
                    .padding(.horizontal, DoggoSpacing.lg)
                    .padding(.vertical, 6)
                }
                .scrollIndicators(.hidden)
                .frame(maxHeight: 290)
                .fixedSize(horizontal: false, vertical: true)
                .sensoryFeedback(.selection, trigger: selectedDogID)
            } else {
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: DoggoSpacing.md) {
                        choices
                    }
                    .padding(.horizontal, DoggoSpacing.lg)
                    .padding(.vertical, 4)
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
                .sensoryFeedback(.selection, trigger: selectedDogID)
            }

            detailLine(compact: compact)
                .padding(.horizontal, DoggoSpacing.lg)
                .animation(Self.selectAnimation, value: selectedDogID)
        }
        .frame(maxWidth: DoggoAdaptive.actionBarMaxWidth + 2 * DoggoSpacing.lg)
    }

    /// "New" first, then the pack, likeliest match first.
    @ViewBuilder
    private var choices: some View {
        choice(isSelected: selectedDogID == nil, title: "New") {
            ZStack {
                Circle().fill(DoggoColor.cardWhite.opacity(0.8))
                Image(systemName: "plus")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(DoggoColor.marigold)
            }
        } action: { selectedDogID = nil }

        ForEach(matches, id: \.dog.id) { match in
            choice(isSelected: selectedDogID == match.dog.id, title: match.dog.name) {
                avatar(match.dog)
            } action: { selectedDogID = match.dog.id }
        }
    }

    private func choice(isSelected: Bool, title: String, @ViewBuilder image: () -> some View,
                        action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(Self.selectAnimation) { action() }
        } label: {
            VStack(spacing: 6) {
                image()
                    .frame(width: 58, height: 58)
                    .clipShape(Circle())
                    .overlay(Circle().strokeBorder(isSelected ? DoggoColor.marigold : .white.opacity(0.7),
                                                   lineWidth: isSelected ? 3 : 1.5))
                    .shadow(color: .black.opacity(0.1), radius: 4, y: 2)
                    .scaleEffect(isSelected ? 1.06 : 1)
                Text(title)
                    .font(DoggoTextStyle.caption.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? DoggoColor.ink : DoggoColor.inkMuted)
                    .lineLimit(1)
                    .frame(maxWidth: 76)
            }
        }
        .buttonStyle(.plain)
    }

    private func avatar(_ dog: CaughtDog) -> some View {
        Color.clear.overlay {
            if let image = PhotoDecoder.image(from: dog.coverImageData, size: .avatar, cacheKey: dog.coverCacheKey) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                PolkaDotPlaceholder(seed: dog.id.hashValue)
            }
        }
    }

    /// What happens next, in words: the new dog's pre-filled name and breed
    /// (each tappable to change — never required), or where the photos go.
    @ViewBuilder
    private func detailLine(compact: Bool) -> some View {
        if let selectedDog {
            Text(draft.photoCount == 1
                 ? "This photo will join \(selectedDog.name)'s gallery."
                 : "These \(draft.photoCount) photos will join \(selectedDog.name)'s gallery.")
                .font(DoggoTextStyle.caption)
                .foregroundStyle(DoggoColor.inkMuted)
                .contentTransition(.interpolate)
                .transition(.blurReplace)
        } else {
            VStack(alignment: .leading, spacing: DoggoSpacing.sm) {
                // Pre-filled, and each one tap to change — never required.
                // One row whenever possible: labelled, then without the
                // "Name"/"Breed" labels, and only then stacked.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: DoggoSpacing.sm) { namePill(labelled: true); breedPill(labelled: true) }
                    HStack(spacing: DoggoSpacing.sm) { namePill(labelled: false); breedPill(labelled: false) }
                    VStack(alignment: .leading, spacing: DoggoSpacing.sm) { namePill(labelled: false); breedPill(labelled: false) }
                }
                if !compact {
                    Text("Spot a collar? They may be someone's pet.")
                        .font(DoggoTextStyle.caption)
                        .foregroundStyle(DoggoColor.inkMuted.opacity(0.8))
                }
            }
            .transition(.blurReplace)
        }
    }

    private func namePill(labelled: Bool) -> some View {
        editPill(label: "Name", showsLabel: labelled, value: draft.name) {
            renameText = draft.name
            showRename = true
        }
    }

    private func breedPill(labelled: Bool) -> some View {
        editPill(label: "Breed", showsLabel: labelled, value: draft.breedLabel) {
            editBreedText = draft.breedLabel
            showEditBreed = true
        }
    }

    /// A clear Liquid Glass capsule: a quiet label, the value, a pencil.
    private func editPill(label: String, showsLabel: Bool, value: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if showsLabel {
                    Text(label)
                        .foregroundStyle(DoggoColor.inkMuted)
                }
                Text(value)
                    .fontWeight(.semibold)
                    .foregroundStyle(DoggoColor.ink)
                    .lineLimit(1)
                Image(systemName: "pencil")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(DoggoColor.marigoldDark)
            }
            .font(DoggoTextStyle.caption)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassEffect(.clear.interactive(), in: .capsule)
        .accessibilityLabel("\(label): \(value). Change")
    }

    // MARK: - Commit

    private var primaryTitle: String {
        guard let selectedDog else { return "Add \(draft.name) to your pack" }
        return draft.photoCount == 1 ? "Add to \(selectedDog.name)" : "Add \(draft.photoCount) photos to \(selectedDog.name)"
    }

    private func commit() {
        guard !isCommitting else { return }
        isCommitting = true
        if let selectedDog {
            draft.commit(into: selectedDog, in: modelContext)
            onFinish(.addedTo(selectedDog, photoCount: draft.photoCount))
        } else if let dog = draft.commitAsNewDog(in: modelContext) {
            onFinish(.addedNew(dog))
        } else {
            isCommitting = false
        }
    }
}

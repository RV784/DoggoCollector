//
//  CameraView.swift
//  DoggoCollector
//
//  Presented as a `matchedGeometryEffect` morph from Collection's
//  "Catch a doggo" pill — the pill grows into a bottom-anchored viewfinder
//  panel (not full screen), matching the reference camera-menu-expand
//  pattern. The shape/frame/namespace tagging live on the caller
//  (CollectionView) since both the pill and this panel share one surface.
//

import SwiftUI
import SwiftData

struct CameraView: View {
    var onClose: () -> Void
    /// Fired when the user taps the shot stack: the burst, ready to be
    /// placed on the Gotcha screen (nothing is saved yet — decision #45).
    var onCaught: (CatchDraft) -> Void = { _ in }
    /// The caller's morph namespace. The stack's thumbnails carry
    /// `"shot-<id>"` ids in it, matching the Gotcha deck's cards, so tapping
    /// the stack flies each photo into the deck. Nil → a private namespace
    /// (the gallery camera, which doesn't burst).
    var shotNamespace: Namespace.ID? = nil
    /// When set, the shutter adds a photo to THIS dog's gallery instead of
    /// attempting a new catch — the camera button inside DogGalleryView.
    /// Detection is skipped on that path (see capturePhotoForGallery), so a
    /// shot can't "miss"; `onAddedToGallery` fires instead of `onCaught`.
    var galleryDog: CaughtDog? = nil
    var onAddedToGallery: () -> Void = {}

    @Environment(\.modelContext) private var modelContext
    @State private var viewModel = CameraViewModel()
    @Namespace private var localNamespace
    /// The viewfinder's white shutter flash.
    @State private var flash = false
    @AppStorage("hasSeenCameraSafetyTip") private var hasSeenSafetyTip = false
    @AppStorage("livePhotoCaptureEnabled") private var livePhotoEnabled = true
    /// The zoom factor a pinch gesture is scaling from — captured lazily on
    /// the first `.onChanged` of each gesture (whatever the live factor is
    /// at that moment, regardless of whether it got there via a previous
    /// pinch or a chip tap) and cleared on `.onEnded` so the next gesture
    /// re-captures fresh. Keeps the gesture code itself "dumb" (per the
    /// plan) — no manual re-syncing needed from other zoom-changing sites.
    @State private var pinchGestureBaseFactor: CGFloat?
    /// The camera permission was refused, so there's nothing to show or take.
    @State private var isDenied = false
    /// The last gallery photo didn't come out; nothing was added.
    @State private var captureFailed = false

    var body: some View {
        ZStack {
            Group {
                if viewModel.cameraService.isAuthorized {
                    CameraPreviewView(camera: viewModel.cameraService)
                } else {
                    Color.black
                }
            }
            .opacity(viewModel.isCapturing ? 0.7 : 1)
            .animation(.easeInOut(duration: 0.2), value: viewModel.isCapturing)

            // Shutter flash — subtle, and over in a quarter second.
            Color.white
                .opacity(flash ? 0.55 : 0)
                .allowsHitTesting(false)

            LinearGradient(
                colors: [.black.opacity(0.4), .clear, .clear, .black.opacity(0.5)],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(spacing: DoggoSpacing.lg) {
                topBar

                Spacer(minLength: 0)

                if isDenied {
                    deniedMessage
                } else {
                    VStack(spacing: DoggoSpacing.md) {
                        // Square (matches the app-wide square-photo standard —
                        // the capture is center-cropped to a square, so what
                        // this bracket frames is what the saved/displayed photo
                        // actually keeps). Up to its original 170pt, but it
                        // gives way first when the panel is short: on a narrower
                        // phone the 4:3 panel is shorter, and with the safety tip
                        // showing a fixed 170 overflowed the panel and pushed it
                        // into its own bottom margin.
                        ViewfinderBracket()
                            .stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                            .aspectRatio(1, contentMode: .fit)
                            .frame(minWidth: 110, maxWidth: 170, minHeight: 110, maxHeight: 170)

                        Text(shotPrompt)
                            .font(DoggoTextStyle.bodySemibold)
                            .foregroundStyle(.white)
                            .shadow(radius: 4)
                            .contentTransition(.interpolate)
                            .animation(.snappy, value: shotPrompt)
                    }
                }

                Spacer(minLength: 0)

                zoomChips

                if !hasSeenSafetyTip {
                    safetyTipCard
                }

                bottomBar
            }
            .padding(.horizontal, DoggoSpacing.lg)
            .padding(.top, DoggoSpacing.lg)
            .padding(.bottom, DoggoSpacing.xl)
        }
        // Attaches to the whole panel, including buttons — safe, since
        // magnification needs two simultaneous touches and buttons win
        // over a two-finger gesture by default.
        .gesture(
            MagnifyGesture()
                .onChanged { value in
                    guard !viewModel.isCapturing else { return }
                    let base = pinchGestureBaseFactor ?? viewModel.cameraService.currentZoomFactor
                    if pinchGestureBaseFactor == nil { pinchGestureBaseFactor = base }
                    viewModel.cameraService.setZoomFactor(base * value.magnification, animated: false)
                }
                .onEnded { _ in
                    pinchGestureBaseFactor = nil
                }
        )
        // Just-taken shots, at the centre, before they fly to the stack.
        .overlay { flyingShots }
        .sensoryFeedback(.impact(weight: .light), trigger: viewModel.shots.count)
        .onChange(of: viewModel.shots.last?.id) { _, id in
            guard let id else { return }
            // One frame at the centre, then fly: the landing must be its own
            // animated transaction for matchedGeometryEffect to move it.
            Task {
                try? await Task.sleep(for: .milliseconds(16))
                withAnimation(Self.flyAnimation) { _ = viewModel.flyingShotIDs.remove(id) }
            }
        }
        .task {
            await viewModel.start()
            isDenied = !viewModel.cameraService.isAuthorized
        }
        .onDisappear {
            // Closed without tapping the stack: nothing is saved.
            viewModel.discardShots()
            viewModel.stop()
        }
    }

    // MARK: - Burst shots

    private static let flyAnimation = Animation.timingCurve(0.22, 1, 0.36, 1, duration: 0.42)
    private var shotNS: Namespace.ID { shotNamespace ?? localNamespace }
    private var isBurst: Bool { galleryDog == nil }

    private var shotPrompt: String {
        guard isBurst else { return captureFailed ? "That one didn\u{2019}t come out. Try again." : "Point at a doggo" }
        switch viewModel.shots.count {
        case 0: return "Point at a doggo"
        case Self.maxShotsCount: return "That's plenty \u{2014} tap your stack"
        default: return "Keep snapping, or tap your stack"
        }
    }
    private static let maxShotsCount = CameraViewModel.maxShots

    private var flyingShots: some View {
        ZStack {
            ForEach(viewModel.shots.filter { viewModel.flyingShotIDs.contains($0.id) }) { shot in
                // 3:4, the shape of the frame just captured.
                shotImage(shot)
                    .frame(width: 150, height: 200)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .matchedGeometryEffect(id: "shot-\(shot.id)", in: shotNS)
            }
        }
        .allowsHitTesting(false)
    }

    /// The shot's photo — or, for the instant before the camera delivers it,
    /// a bright blank card (it reads as the flash "developing").
    private func shotImage(_ shot: CameraViewModel.CapturedShot) -> some View {
        ZStack {
            Color.white.opacity(0.92)
            if let image = shot.image {
                Image(uiImage: image).resizable().scaledToFill()
                    .transition(.opacity)
            }
        }
    }

    /// The burst so far, fanned like the gallery's Care-mode stack, newest on
    /// top. Every shot is rendered (the ones past the fourth invisibly) so
    /// each has a geometry to fly out of when the stack opens into the deck.
    private var shotStack: some View {
        let landed = viewModel.shots.filter { !viewModel.flyingShotIDs.contains($0.id) }
        return Button {
            Task {
                if let draft = await viewModel.makeDraft() { onCaught(draft) }
            }
        } label: {
            ZStack(alignment: .topTrailing) {
                ZStack {
                    ForEach(Array(landed.reversed().enumerated()), id: \.element.id) { depth, shot in
                        let d = CGFloat(min(depth, 3))
                        shotImage(shot)
                            .frame(width: 44, height: 44)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(.white, lineWidth: 1.5))
                            .shadow(color: .black.opacity(0.25), radius: 3, y: 2)
                            // After the border and shadow, so they fly WITH
                            // the photo instead of waiting at the stack.
                            .matchedGeometryEffect(id: "shot-\(shot.id)", in: shotNS)
                            .rotationEffect(.degrees(Double(d) * -6))
                            .offset(x: d * -2.5, y: d * -2)
                            .opacity(depth > 3 ? 0 : 1)
                            .zIndex(Double(-depth))
                    }
                }
                .frame(width: 52, height: 52)

                if !landed.isEmpty {
                    Text("\(viewModel.shots.count)")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .contentTransition(.numericText(value: Double(viewModel.shots.count)))
                        .animation(.snappy, value: viewModel.shots.count)
                        .foregroundStyle(.white)
                        .frame(minWidth: 20, minHeight: 20)
                        .background(DoggoColor.marigold, in: Capsule())
                        .overlay(Capsule().stroke(.white, lineWidth: 1.5))
                        .offset(x: 6, y: -6)
                        .transition(.scale.combined(with: .opacity))
                }
            }
        }
        .buttonStyle(ScalePressButtonStyle())
        .disabled(landed.isEmpty || viewModel.isFinishing)
        .accessibilityLabel("Finish catch with \(viewModel.shots.count) photos")
    }

    private var topBar: some View {
        HStack {
            Spacer()

            // Hidden entirely on unsupported hardware/Simulator — there's
            // nothing useful to toggle there (see CameraService's
            // isLivePhotoCaptureSupported).
            if viewModel.cameraService.isLivePhotoCaptureSupported {
                Button {
                    withAnimation(.snappy) { livePhotoEnabled.toggle() }
                    EventTracker.track("setting_changed", ["setting": "live_photos", "value": .bool(livePhotoEnabled)])
                } label: {
                    Image(systemName: livePhotoEnabled ? "livephoto" : "livephoto.slash")
                        .contentTransition(.symbolEffect(.replace))
                        .foregroundStyle(livePhotoEnabled ? DoggoColor.marigold : .white)
                        .glassCircleChrome(size: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Live Photo")
                .accessibilityValue(livePhotoEnabled ? "On" : "Off")
            }
        }
    }

    /// Hidden when there's no camera (Simulator), only one zoom anchor
    /// exists (nothing to pick between), or the one-time safety tip is
    /// still showing — the tip already competes for the same vertical
    /// budget the panel's fixed height was tuned around (decision #12),
    /// so this trades a moment of chip unavailability for guaranteed
    /// no-clip rather than trying to shrink anything the morph depends on.
    @ViewBuilder
    private var zoomChips: some View {
        if hasSeenSafetyTip,
           viewModel.cameraService.hasCameraInput,
           let context = viewModel.cameraService.zoomContext,
           context.anchorFactors.count > 1 {
            HStack(spacing: DoggoSpacing.sm) {
                ForEach(context.anchorFactors, id: \.self) { anchor in
                    zoomChip(anchor: anchor, context: context)
                }
            }
        }
    }

    private func zoomChip(anchor: CGFloat, context: ZoomContext) -> some View {
        let selected = nearestAnchor(to: viewModel.cameraService.currentZoomFactor, in: context.anchorFactors) == anchor
        let label = Text(formattedZoomLabel(context.displayValue(for: anchor)))
            .font(.system(size: 13, weight: .semibold, design: .rounded))
            .frame(width: 32, height: 32)
        return Button {
            guard !viewModel.isCapturing else { return }
            viewModel.cameraService.setZoomFactor(anchor, animated: true)
            EventTracker.track("camera_zoom_chip", ["factor": .double(Double(anchor))])
        } label: {
            if selected {
                label.foregroundStyle(DoggoColor.ink).background(.white, in: Circle())
            } else {
                label.foregroundStyle(.white).glassCircleChrome(size: 32)
            }
        }
        .buttonStyle(.plain)
    }

    private func nearestAnchor(to factor: CGFloat, in anchors: [CGFloat]) -> CGFloat? {
        anchors.min { abs($0 - factor) < abs($1 - factor) }
    }

    /// Apple-style zoom labels: sub-1x anchors show a bare decimal
    /// ("0.5"), integer-ish values show "1x"/"2x"/"3x", anything else
    /// (only reachable mid-pinch, not by a fixed chip anchor) falls back
    /// to one decimal place.
    private func formattedZoomLabel(_ value: CGFloat) -> String {
        if value < 1 {
            return String(format: "%.1f", value)
        }
        if abs(value - value.rounded()) < 0.05 {
            return "\(Int(value.rounded()))x"
        }
        return String(format: "%.1fx", value)
    }

    /// Without this a refused permission was just a black panel whose shutter
    /// did nothing.
    private var deniedMessage: some View {
        VStack(spacing: DoggoSpacing.md) {
            Text("Scout can\u{2019}t see. Turn on the camera for MyDoggos in Settings.")
                .font(DoggoTextStyle.bodySemibold)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            .font(DoggoTextStyle.bodySemibold)
            .foregroundStyle(DoggoColor.marigold)
        }
        .padding(.horizontal, DoggoSpacing.lg)
    }

    private var safetyTipCard: some View {
        HStack(alignment: .top, spacing: DoggoSpacing.sm) {
            ScoutMascot(expression: .idle, size: 36)
            VStack(alignment: .leading, spacing: DoggoSpacing.xs) {
                Text("Don't corner a dog or rush up — let them come to you. And earn a mama dog's trust before saying hi to her pups.")
                    .font(DoggoTextStyle.caption)
                    .foregroundStyle(DoggoColor.ink)
                    .fixedSize(horizontal: false, vertical: true)
                TextLinkButton(title: "Got it") {
                    withAnimation { hasSeenSafetyTip = true }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(DoggoSpacing.md)
        .glassEffect(.regular, in: .rect(cornerRadius: DoggoRadius.control))
        .transition(.opacity)
    }

    private var bottomBar: some View {
        GlassEffectContainer {
            ZStack {
                // Shutter, dead-center. Deliberately NOT glassed — a camera
                // shutter's affordance is its solidity (Apple's own Camera app
                // keeps a solid shutter in the glass era). Glassing the single
                // most important control here would read as decoration.
                Button(action: handleShutter) {
                    Circle()
                        .fill(.white)
                        .frame(width: 68, height: 68)
                        .overlay(Circle().stroke(DoggoColor.ink, lineWidth: 3).padding(4))
                        .opacity(shutterEnabled ? 1 : 0.6)
                }
                .buttonStyle(ScalePressButtonStyle())
                .disabled(!shutterEnabled)
                .accessibilityLabel("Take photo")

                // Whistle (left) and flip-camera (right) flank the shutter at a
                // fixed gap — spacing = shutter width + a gap on each side, so
                // the two sit `DoggoSpacing.lg` clear of the shutter's edges.
                // The whistle used to sit at the far trailing edge; moved in
                // next to the shutter so both quick actions are within thumb
                // reach of the capture button.
                HStack(spacing: 68 + DoggoSpacing.lg * 2) {
                    roundIconButton("speaker.wave.2.fill", label: "Whistle") {
                        EventTracker.track("whistle_played", [:])
                        viewModel.replayWhistle()
                    }

                    // Flip only when there's a front camera to flip to (never
                    // on Simulator) — a lot of people want a selfie with the
                    // dog. The clear placeholder keeps the whistle at the same
                    // offset from the shutter whether or not flip is available.
                    if viewModel.cameraService.isCameraFlipSupported {
                        roundIconButton("arrow.triangle.2.circlepath.camera.fill", label: "Switch camera") {
                            viewModel.cameraService.flipCamera()
                            EventTracker.track("camera_flipped", [:])
                        }
                        .disabled(viewModel.isCapturing)
                    } else {
                        Color.clear.frame(width: 44, height: 44)
                    }
                }

                // Back sits on the far left, the burst's stack on the far right
                // (bottom-right corner), both clear of the centred cluster.
                HStack {
                    roundIconButton("chevron.left", label: "Close camera", action: onClose)
                    Spacer()
                    if isBurst {
                        shotStack
                    }
                }
            }
        }
    }

    private func roundIconButton(_ systemName: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .foregroundStyle(.white)
                .glassCircleChrome(size: 44)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var shutterEnabled: Bool {
        !isDenied && (isBurst ? viewModel.canShoot : !viewModel.isCapturing)
    }

    private func handleShutter() {
        if let galleryDog {
            Task {
                let photo = await viewModel.capturePhotoForGallery(
                    dog: galleryDog, in: modelContext, liveMovie: livePhotoEnabled
                )
                captureFailed = photo == nil
                if photo != nil {
                    EventTracker.track("photos_added", ["dog_id": .id(galleryDog.id), "count": 1,
                                                        "source": "gallery_camera", "live": .bool(livePhotoEnabled),
                                                        "is_ward": .bool(galleryDog.isWard)])
                    onAddedToGallery()
                }
            }
            return
        }
        // Burst: flash now, capture queued — never waits on the last shot.
        EventTracker.track("shot_taken", ["live": .bool(livePhotoEnabled)])
        viewModel.captureShot(liveMovie: livePhotoEnabled)
        // On for one frame, then fade — both in one update would cancel out.
        flash = true
        Task {
            try? await Task.sleep(for: .milliseconds(30))
            withAnimation(.easeOut(duration: 0.25)) { flash = false }
        }
    }
}

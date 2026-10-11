//
//  WelcomeView.swift
//  DoggoCollector
//
//  The first screen for anyone NOT signed in (replaces the old Launch +
//  Landing + sign-in screens). Signed-in users never see it — they get the
//  shorter `LaunchWallOverlay` hand-off straight into their Pack instead.
//
//  1. The card wall flies in from the viewer and starts drifting.
//  2. "Welcome" writes itself in the middle of the screen (Caveat glyph
//     outlines traced with a stroke trim, then filled), with a tagline.
//  3. The word travels down and shrinks into a clear-glass pill button.
//  4. Tapping the pill grows the same glass into a panel with Sign in with
//     Apple / Google. Tapping the wall folds it back into the pill.
//
//  Every step is a one-way flag driven by one `.task` timeline — nothing
//  loops or can fade back out (the standing "reliable motion" rule).
//
//  iPhone Duo: the controls follow the hinge. While PARTIALLY open (including
//  mid-unfold) they sit in the right-hand panel; once fully open they move to
//  the centre of the whole display; closed (outer display) they're centred.
//  The wall always spans the whole screen.
//
//  Without a backend configured, tapping the pill skips sign-in and goes
//  straight to the username step (`onContinue`).
//

import SwiftUI

struct WelcomeView: View {
    /// Called when there's no sign-in to do (no backend configured).
    var onContinue: () -> Void

    @Environment(AccountAuthProvider.self) private var authProvider
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Stage: Int, Comparable {
        case start, writing, written, button, signIn
        static func < (a: Stage, b: Stage) -> Bool { a.rawValue < b.rawValue }
    }

    @State private var stage: Stage = .start
    @State private var wallPhase: WelcomeWallPhase = .incoming
    @State private var writeProgress: CGFloat = 0
    @State private var fillOpacity: Double = 0
    @State private var fold: DoggoFold = .none
    @State private var hinge: DoggoHingeStatus = .unknown
    @State private var signInError: String?

    private let word = HandwrittenText("Welcome")

    // Panel metrics — one inset on every side, so the panel reads as evenly
    // padded around the title and both buttons.
    private let panelPadding: CGFloat = 24
    private let panelTitleHeight: CGFloat = 40
    private let panelTitleGap: CGFloat = 18
    private let buttonHeight: CGFloat = 54
    private let buttonGap: CGFloat = 12

    private var panelHeight: CGFloat {
        let errorRow = signInError == nil ? 0 : buttonGap + SignInButtons.errorLineHeight
        return panelPadding + panelTitleHeight + panelTitleGap + buttonHeight * 2 + buttonGap + errorRow + panelPadding
    }

    var body: some View {
        GeometryReader { geo in
            let region = contentRegion(in: geo.size, insets: geo.safeAreaInsets)
            ZStack(alignment: .topLeading) {
                Color.black.ignoresSafeArea()

                WelcomeCardWall(phase: wallPhase)
                    .ignoresSafeArea()
                    .onTapGesture {
                        // Tapping the wall folds the sign-in panel back down.
                        if stage == .signIn { withAnimation(.spring(response: 0.5, dampingFraction: 0.85)) { stage = .button } }
                    }

                scrim
                    .ignoresSafeArea()
                    .allowsHitTesting(false)

                tagline(in: region, size: geo.size)
                glassControl(in: region, size: geo.size)
                title(in: region, size: geo.size)
            }
        }
        .onFoldChange { newFold in
            withAnimation(.spring(response: 0.5, dampingFraction: 0.86)) { fold = newFold }
        }
        .onHingeStatusChange { status in
            withAnimation(.spring(response: 0.5, dampingFraction: 0.86)) { hinge = status }
        }
        .preferredColorScheme(.dark)
        .sensoryFeedback(.impact(flexibility: .soft), trigger: stage == .button)
        .trackScreen("welcome")
        .task { await runIntro() }
    }

    // MARK: - Region

    /// The horizontal band the title and controls are centred in, in this
    /// view's (safe-area) coordinates. It spans the PHYSICAL screen — on the
    /// folded Duo the status bar is a side column, and centring inside the
    /// safe area pushed everything visibly off-centre.
    private func contentRegion(in size: CGSize, insets: EdgeInsets) -> CGRect {
        let minX = -insets.leading
        let fullWidth = size.width + insets.leading + insets.trailing
        let whole = CGRect(x: minX, y: 0, width: fullWidth, height: size.height)

        // Only a partially-open foldable uses the right-hand panel.
        guard hinge == .partiallyOpen, fullWidth >= DoggoAdaptive.wideWidth else { return whole }
        let foldEnd = fold.divisionFrame.map { $0.maxX } ?? (minX + fullWidth / 2)
        return CGRect(x: foldEnd, y: 0, width: minX + fullWidth - foldEnd, height: size.height)
    }

    // MARK: - Pieces

    /// Darkens the wall so white type stays readable, heaviest at the bottom
    /// behind the button.
    private var scrim: some View {
        ZStack {
            Color.black.opacity(0.5)
            LinearGradient(colors: [.black.opacity(0.0), .black.opacity(0.55)],
                           startPoint: .center, endPoint: .bottom)
        }
    }

    private func controlWidth(in region: CGRect) -> CGFloat {
        min(region.width - 48, 360)
    }

    private func controlFrame(in region: CGRect, size: CGSize) -> CGRect {
        let width = controlWidth(in: region)
        let height = stage == .signIn ? panelHeight : 62
        let bottom = size.height - 28
        return CGRect(x: region.midX - width / 2, y: bottom - height, width: width, height: height)
    }

    /// The word's frame at each stage: big in the middle, then small inside
    /// the pill (left of the arrow), then at the top of the sign-in panel.
    private func titleFrame(in region: CGRect, size: CGSize) -> CGRect {
        let control = controlFrame(in: region, size: size)
        switch stage {
        case .start, .writing, .written:
            let width = min(region.width - 64, 300)
            let height = width / word.aspectRatio
            return CGRect(x: region.midX - width / 2, y: size.height * 0.40 - height / 2, width: width, height: height)
        case .button:
            let height: CGFloat = 34
            let width = height * word.aspectRatio
            return CGRect(x: control.midX - width / 2 - 12, y: control.midY - height / 2, width: width, height: height)
        case .signIn:
            let width = panelTitleHeight * word.aspectRatio
            return CGRect(x: control.midX - width / 2, y: control.minY + panelPadding,
                          width: width, height: panelTitleHeight)
        }
    }

    private func title(in region: CGRect, size: CGSize) -> some View {
        let frame = titleFrame(in: region, size: size)
        return ZStack {
            word.fill(.white).opacity(fillOpacity)
            word.trim(from: 0, to: writeProgress)
                .stroke(.white, style: StrokeStyle(lineWidth: stage >= .button ? 1 : 1.6, lineCap: .round, lineJoin: .round))
        }
        .frame(width: frame.width, height: frame.height)
        .position(x: frame.midX, y: frame.midY)
        .shadow(color: .black.opacity(0.45), radius: 8, y: 2)
        .allowsHitTesting(false)
        .accessibilityLabel(word.text)
        .accessibilityAddTraits(.isHeader)
    }

    private func tagline(in region: CGRect, size: CGSize) -> some View {
        let titleBox = titleFrame(in: region, size: size)
        return Text("Catch every good dog you meet.")
            .font(DoggoTextStyle.bodySemibold)
            .foregroundStyle(.white.opacity(0.85))
            .multilineTextAlignment(.center)
            .frame(width: max(region.width - 64, 0))
            .position(x: region.midX, y: titleBox.maxY + 28)
            .opacity(stage == .written ? 1 : 0)
            .allowsHitTesting(false)
    }

    /// One clear-glass surface that is first the pill button, then the
    /// sign-in panel — the shape just grows, so it reads as the same object
    /// opening.
    private func glassControl(in region: CGRect, size: CGSize) -> some View {
        let frame = controlFrame(in: region, size: size)
        // Concentric with the capsule buttons inside: the panel's corner is
        // the buttons' radius plus the inset, so every corner shares a centre.
        let radius = stage == .signIn ? buttonHeight / 2 + panelPadding : frame.height / 2
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return ZStack(alignment: .bottom) {
            if stage == .button {
                Image(systemName: "arrow.right")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.45), radius: 6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                    .padding(.trailing, 24)
                    .transition(.opacity)
            }
            if stage == .signIn {
                SignInButtons(buttonHeight: buttonHeight, spacing: buttonGap, errorMessage: $signInError)
                    .padding(.horizontal, panelPadding)
                    .padding(.bottom, panelPadding)
                    .transition(.opacity.combined(with: .offset(y: 12)))
            }
        }
        // Bottom-aligned INSIDE the fixed frame — without the alignment the
        // buttons were centred in the panel and collided with the title.
        .frame(width: frame.width, height: frame.height, alignment: .bottom)
        .contentShape(shape)
        .glassEffect(.clear.interactive(stage == .button), in: shape)
        .onTapGesture { if stage == .button { openSignIn() } }
        .position(x: frame.midX, y: frame.midY)
        .opacity(stage >= .button ? 1 : 0)
        .scaleEffect(stage >= .button ? 1 : 0.85, anchor: .bottom)
        .accessibilityElement(children: stage == .signIn ? .contain : .ignore)
        .accessibilityLabel(stage == .button ? "Welcome. Get started" : "")
        .accessibilityAddTraits(stage == .button ? .isButton : [])
    }

    // MARK: - Timeline

    private func runIntro() async {
        if reduceMotion {
            wallPhase = .landed
            writeProgress = 1
            fillOpacity = 1
            stage = .button
            return
        }
        wallPhase = .landed
        try? await Task.sleep(for: .milliseconds(700))

        stage = .writing
        withAnimation(.easeInOut(duration: 2.2)) { writeProgress = 1 }
        try? await Task.sleep(for: .milliseconds(1900))

        withAnimation(.easeOut(duration: 0.6)) {
            fillOpacity = 1
            stage = .written
        }
        try? await Task.sleep(for: .milliseconds(1600))

        withAnimation(.spring(response: 0.75, dampingFraction: 0.82)) { stage = .button }
    }

    private func openSignIn() {
        guard authProvider.requiresSignIn else {
            onContinue()
            return
        }
        withAnimation(.spring(response: 0.55, dampingFraction: 0.84)) { stage = .signIn }
    }
}

/// The signed-in launch: the same card wall flies in and drifts for a beat,
/// then every column races off-screen in its own direction; once the screen
/// is clear the black backdrop fades, revealing the Pack screen underneath.
/// Shown once per app launch.
struct LaunchWallOverlay: View {
    var onFinished: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: WelcomeWallPhase = .incoming
    @State private var backdrop: Double = 1

    var body: some View {
        ZStack {
            Color.black.opacity(backdrop).ignoresSafeArea()
            WelcomeCardWall(phase: phase)
                .ignoresSafeArea()
        }
        .allowsHitTesting(phase != .departed)
        .task {
            if reduceMotion {
                withAnimation(.easeOut(duration: 0.3)) { backdrop = 0; phase = .departed }
                try? await Task.sleep(for: .milliseconds(350))
                onFinished()
                return
            }
            phase = .landed
            try? await Task.sleep(for: .milliseconds(1500))
            phase = .departed
            // Hand off only once the cards have cleared the screen.
            try? await Task.sleep(for: .seconds(WelcomeCardWall.departDuration * 0.8))
            withAnimation(.easeOut(duration: 0.35)) { backdrop = 0 }
            try? await Task.sleep(for: .milliseconds(400))
            onFinished()
        }
    }
}

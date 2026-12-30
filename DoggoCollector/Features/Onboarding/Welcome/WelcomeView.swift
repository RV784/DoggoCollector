//
//  WelcomeView.swift
//  DoggoCollector
//
//  Everything before the Pack, in one scene that never cuts away:
//
//  1. The card wall flies in from the viewer and starts drifting.
//  2. "Welcome" writes itself in the middle of the screen (Caveat glyph
//     outlines traced with a stroke trim, then filled), with a tagline.
//  3. The word travels down and shrinks into a clear glass button.
//  4. Tapping it grows the same shape into a panel with Sign in with Apple /
//     Google. Tapping the wall folds it back into the button.
//  5. The panel asks for a name, and the greeting above it writes along.
//  6. The cards race away and the Pack is underneath.
//
//  Steps 4 and 5 are skipped when there's nothing to ask: someone signing back
//  in goes straight to 6, and without a backend the button leads to 5.
//
//  Every step is a one-way flag driven by one `.task` timeline: nothing
//  loops or can fade back out (the standing "reliable motion" rule).
//
//  iPhone Duo: the controls follow the hinge. While PARTIALLY open (including
//  mid-unfold) they sit in the right-hand panel; once fully open they move to
//  the centre of the whole display; closed (outer display) they're centred.
//  The wall always spans the whole screen.
//

import SwiftData
import SwiftUI

struct WelcomeView: View {
    /// Called once the scene has cleared and the Pack is in view.
    var onFinished: () -> Void

    @Environment(AccountAuthProvider.self) private var authProvider
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Stage: Int, Comparable {
        case start, writing, written, button, signIn, name, leaving
        static func < (a: Stage, b: Stage) -> Bool { a.rawValue < b.rawValue }
    }

    /// What's still missing before the Pack can open.
    private enum Missing { case account, name, nothing }

    @State private var stage: Stage = .start
    @State private var wallPhase: WelcomeWallPhase = .incoming
    @State private var faces = WallFace.placeholders
    @State private var writeProgress: CGFloat = 0
    @State private var fillOpacity: Double = 0
    @State private var fold: DoggoFold = .none
    @State private var hinge: DoggoHingeStatus = .unknown
    @State private var signInError: String?
    @State private var name = ""
    @State private var greeting = ""
    @State private var isCleared = false
    @State private var goodbye: String?
    @FocusState private var nameFocused: Bool

    private let word = HandwrittenText("Welcome")

    /// From the control to the screen's own edges, the same at the sides and
    /// the bottom: measured from the home indicator it floated too high.
    private let edgeMargin: CGFloat = 24

    // Panel metrics: one inset on every side, so the panel reads as evenly
    // padded around the title and what's under it.
    private let panelPadding: CGFloat = 24
    private let panelTitleHeight: CGFloat = 40
    private let panelTitleGap: CGFloat = 18
    private let buttonHeight: CGFloat = 54
    private let buttonGap: CGFloat = 12

    private var signInHeight: CGFloat {
        let errorRow = signInError == nil ? 0 : buttonGap + SignInButtons.errorLineHeight
        return panelPadding + panelTitleHeight + panelTitleGap + buttonHeight * 2 + buttonGap + errorRow + panelPadding
    }
    private let nameHeight: CGFloat = 236

    private var missing: Missing {
        // While signing in, the name this account may already have is still on
        // its way: asking for one now would flash the question at everyone who
        // comes back.
        if authProvider.requiresSignIn && (!authProvider.isSignedIn || authProvider.isSigningIn) { return .account }
        return authProvider.currentUsername == nil ? .name : .nothing
    }

    var body: some View {
        GeometryReader { geo in
            let region = contentRegion(in: geo.size, insets: geo.safeAreaInsets)
            ZStack(alignment: .topLeading) {
                LivingBackground()
                    .opacity(isCleared ? 0 : 1)

                WelcomeCardWall(phase: wallPhase, faces: faces)
                    .ignoresSafeArea()
                    .onTapGesture {
                        // Tapping the wall folds the sign-in panel back down.
                        if stage == .signIn { withAnimation(.spring(response: 0.5, dampingFraction: 0.85)) { stage = .button } }
                        nameFocused = false
                    }

                veil
                    .ignoresSafeArea()
                    .allowsHitTesting(false)

                tagline(in: region, size: geo.size)
                control(in: region, size: geo.size)
                title(in: region, size: geo.size)
                greetingText(in: region, size: geo.size)
            }
        }
        .onFoldChange { newFold in
            withAnimation(.spring(response: 0.5, dampingFraction: 0.86)) { fold = newFold }
        }
        .onHingeStatusChange { status in
            withAnimation(.spring(response: 0.5, dampingFraction: 0.86)) { hinge = status }
        }
        .toast(message: $goodbye)
        .sensoryFeedback(.impact(flexibility: .soft), trigger: stage == .button)
        .sensoryFeedback(.success, trigger: stage == .leaving) { _, leaving in leaving }
        .trackScreen("welcome")
        .task { faces = await WallFace.bundled() }
        .task { await runIntro() }
        .onChange(of: missing) { _, now in
            switch now {
            case .account: break
            case .name: if stage >= .button { askForName() }
            case .nothing: Task { await leave() }
            }
        }
    }

    // MARK: - Region

    /// The band the title and controls are centred in, in this view's
    /// (safe-area) coordinates. It spans the PHYSICAL screen, down to its
    /// bottom edge — on the
    /// folded Duo the status bar is a side column, and centring inside the
    /// safe area pushed everything visibly off-centre.
    private func contentRegion(in size: CGSize, insets: EdgeInsets) -> CGRect {
        let minX = -insets.leading
        let fullWidth = size.width + insets.leading + insets.trailing
        let whole = CGRect(x: minX, y: 0, width: fullWidth, height: size.height + insets.bottom)

        // Only a partially-open foldable uses the right-hand panel.
        guard hinge == .partiallyOpen, fullWidth >= DoggoAdaptive.wideWidth else { return whole }
        let foldEnd = fold.divisionFrame.map { $0.maxX } ?? (minX + fullWidth / 2)
        return CGRect(x: foldEnd, y: 0, width: minX + fullWidth - foldEnd, height: whole.height)
    }

    // MARK: - Pieces

    /// Lifts the words off the cards by letting the background's cream through.
    /// Clear while the cards fly in and out, when they're the thing to look at.
    private var veil: some View {
        let strength: Double = switch stage {
        case .start: 0
        case .writing, .written: 0.72
        case .button: 0.35
        case .signIn, .name: 0.62
        // Enough to read the greeting by, until it goes too.
        case .leaving: isCleared ? 0 : (wallPhase == .departed ? 0.45 : 0.72)
        }
        return ZStack {
            DoggoColor.cream.opacity(strength)
            // The button is clear glass: names drifting past behind it would
            // smudge the word, so the cards melt away towards the bottom.
            LinearGradient(stops: [.init(color: DoggoColor.cream.opacity(0), location: 0.72),
                                   .init(color: DoggoColor.cream.opacity(0.88), location: 0.9)],
                           startPoint: .top, endPoint: .bottom)
                .opacity(stage == .button ? 1 : 0)
        }
        .animation(.easeInOut(duration: 0.7), value: stage)
        .animation(.easeInOut(duration: 0.7), value: strength)
    }

    private func controlFrame(in region: CGRect, size: CGSize) -> CGRect {
        let width = min(region.width - edgeMargin * 2, 360)
        let height: CGFloat = switch stage {
        case .signIn: signInHeight
        case .name: nameHeight
        default: 62
        }
        let bottom = nameFocused ? size.height - 16 : region.maxY - edgeMargin
        return CGRect(x: region.midX - width / 2, y: bottom - height, width: width, height: height)
    }

    /// The word's frame at each stage: big in the middle, then small inside
    /// the button (left of the arrow), then at the top of the sign-in panel.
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
        case .signIn, .name, .leaving:
            let width = panelTitleHeight * word.aspectRatio
            return CGRect(x: control.midX - width / 2, y: control.minY + panelPadding,
                          width: width, height: panelTitleHeight)
        }
    }

    private func title(in region: CGRect, size: CGSize) -> some View {
        let frame = titleFrame(in: region, size: size)
        return ZStack {
            word.fill(DoggoColor.ink).opacity(fillOpacity)
            word.trim(from: 0, to: writeProgress)
                .stroke(DoggoColor.ink, style: StrokeStyle(lineWidth: stage >= .button ? 0.8 : 1.6, lineCap: .round, lineJoin: .round))
        }
        .frame(width: frame.width, height: frame.height)
        .position(x: frame.midX, y: frame.midY)
        .opacity(stage >= .name ? 0 : 1)
        .allowsHitTesting(false)
        .accessibilityLabel(word.text)
        .accessibilityAddTraits(.isHeader)
        .accessibilityHidden(stage >= .button)
    }

    private func tagline(in region: CGRect, size: CGSize) -> some View {
        let titleBox = titleFrame(in: region, size: size)
        return Text("For every good dog you meet.")
            .font(DoggoTextStyle.bodySemibold)
            .foregroundStyle(DoggoColor.ink.opacity(0.75))
            .multilineTextAlignment(.center)
            .frame(width: max(region.width - 64, 0))
            .position(x: region.midX, y: titleBox.maxY + 28)
            .opacity(stage == .written ? 1 : 0)
            .allowsHitTesting(false)
    }

    /// "Hi, Asha", in the hand that wrote "Welcome". Above the panel while the
    /// name is being typed, then in the middle on its own as the cards leave.
    private func greetingText(in region: CGRect, size: CGSize) -> some View {
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = stage == .leaving ? greeting : (typed.isEmpty ? "Hi there" : "Hi, \(typed)")
        let panelTop = controlFrame(in: region, size: size).minY
        // Too little room between the top and the panel (keyboard up on a
        // short display): the panel's own question is enough.
        let fits = stage == .leaving || panelTop > 96
        // This Caveat face underreports its widths: without the (non-breaking)
        // spaces the first and last letters are clipped.
        return Text("\u{00A0}\(text)\u{00A0}")
            .font(PosterFont.caveat(64))
            .foregroundStyle(DoggoColor.ink)
            .lineLimit(1).minimumScaleFactor(0.4)
            .contentTransition(.interpolate)
            .frame(width: max(region.width - 32, 0))
            .position(x: region.midX, y: stage == .leaving ? size.height * 0.42 : panelTop / 2)
            .opacity(stage >= .name && fits && !isCleared ? 1 : 0)
            .animation(.snappy, value: text)
            .allowsHitTesting(false)
            .accessibilityHidden(stage < .name)
    }

    /// One shape that is first the button, then the sign-in panel, then the
    /// name panel. It only ever grows or shrinks, so it reads as one object.
    private func control(in region: CGRect, size: CGSize) -> some View {
        let frame = controlFrame(in: region, size: size)
        let isPanel = stage == .signIn || stage == .name
        // Concentric with the capsule buttons inside: the panel's corner is
        // the buttons' radius plus the inset, so every corner shares a centre.
        let radius = isPanel ? buttonHeight / 2 + panelPadding : frame.height / 2
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return ZStack(alignment: .bottom) {
            if stage == .button {
                Image(systemName: "arrow.right")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(DoggoColor.ink)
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
            if stage == .name {
                nameForm
                    .padding(panelPadding)
                    .transition(.opacity.combined(with: .offset(y: 12)))
            }
        }
        // Bottom-aligned INSIDE the fixed frame — without the alignment the
        // buttons were centred in the panel and collided with the title.
        .frame(width: frame.width, height: frame.height, alignment: .bottom)
        .contentShape(shape)
        .glassEffect(isPanel ? .regular.tint(DoggoColor.cardWhite.opacity(0.7))
                             : .clear.interactive(stage == .button), in: shape)
        .onTapGesture { if stage == .button { buttonTapped() } }
        .position(x: frame.midX, y: frame.midY)
        .opacity(stage >= .button && stage < .leaving ? 1 : 0)
        .scaleEffect(stage >= .button ? 1 : 0.85, anchor: .bottom)
        .accessibilityElement(children: isPanel ? .contain : .ignore)
        .accessibilityLabel(stage == .button ? "Welcome. Get started" : "")
        .accessibilityAddTraits(stage == .button ? .isButton : [])
    }

    // MARK: - The name

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var nameForm: some View {
        VStack(spacing: 0) {
            Text("What should we call you?")
                .font(DoggoTextStyle.headline)
                .foregroundStyle(DoggoColor.ink)
                .lineLimit(1).minimumScaleFactor(0.8)
            Text("It goes on your pack and your posters.")
                .font(DoggoTextStyle.caption)
                .foregroundStyle(DoggoColor.inkMuted)
                .padding(.top, 3)
            TextField("Your name", text: $name)
                .font(DoggoTextStyle.bodySemibold)
                .foregroundStyle(DoggoColor.ink)
                .tint(DoggoColor.marigold)
                .multilineTextAlignment(.center)
                .focused($nameFocused)
                .submitLabel(.go)
                .onSubmit(saveName)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.words)
                .textContentType(.givenName)
                .frame(height: buttonHeight)
                .padding(.horizontal, DoggoSpacing.lg)
                .background(DoggoColor.cardWhite, in: Capsule())
                .overlay { Capsule().strokeBorder(DoggoColor.inputBorder, lineWidth: 2) }
                .padding(.top, 16)
            Spacer(minLength: 0)
            PillButton(title: "Let's go", action: saveName)
                .opacity(trimmedName.isEmpty ? 0.5 : 1)
                .disabled(trimmedName.isEmpty)
                .animation(.snappy, value: trimmedName.isEmpty)
        }
    }

    private func askForName() {
        // Apple and Google may have given us one.
        if name.isEmpty { name = authProvider.suggestedUsername ?? "" }
        withAnimation(.spring(response: 0.55, dampingFraction: 0.86)) { stage = .name }
        nameFocused = true
        EventTracker.shared.screen("onboarding_username")
    }

    /// Nothing else to do on success: `missing` changes, and the scene leaves.
    private func saveName() {
        guard !trimmedName.isEmpty else { return }
        try? authProvider.signUp(username: trimmedName)
    }

    // MARK: - Timeline

    private func runIntro() async {
        if authProvider.didDeleteAccount {
            authProvider.didDeleteAccount = false
            goodbye = "Your account and pack are deleted"
        }
        wallPhase = .landed
        if reduceMotion {
            writeProgress = 1
            fillOpacity = 1
            introFinished()
            return
        }
        try? await Task.sleep(for: .milliseconds(1100))
        guard stage == .start else { return }

        stage = .writing
        withAnimation(.easeInOut(duration: 2)) { writeProgress = 1 }
        try? await Task.sleep(for: .milliseconds(1700))
        guard stage == .writing else { return }

        withAnimation(.easeOut(duration: 0.6)) {
            fillOpacity = 1
            stage = .written
        }
        try? await Task.sleep(for: .milliseconds(1400))
        guard stage == .written else { return }
        introFinished()
    }

    private func introFinished() {
        // Signed in, but the app was closed before a name was given.
        if authProvider.requiresSignIn && missing == .name { return askForName() }
        withAnimation(.spring(response: 0.75, dampingFraction: 0.82)) { stage = .button }
    }

    private func buttonTapped() {
        guard missing == .account else { return askForName() }
        withAnimation(.spring(response: 0.55, dampingFraction: 0.84)) { stage = .signIn }
    }

    /// The cards race away and the Pack, already there underneath, shows.
    private func leave() async {
        guard stage != .leaving else { return }
        let person = authProvider.currentUsername ?? ""
        greeting = stage == .name ? "Hi, \(person)" : "Welcome back, \(person)"
        nameFocused = false
        withAnimation(.spring(response: 0.6, dampingFraction: 0.88)) { stage = .leaving }
        try? await Task.sleep(for: .milliseconds(1000))
        wallPhase = .departed
        if !reduceMotion { try? await Task.sleep(for: .seconds(WelcomeCardWall.departDuration * 0.7)) }
        withAnimation(.easeOut(duration: 0.45)) { isCleared = true }
        try? await Task.sleep(for: .milliseconds(450))
        onFinished()
    }
}

/// The opening for someone already signed in: their own cards fly in and drift
/// for a beat, then race away to show the Pack. Once per launch.
struct LaunchWallOverlay: View {
    var onFinished: () -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: WelcomeWallPhase = .incoming
    @State private var faces = WallFace.placeholders
    @State private var isCleared = false

    var body: some View {
        ZStack {
            LivingBackground().opacity(isCleared ? 0 : 1)
            WelcomeCardWall(phase: phase, faces: faces)
                .ignoresSafeArea()
        }
        .allowsHitTesting(phase != .departed)
        .task {
            if reduceMotion {
                withAnimation(.easeOut(duration: 0.3)) { isCleared = true; phase = .departed }
                try? await Task.sleep(for: .milliseconds(350))
                onFinished()
                return
            }
            var newest = FetchDescriptor<CaughtDog>(sortBy: [SortDescriptor(\.caughtAt, order: .reverse)])
            newest.fetchLimit = 9
            if let dogs = try? modelContext.fetch(newest), !dogs.isEmpty {
                faces = await WallFace.pack(dogs)
                // In place before the flight starts, or the example names
                // fade into the real ones on the way in.
                try? await Task.sleep(for: .milliseconds(50))
            }
            phase = .landed
            try? await Task.sleep(for: .milliseconds(1500))
            phase = .departed
            // Hand off only once the cards have cleared the screen.
            try? await Task.sleep(for: .seconds(WelcomeCardWall.departDuration * 0.8))
            withAnimation(.easeOut(duration: 0.35)) { isCleared = true }
            try? await Task.sleep(for: .milliseconds(400))
            onFinished()
        }
    }
}

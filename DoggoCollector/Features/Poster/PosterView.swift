//
//  PosterView.swift
//  DoggoCollector
//
//  The poster itself — a 540×960 (9:16) canvas, exported at 3× by
//  PosterRenderer. A pure function of its `PosterRenderModel`, so the same view
//  is the editor's poster, the ceremony's poster, and the shared image.
//
//  The ceremony doesn't build a look-alike: it animates THIS view in, band by
//  band, through `reveal`. Every band's entrance (the ground washing up, the
//  hero lifting, polaroids peeling, the kicker and name slamming, chips and
//  cards popping) is a modifier here that's the identity once revealed — so
//  the build-up and the finished poster can never drift apart.
//
//  Layout is absolute (the v2 design is `position:absolute`): each band sits in
//  a fixed ZStack(.topLeading) via `.place`, from the per-purpose `Metrics`.
//  Colours, type and shadows are the v2 design's (poster_maker_design_extract).
//  2026-09-28 layout pass: the top strip shrank from 96 to 40 (the studio
//  hides the status bar, and the phone offsets the poster below the Dynamic
//  Island), the hero grew into the space, the facts block went compact, and
//  photo-led became a trio where no photo hides behind another.
//

import SwiftUI

struct PosterView: View {
    let model: PosterRenderModel
    /// How much of the poster has arrived — the ceremony's build-up. Complete
    /// everywhere else (the editor, thumbnails, the export).
    var reveal: PosterReveal = .complete

    private var p: PosterPurpose { model.purpose }
    private var a: PosterAccent { model.accent }
    private var c: PosterContent { model.content }
    private var r: PosterReveal { reveal }
    private var mx: Metrics { Metrics.for(p) }

    // Canvas
    static let width: CGFloat = 540
    static let height: CGFloat = 960
    private let m: CGFloat = 26   // the shared side margin

    var body: some View {
        ZStack(alignment: .topLeading) {
            ground
                .modifier(WashUp(shown: r.ground, reduce: r.reduceMotion))

            Group {
                cornerBadgeArea
                topRightPaws
            }
            .opacity(r.kicker ? 1 : 0)

            kicker
                .modifier(Slam(shown: r.kicker, reduce: r.reduceMotion))
                .place(m, mx.kickerY, w: Self.width - 2 * m, align: .center)

            subLine

            if model.layout == .photoLed {
                // A trio: the hero mounted on the left, two polaroids stacked on
                // the right — every photo fully visible.
                trio
            } else {
                heroCutout
                cutoutPolaroids
            }

            headline
                .zIndex(3)

            chipRow
                .place(m, mx.chipsY, w: Self.width - 2 * m, align: .center)
                .zIndex(3)

            factsCard
                .modifier(Pop(shown: r.block, reduce: r.reduceMotion))
                .place(m, mx.blockY, w: Self.width - 2 * m, align: .center)

            contactArea
                .modifier(Pop(shown: r.bar, reduce: r.reduceMotion))
                .place(m, mx.contactY, w: Self.width - 2 * m, align: .center)

            Group {
                signature.place(m, mx.footerY, w: Self.width - 2 * m, align: .trailing)
                taglineView.place(m, mx.footerY + 2, w: Self.width - 2 * m, align: .leading)
            }
            .modifier(RiseIn(shown: r.sig))
        }
        .frame(width: Self.width, height: Self.height)
        .clipped()
        .environment(\.colorScheme, .light)
    }

    // MARK: - Metrics

    /// Every band's position, per purpose. The hero band runs from `heroTop`
    /// to `heroBottom`; the chips sit just under it.
    struct Metrics {
        let kickerY: CGFloat
        let subLineY: CGFloat?
        /// Where the name / headline frame starts.
        let headlineY: CGFloat
        let heroTop: CGFloat
        let heroBottom: CGFloat
        /// Photo-led: the trio stops here so the name (Missing) can sit below it.
        let trioBottom: CGFloat
        let chipsY: CGFloat
        let blockY: CGFloat
        let contactY: CGFloat
        let footerY: CGFloat

        var heroHeight: CGFloat { heroBottom - heroTop }
        /// The centre of the hero — where the ceremony's deck gathers.
        var heroCentreY: CGFloat { heroTop + heroHeight / 2 }

        static func `for`(_ p: PosterPurpose) -> Metrics {
            switch p {
            case .missing:
                // Name over the cutout's lower part; below the trio.
                // The chips tuck over the name's foot (its glyphs run ~494–567).
                return Metrics(kickerY: 40, subLineY: 112, headlineY: 452, heroTop: 138, heroBottom: 572,
                               trioBottom: 478, chipsY: 556, blockY: 604, contactY: 806, footerY: 916)
            case .found:
                // The question replaces the name, at the top.
                return Metrics(kickerY: 40, subLineY: nil, headlineY: 106, heroTop: 184, heroBottom: 572,
                               trioBottom: 572, chipsY: 558, blockY: 606, contactY: 800, footerY: 914)
            case .adopt:
                return Metrics(kickerY: 40, subLineY: nil, headlineY: 98, heroTop: 236, heroBottom: 572,
                               trioBottom: 572, chipsY: 558, blockY: 606, contactY: 810, footerY: 918)
            }
        }
    }

    // MARK: - Ground

    private var ground: some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(a.groundGradient)
            // top-left white glow
            RadialGradient(colors: [.white.opacity(0.9), .clear],
                           center: .init(x: 0.22, y: 0.06), startRadius: 0, endRadius: 420)
            // top-right tint glow
            RadialGradient(colors: [p.glowTint.opacity(0.85), .clear],
                           center: .init(x: 0.86, y: 0.30), startRadius: 0, endRadius: 360)
            // corner blob
            Circle()
                .fill(RadialGradient(colors: [p.blobColor.opacity(0.6), .clear],
                                     center: .center, startRadius: 0, endRadius: 150))
                .frame(width: 300, height: 300)
                .offset(x: p.blobLeading ? -70 : 310, y: Self.height - 210)
        }
        .frame(width: Self.width, height: Self.height)
    }

    // MARK: - Corner badge (top-left) + paw marks

    @ViewBuilder
    private var cornerBadgeArea: some View {
        if p == .missing {
            VStack(alignment: .leading, spacing: 8) {
                PosterPaw(color: p.pawMarkColor, width: 20)
                badgeCircle(size: 44, valueSize: 19)
            }
            .place(m, mx.kickerY + 2, w: 60, align: .leading)
        } else {
            badgeCircle(size: 52, valueSize: p == .found ? 17 : 19)
                .place(m, mx.kickerY + 2, w: 60, align: .leading)
        }
    }

    @ViewBuilder
    private func badgeCircle(size: CGFloat, valueSize: CGFloat) -> some View {
        // No value (e.g. Adopt with an unknown age) → no empty circle.
        if !c.badgeValue.trimmingCharacters(in: .whitespaces).isEmpty {
        VStack(spacing: -1) {
            Text(c.badgeValue)
                .font(PosterFont.baloo(valueSize))
                .foregroundStyle(a.deep)
            Text(c.badgeUnit)
                .font(PosterFont.nunito(size == 44 ? 7.5 : 8))
                .tracking(1)
                .foregroundStyle(p.badgeLabel)
        }
        .frame(width: size, height: size)
        .background(p.badgeBg, in: Circle())
        }
    }

    private var topRightPaws: some View {
        VStack(alignment: .trailing, spacing: 8) {
            PosterPaw(color: p.pawMarkColor, width: 22).rotationEffect(.degrees(11))
            PosterPaw(color: p.pawMarkColor, width: 17).rotationEffect(.degrees(-14)).opacity(0.75)
        }
        .place(m, mx.kickerY + 4, w: Self.width - 2 * m, align: .trailing)
    }

    // MARK: - Kicker + sub-line

    private var kicker: some View {
        HStack(spacing: 12) {
            if !c.kickerPrefix.isEmpty {
                Text(c.kickerPrefix)
                    .font(PosterFont.caveat(27))
                    .foregroundStyle(a.deep)
                    .rotationEffect(.degrees(-5))
            }
            Text(c.kickerText)
                .font(PosterFont.baloo(31))
                .tracking(0.9)
                .foregroundStyle(PosterPurpose.cream)
                .padding(.horizontal, 26)
                .padding(.vertical, 7)
                .background { Capsule().fill(a.accent).shadow(color: a.deep.opacity(0.5), radius: 12, y: 8) }
                .rotationEffect(.degrees(-1.5))
        }
    }

    @ViewBuilder
    private var subLine: some View {
        if let y = mx.subLineY, !c.subLine.isEmpty {
            Text(c.subLine)
                .font(PosterFont.nunito(13)).tracking(2.6)
                .foregroundStyle(p.eyebrow)
                .opacity(r.kicker ? 1 : 0)
                .place(m, y, w: Self.width - 2 * m, align: .center)
        }
    }

    // MARK: - Headline / name

    @ViewBuilder
    private var headline: some View {
        switch p {
        case .missing:
            Text(c.name)
                .font(PosterFont.baloo(88))
                .foregroundStyle(a.deep)
                .lineLimit(1).minimumScaleFactor(0.5)
                .creamHalo(a.deep)
                .rotationEffect(.degrees(1))
                .modifier(Slam(shown: r.name, reduce: r.reduceMotion))
                .place(20, mx.headlineY, w: Self.width - 40, align: .center)

        case .found:
            Text(c.headlineQuestion)
                .font(PosterFont.baloo(46))
                .foregroundStyle(a.deep)
                .multilineTextAlignment(.center)
                .creamHalo(a.deep)
                .rotationEffect(.degrees(1))
                .modifier(Slam(shown: r.name, reduce: r.reduceMotion))
                .place(24, mx.headlineY, w: Self.width - 48, align: .center)

        case .adopt:
            // Name and aka placed SEPARATELY (not stacked) — a VStack sized to
            // the aka's ideal width rendered it off-centre and clipped.
            Text(c.name)
                .font(PosterFont.baloo(76))
                .foregroundStyle(a.deep)
                .lineLimit(1).minimumScaleFactor(0.5)
                .creamHalo(a.deep)
                .rotationEffect(.degrees(1))
                .modifier(Slam(shown: r.name, reduce: r.reduceMotion))
                .place(20, mx.headlineY, w: Self.width - 40, align: .center)

            if !c.akaLine.isEmpty {
                // This Caveat face underreports its advance widths, so without
                // `.fixedSize` SwiftUI truncates the line mid-word.
                Text(c.akaLine)
                    .font(PosterFont.caveat(20))
                    .foregroundStyle(a.deep.opacity(0.85))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: true, vertical: false)
                    .opacity(r.name ? 1 : 0)
                    .place(20, mx.headlineY + 100, w: Self.width - 40, align: .center)
            }
        }
    }

    // MARK: - Hero: the cutout

    private let cutoutWidth: CGFloat = 460

    private var heroCutout: some View {
        ZStack {
            // soft white bloom behind the cutout
            Ellipse()
                .fill(RadialGradient(colors: [.white.opacity(0.92), p.glowTint.opacity(0.5), .clear],
                                     center: .center, startRadius: 0, endRadius: 240))
                .frame(width: cutoutWidth, height: mx.heroHeight)
            heroImage
                .frame(width: cutoutWidth, height: mx.heroHeight)
                .clipShape(RoundedRectangle(cornerRadius: 28))
                .mask(
                    LinearGradient(stops: [
                        .init(color: .black, location: 0),
                        .init(color: .black, location: 0.82),
                        .init(color: .black.opacity(0.35), location: 0.94),
                        .init(color: .clear, location: 1)
                    ], startPoint: .top, endPoint: .bottom)
                )
                .shadow(color: a.deep.opacity(0.3), radius: 14, y: 15)
        }
        .frame(width: cutoutWidth, height: mx.heroHeight)
        .modifier(HeroLift(shown: r.hero, reduce: r.reduceMotion))
        .place((Self.width - cutoutWidth) / 2, mx.heroTop, w: cutoutWidth, align: .center)
    }

    @ViewBuilder
    private var heroImage: some View {
        if let hero = model.hero {
            Image(uiImage: hero)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        } else {
            placeholder(radius: 28)
        }
    }

    /// Over a cutout the two polaroids flank it, in front, as designed.
    private var cutoutPolaroids: some View {
        let top = mx.heroTop + 128
        let pw: CGFloat = 150
        return ZStack(alignment: .topLeading) {
            polaroid(model.polaroids.first ?? nil, inner: CGSize(width: 132, height: 150))
                .modifier(Peel(shown: r.peelL, dx: 96, dy: -150, angle: -7, reduce: r.reduceMotion))
                .place(16, top, w: pw, align: .leading)
            polaroid(model.polaroids.count > 1 ? model.polaroids[1] : nil, inner: CGSize(width: 132, height: 150))
                .modifier(Peel(shown: r.peelR, dx: -96, dy: -164, angle: 6.5, reduce: r.reduceMotion))
                .place(Self.width - 16 - pw, top + 22, w: pw, align: .trailing)
        }
    }

    // MARK: - Hero: the photo-led trio

    /// The hero mounted on the left, two polaroids stacked on the right — laid
    /// out from the hero band, centred as a group.
    private struct TrioFrames {
        let hero: CGRect
        let top: CGRect
        let bottom: CGRect
    }

    private var trioFrames: TrioFrames { Self.trioFrames(mx) }

    /// Where the hero sits on the poster — the ceremony gathers its deck here
    /// so the dog lifts out of exactly the spot it lands in.
    static func heroCentre(_ p: PosterPurpose, layout: PosterLayout) -> CGPoint {
        let mx = Metrics.for(p)
        if layout == .photoLed {
            let f = trioFrames(mx).hero
            return CGPoint(x: f.midX, y: f.midY)
        }
        return CGPoint(x: width / 2, y: mx.heroCentreY)
    }

    private static func trioFrames(_ mx: Metrics) -> TrioFrames {
        let bandTop = mx.heroTop
        let height = mx.trioBottom - bandTop
        let gap: CGFloat = 16
        let heroW = min(height * 0.8, 300)
        let polW: CGFloat = 170
        let groupW = heroW + gap + polW
        let x0 = (width - groupW) / 2
        let polH = height * 0.56
        return TrioFrames(
            hero: CGRect(x: x0, y: bandTop, width: heroW, height: height),
            top: CGRect(x: x0 + heroW + gap, y: bandTop - 4, width: polW, height: polH),
            bottom: CGRect(x: x0 + heroW + gap, y: bandTop + height - polH + 4, width: polW, height: polH))
    }

    private var trio: some View {
        let f = trioFrames
        return ZStack(alignment: .topLeading) {
            mountedHero(size: f.hero.size)
                .rotationEffect(.degrees(-2))
                .modifier(HeroLift(shown: r.hero, reduce: r.reduceMotion))
                .place(f.hero.minX, f.hero.minY, w: f.hero.width, align: .leading)
            polaroid(model.polaroids.first ?? nil,
                     inner: CGSize(width: f.top.width - 18, height: f.top.height - 31))
                .modifier(Peel(shown: r.peelL, dx: -110, dy: 60, angle: 5, reduce: r.reduceMotion))
                .place(f.top.minX, f.top.minY, w: f.top.width, align: .leading)
            polaroid(model.polaroids.count > 1 ? model.polaroids[1] : nil,
                     inner: CGSize(width: f.bottom.width - 18, height: f.bottom.height - 31))
                .modifier(Peel(shown: r.peelR, dx: -110, dy: -60, angle: -4, reduce: r.reduceMotion))
                .place(f.bottom.minX, f.bottom.minY, w: f.bottom.width, align: .leading)
        }
    }

    /// The hero photo in a white mount with a slightly deeper bottom lip.
    private func mountedHero(size: CGSize) -> some View {
        let pad: CGFloat = 10
        let lip: CGFloat = 16
        return Group {
            if let hero = model.hero {
                Color.clear.overlay { Image(uiImage: hero).resizable().scaledToFill() }.clipped()
            } else {
                placeholder(radius: 16)
            }
        }
        .frame(width: size.width - 2 * pad, height: size.height - pad - lip)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(EdgeInsets(top: pad, leading: pad, bottom: lip, trailing: pad))
        .background { lifted(RoundedRectangle(cornerRadius: 24, style: .continuous), 0.32, radius: 16, y: 13) }
    }

    private func polaroid(_ image: UIImage?, inner: CGSize) -> some View {
        Group {
            if let image {
                Color.clear.overlay { Image(uiImage: image).resizable().scaledToFill() }.clipped()
            } else {
                Rectangle().fill(a.tint)
            }
        }
        .frame(width: inner.width, height: inner.height)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .padding(EdgeInsets(top: 9, leading: 9, bottom: 22, trailing: 9))
        .background { lifted(RoundedRectangle(cornerRadius: 18), 0.4, radius: 13, y: 11) }
    }

    private func placeholder(radius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: radius)
            .fill(LinearGradient(colors: [.white.opacity(0.55), a.tint.opacity(0.5)],
                                 startPoint: .top, endPoint: .bottom))
            .overlay(
                Image(systemName: "pawprint.fill")
                    .font(.system(size: 60))
                    .foregroundStyle(a.accent.opacity(0.25))
            )
    }

    // MARK: - Trait chips

    /// One line always: long tags shrink the whole row together, so they
    /// never wrap into the card below or end up different sizes.
    private var chipRow: some View {
        ViewThatFits(in: .horizontal) {
            chips(size: 13.5).fixedSize()
            chips(size: 12).fixedSize()
            chips(size: 10.5).fixedSize()
            chips(size: 9.5)
        }
    }

    private func chips(size: CGFloat) -> some View {
        HStack(spacing: 9) {
            ForEach(Array(model.chips.enumerated()), id: \.offset) { i, text in
                Text(text)
                    .font(PosterFont.nunito(size)).tracking(0.4)
                    .lineLimit(1)
                    .foregroundStyle(chipIsAccent(i) ? PosterPurpose.cream : a.deep)
                    .padding(.horizontal, size * 1.26).padding(.vertical, 8)
                    .background { chipBackground(accentFilled: chipIsAccent(i)) }
                    .modifier(Pop(shown: r.chips.indices.contains(i) ? r.chips[i] : r.chips.allSatisfy { $0 },
                                  reduce: r.reduceMotion))
            }
        }
    }

    /// A frosted-glass chip — translucent fills rather than a real
    /// `.glassEffect`, because ImageRenderer can't capture live glass.
    @ViewBuilder
    private func chipBackground(accentFilled: Bool) -> some View {
        if accentFilled {
            Capsule().fill(a.accent)
        } else {
            Capsule()
                .fill(.white.opacity(0.45))
                .overlay(
                    Capsule().fill(
                        LinearGradient(colors: [.white.opacity(0.5), .white.opacity(0.05)],
                                       startPoint: .top, endPoint: .bottom))
                )
                .overlay(Capsule().strokeBorder(.white.opacity(0.6), lineWidth: 1))
                .shadow(color: a.deep.opacity(0.12), radius: 4, y: 2)
        }
    }

    /// One chip may be accent-filled to highlight a key trait (Found's collar,
    /// Adopt's behavioural), matching the poster files.
    private func chipIsAccent(_ index: Int) -> Bool {
        (p == .found || p == .adopt) && index == 2 && model.chips.count >= 3
    }

    // MARK: - The facts card

    /// When and where side by side — each an icon, a label and its value —
    /// then one line of what to look for. The v2 design's two-tier block,
    /// pared down to about two-thirds of the height.
    private var factsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 0) {
                fact(icon: leftIcon, label: c.blockLeftLabel, value: c.blockLeftBig,
                     small: c.blockLeftSmall, emphasised: !c.blockBigOnRight)
                    .frame(maxWidth: .infinity, alignment: .leading)
                RoundedRectangle(cornerRadius: 1).fill(a.tint)
                    .frame(width: 2).frame(maxHeight: .infinity)
                    .padding(.horizontal, 12)
                fact(icon: "mappin.and.ellipse", label: c.blockRightLabel,
                     value: c.blockRightValue.isEmpty ? "Tap to add" : c.blockRightValue,
                     small: c.blockRightSmall, emphasised: c.blockBigOnRight)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            // Bound the row to its tallest column so the divider doesn't
            // stretch to the whole canvas.
            .fixedSize(horizontal: false, vertical: true)

            factsBottom
        }
        .padding(EdgeInsets(top: 14, leading: 14, bottom: 14, trailing: 14))
        .background { lifted(RoundedRectangle(cornerRadius: 26, style: .continuous), 0.36, radius: 16, y: 12) }
    }

    /// A white card with its shadow. The shadow belongs to the card's shape
    /// alone: put on the whole card, SwiftUI also gives one to every word and
    /// photo inside it, which smudges the white.
    private func lifted(_ shape: some Shape, _ opacity: Double, radius: CGFloat, y: CGFloat) -> some View {
        shape.fill(.white).shadow(color: a.deep.opacity(opacity), radius: radius, y: y)
    }

    private var leftIcon: String {
        switch p {
        case .missing, .found: return "calendar"
        case .adopt: return "house.fill"
        }
    }

    private func iconBadge(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(a.deep)
            .frame(width: 30, height: 30)
            .background(a.tint, in: Circle())
    }

    private func eyebrow(_ t: String) -> some View {
        Text(t).font(PosterFont.nunito(9.5)).tracking(1.6).foregroundStyle(p.eyebrow)
    }

    /// One fact. The emphasised one (the date, or Adopt's city) is big and in
    /// the accent; the other reads as plain ink.
    private func fact(icon: String, label: String, value: String, small: String, emphasised: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            iconBadge(icon)
            VStack(alignment: .leading, spacing: 0) {
                eyebrow(label)
                Text(value)
                    .font(PosterFont.baloo(emphasised ? 27 : 19))
                    .foregroundStyle(emphasised ? a.accent : PosterPurpose.ink)
                    .lineLimit(2).minimumScaleFactor(0.7)
                if !small.isEmpty {
                    Text(small)
                        .font(PosterFont.nunito(11.5, weight: .extraBold))
                        .foregroundStyle(Color(hex: 0x7A5B49))
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
            }
        }
    }

    @ViewBuilder
    private var factsBottom: some View {
        switch c.blockBottomStyle {
        case .none:
            EmptyView()
        // Nothing known about their health yet: no row, not an empty one.
        case .textChip where p == .adopt && c.blockBottomText.isEmpty && c.blockBottomChip.isEmpty:
            EmptyView()
        case .checkPill:
            HStack(spacing: 10) {
                Image(systemName: "checkmark")
                    .font(.system(size: 13, weight: .black)).foregroundStyle(.white)
                    .frame(width: 30, height: 30).background(a.accent, in: Circle())
                Text(c.blockBottomText).font(PosterFont.baloo(18)).foregroundStyle(a.deep)
                    .lineLimit(1).minimumScaleFactor(0.6)
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(a.tint.opacity(0.6), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        case .textChip:
            // Room for two full lines — a description is what finds the dog.
            HStack(alignment: .center, spacing: 10) {
                iconBadge(p == .adopt ? "heart.fill" : "eye.fill")
                // Two lines' height always, a short line centred in it, so the
                // card never changes height as someone types.
                Text(c.blockBottomText).font(PosterFont.baloo(18)).foregroundStyle(PosterPurpose.ink)
                    .contentTransition(.interpolate)
                    .lineSpacing(-2)
                    .lineLimit(2).minimumScaleFactor(0.75)
                    .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                if !c.blockBottomChip.isEmpty {
                    Text(c.blockBottomChip)
                        .font(PosterFont.nunito(12)).foregroundStyle(bottomChipFg)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(bottomChipBg, in: Capsule())
                        .fixedSize()
                }
            }
            .padding(.top, 12)
            .overlay(alignment: .top) {
                Rectangle().fill(a.tint.opacity(0.6)).frame(height: 1.5)
            }
        }
    }

    // Adopt's "all clear" is a green chip; Missing's "no collar" uses the tint.
    private var bottomChipBg: Color { p == .adopt ? Color(hex: 0xE7F5E4) : a.tint }
    private var bottomChipFg: Color { p == .adopt ? Color(hex: 0x417F46) : a.deep }

    // MARK: - Contact bar

    @ViewBuilder
    private var contactArea: some View {
        if model.numberVisible {
            HStack(alignment: .center, spacing: 14) {
                Text(c.contactLabel)
                    .font(PosterFont.nunito(11.5)).tracking(1.4).lineSpacing(2)
                    .foregroundStyle(a.tint)
                    .fixedSize()
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(c.phone.isEmpty ? "Add your number" : c.phone)
                        .font(PosterFont.baloo(c.phone.isEmpty ? 22 : 31))
                        .foregroundStyle(c.phone.isEmpty ? PosterPurpose.cream.opacity(0.6) : PosterPurpose.cream)
                        .monospacedDigit()
                    if !c.contactCaption.isEmpty {
                        Text(c.contactCaption)
                            .font(PosterFont.nunito(11.5, weight: .bold))
                            .foregroundStyle(PosterPurpose.cream.opacity(0.78))
                    }
                }
            }
            .padding(.horizontal, 24).padding(.vertical, 14)
            .background {
                RoundedRectangle(cornerRadius: 32).fill(a.deep)
                    .shadow(color: a.deep.opacity(0.7), radius: 15, y: 12)
            }
        } else {
            HStack(spacing: 16) {
                Image(systemName: "bubble.left.and.bubble.right.fill")
                    .font(.system(size: 30)).foregroundStyle(PosterPurpose.cream)
                    .frame(width: 52, height: 52)
                VStack(alignment: .leading, spacing: 2) {
                    Text("REPLY TO THIS POST").font(PosterFont.nunito(11.5)).tracking(1.4).foregroundStyle(a.tint)
                    Text("Message whoever shared it").font(PosterFont.baloo(20)).foregroundStyle(PosterPurpose.cream)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
            .background(a.deep, in: RoundedRectangle(cornerRadius: 32))
        }
    }

    // MARK: - Signature + tagline (the bottom corners)

    private var signature: some View {
        HStack(spacing: 7) {
            PosterPaw(color: p.sigPaw, width: 16)
            Text("MADE WITH MYDOGGOS")
                .font(PosterFont.nunito(9.5)).tracking(1)
                .foregroundStyle(p.eyebrow)
        }
    }

    private var taglineView: some View {
        Text(p.tagline)
            .font(PosterFont.nunito(9.5)).tracking(1)
            .foregroundStyle(p.taglineColor)
    }
}

// MARK: - Reveal

/// How much of the poster has arrived. Every flag is one band; the ceremony
/// flips them forward one at a time (monotonic — nothing ever un-reveals).
struct PosterReveal: Equatable {
    var ground = true
    var hero = true
    var peelL = true
    var peelR = true
    var kicker = true
    var name = true
    var chips = [true, true, true]
    var block = true
    var bar = true
    var sig = true
    /// Reduce Motion: bands fade in place — no scale, lift or travel.
    var reduceMotion = false

    static let complete = PosterReveal()
    static func hidden(reduceMotion: Bool) -> PosterReveal {
        PosterReveal(ground: false, hero: false, peelL: false, peelR: false, kicker: false, name: false,
                     chips: [false, false, false], block: false, bar: false, sig: false,
                     reduceMotion: reduceMotion)
    }
}

// MARK: - Entrance modifiers (identity once shown)

/// washUp: the ground floods up from the bottom (scaleY 0→1, opacity .4→1).
private struct WashUp: ViewModifier {
    let shown: Bool
    let reduce: Bool
    func body(content: Content) -> some View {
        content
            .scaleEffect(x: 1, y: shown || reduce ? 1 : 0.001, anchor: .bottom)
            .opacity(shown ? 1 : 0)
    }
}

/// heroLift: translateY 46→0, scale .8→1, blur 9→0.
private struct HeroLift: ViewModifier {
    let shown: Bool
    let reduce: Bool
    func body(content: Content) -> some View {
        content
            .blur(radius: shown || reduce ? 0 : 9)
            .scaleEffect(shown || reduce ? 1 : 0.8)
            .offset(y: shown || reduce ? 0 : 46)
            .opacity(shown ? 1 : 0)
    }
}

/// peel: from (dx, dy) and scale .5 to rest, turning to its final angle.
private struct Peel: ViewModifier {
    let shown: Bool
    let dx: CGFloat
    let dy: CGFloat
    let angle: Double
    let reduce: Bool
    func body(content: Content) -> some View {
        content
            .rotationEffect(.degrees(shown || reduce ? angle : 0))
            .scaleEffect(shown || reduce ? 1 : 0.5)
            .offset(x: shown || reduce ? 0 : dx, y: shown || reduce ? 0 : dy)
            .opacity(shown ? 1 : 0)
    }
}

/// slam: scale 1.7→1 (the spring supplies the overshoot).
private struct Slam: ViewModifier {
    let shown: Bool
    let reduce: Bool
    func body(content: Content) -> some View {
        content
            .scaleEffect(shown || reduce ? 1 : 1.7)
            .opacity(shown ? 1 : 0)
    }
}

/// pop: scale .7→1 (spring overshoots) + translateY 8→0.
private struct Pop: ViewModifier {
    let shown: Bool
    let reduce: Bool
    func body(content: Content) -> some View {
        content
            .scaleEffect(shown || reduce ? 1 : 0.7)
            .offset(y: shown || reduce ? 0 : 8)
            .opacity(shown ? 1 : 0)
    }
}

/// riseIn: translateY 10→0 + fade.
private struct RiseIn: ViewModifier {
    let shown: Bool
    func body(content: Content) -> some View {
        content
            .offset(y: shown ? 0 : 10)
            .opacity(shown ? 1 : 0)
    }
}

// MARK: - Helpers

private extension View {
    /// Absolute placement inside a fixed ZStack(.topLeading): a `w`-wide frame
    /// (content aligned by `align`) whose top-leading is offset to (x, y).
    func place(_ x: CGFloat, _ y: CGFloat, w: CGFloat, align: Alignment = .center) -> some View {
        self.frame(width: w, alignment: align).offset(x: x, y: y)
    }

    /// The design's 6px cream halo — a soft cream text-shadow, not a hard drop.
    func creamHalo(_ deep: Color) -> some View {
        self
            .shadow(color: PosterPurpose.cream, radius: 0, y: 3)
            .shadow(color: deep.opacity(0.26), radius: 11, y: 10)
    }
}

/// The five-ellipse paw, drawn in its 22×20 base space and scaled to `width`.
struct PosterPaw: View {
    let color: Color
    let width: CGFloat
    private var s: CGFloat { width / 22 }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ellipse(0, 4, 6, 8.5, -22)
            ellipse(5.8, 0, 6, 9, -7)
            ellipse(12.2, 0, 6, 9, 7)
            ellipse(17.5, 4, 6, 8.5, 22)
            ellipse(4.5, 10, 13, 10, 0)   // pad
        }
        .frame(width: 22 * s, height: 20 * s, alignment: .topLeading)
    }

    private func ellipse(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ rot: Double) -> some View {
        Ellipse().fill(color)
            .frame(width: w * s, height: h * s)
            .rotationEffect(.degrees(rot))
            .offset(x: x * s, y: y * s)
    }
}

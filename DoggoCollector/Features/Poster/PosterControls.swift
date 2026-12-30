//
//  PosterControls.swift
//  DoggoCollector
//
//  The pieces every poster editing surface shares — the phone's edit bar and
//  sheets, the Duo tool column's crown drums, and the Duo studio panel — so
//  the three can never disagree about what a field is called, which layouts
//  exist, or what a colour choice looks like.
//

import SwiftUI

// MARK: - The images a poster renders from

/// The resolved pictures for one poster: the Vision cutout (when there's a
/// confident one), the raw hero photo, and the two polaroids. Keeping both
/// hero forms lets the layout switch honestly — photo-led shows the photo,
/// the hero layouts show the cutout — instead of forcing one image into both.
struct PosterImages {
    var cutout: UIImage?
    var photo: UIImage?
    var polaroids: [UIImage?] = []

    /// A cutout layout only makes sense with a cutout.
    var layoutChoices: [PosterLayout] { cutout == nil ? [.photoLed] : [.heroCentred, .photoLed] }

    func effectiveLayout(_ layout: PosterLayout) -> PosterLayout {
        guard cutout != nil else { return .photoLed }
        // heroRight renders identically to heroCentred; treat them as one.
        return layout == .heroRight ? .heroCentred : layout
    }

    func model(for poster: Poster, layout: PosterLayout? = nil, accentIndex: Int? = nil) -> PosterRenderModel {
        model(purpose: poster.purpose, accentIndex: accentIndex ?? poster.accentIndex,
              layout: layout ?? poster.layout, content: poster.content,
              chips: poster.visibleChips.map(\.text), numberVisible: poster.numberVisible)
    }

    /// A poster from loose parts — the pre-flight's purpose previews, which
    /// exist before any `Poster` does.
    func model(purpose: PosterPurpose, accentIndex: Int = 0, layout: PosterLayout = .heroCentred,
               content: PosterContent, chips: [String], numberVisible: Bool = true) -> PosterRenderModel {
        let chosen = effectiveLayout(layout)
        return PosterRenderModel(
            purpose: purpose,
            accent: purpose.accent(accentIndex),
            layout: chosen,
            content: content,
            chips: chips,
            hero: chosen == .photoLed ? (photo ?? cutout) : cutout,
            polaroids: polaroids,
            numberVisible: numberVisible)
    }
}

extension PosterLayout {
    var title: String {
        switch self {
        case .heroCentred, .heroRight: return "Cut-out"
        case .photoLed: return "Photo"
        }
    }
}

// MARK: - The editable fields

/// One editable string on the poster. The per-purpose list is the single
/// source for the phone's details sheet and the Duo studio panel.
struct PosterField: Identifiable {
    let section: String
    let label: String
    let keyPath: WritableKeyPath<PosterContent, String>
    var isPhone = false
    var id: String { section + label }

    static func fields(for poster: Poster) -> [PosterField] {
        let c = poster.content
        let purpose = poster.purpose
        var out: [PosterField] = []
        // First: it's the one thing the app can't fill in.
        out.append(.init(section: "Contact", label: "Phone number", keyPath: \.phone, isPhone: true))
        out.append(.init(section: "Contact", label: "Caption", keyPath: \.contactCaption))
        if purpose != .found { out.append(.init(section: "Dog", label: "Name", keyPath: \.name)) }
        if purpose == .adopt { out.append(.init(section: "Dog", label: "Aka line", keyPath: \.akaLine)) }

        let about: String
        switch purpose {
        case .missing: about = "Last seen"
        case .found: about = "Found"
        case .adopt: about = "About"
        }
        out.append(.init(section: about, label: c.blockLeftLabel.capitalizedFirst, keyPath: \.blockLeftBig))
        if !c.blockLeftSmall.isEmpty || purpose != .adopt {
            out.append(.init(section: about, label: "Time", keyPath: \.blockLeftSmall))
        }
        out.append(.init(section: about, label: c.blockRightLabel.capitalizedFirst, keyPath: \.blockRightValue))
        if purpose == .adopt { out.append(.init(section: about, label: "City note", keyPath: \.blockRightSmall)) }

        out.append(.init(section: "What to say", label: "Main line", keyPath: \.blockBottomText))
        if c.blockBottomStyle == .textChip {
            out.append(.init(section: "What to say", label: purpose == .missing ? "Collar" : "Extra note", keyPath: \.blockBottomChip))
        }
        out.append(.init(section: "What to say", label: "Badge", keyPath: \.badgeValue))
        out.append(.init(section: "What to say", label: "Unit", keyPath: \.badgeUnit))

        return out
    }

    /// Fields grouped by section, in order.
    static func sections(for poster: Poster) -> [(title: String, fields: [PosterField])] {
        var result: [(title: String, fields: [PosterField])] = []
        for field in fields(for: poster) {
            if let i = result.firstIndex(where: { $0.title == field.section }) {
                result[i].fields.append(field)
            } else {
                result.append((field.section, [field]))
            }
        }
        return result
    }
}

extension Poster {
    /// A binding to one string inside the JSON-backed content.
    func binding(_ keyPath: WritableKeyPath<PosterContent, String>) -> Binding<String> {
        Binding(get: { self.content[keyPath: keyPath] },
                set: { value in
                    var c = self.content
                    c[keyPath: keyPath] = value
                    self.content = c
                })
    }

}

// MARK: - Tags

/// The tags under the photo ("Pug · Male", "Small build"). The app fills them
/// in, and size and coat length come from the breed, so one wrong breed can
/// make all of them wrong: the owner can reword, remove or replace any of them.
struct PosterTagsSection: View {
    @Bindable var poster: Poster
    @FocusState private var focused: UUID?

    /// Three tags this long still fit side by side without being cut off.
    private static let longestTag = 22

    private var shown: [PosterChip] { poster.chips.filter(\.enabled) }
    private var spare: [PosterChip] { poster.chips.filter { !$0.enabled && !$0.isBlank } }
    private var hasRoom: Bool { shown.count < Poster.tagLimit }

    var body: some View {
        Section {
            ForEach(Array(shown.enumerated()), id: \.element.id) { i, tag in
                HStack(spacing: 10) {
                    TextField("e.g. White paws", text: text(of: tag.id))
                        .font(DoggoTextStyle.bodyRegular)
                        .autocorrectionDisabled()   // breeds
                        .focused($focused, equals: tag.id)
                        .submitLabel(.done)
                        .onChange(of: tag.text) { old, new in
                            // The app's own can be longer ("Greater Swiss
                            // Mountain Dog"); those may only get shorter.
                            let longest = max(old.count, Self.longestTag)
                            if new.count > longest { change(tag.id) { $0.text = String(new.prefix(longest)) } }
                        }
                        .accessibilityLabel("Tag \(i + 1)")
                    Button { remove(tag.id) } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(DoggoColor.inkMuted.opacity(0.6))
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Remove tag \(i + 1)")
                }
            }
            if hasRoom {
                ForEach(spare) { tag in
                    Button { show(tag.id) } label: { Label(tag.text, systemImage: "plus") }
                }
                Button(action: addBlank) { Label("Write your own", systemImage: "plus") }
            }
        } header: {
            Text("Tags under the photo")
        } footer: {
            Text("These change this poster only. If the breed is wrong, also fix it on the dog\u{2019}s page: tap \u{2022}\u{2022}\u{2022}, then Edit breed.")
        }
        .tint(DoggoColor.marigoldDark)
    }

    private func text(of id: UUID) -> Binding<String> {
        Binding(get: { poster.chips.first { $0.id == id }?.text ?? "" },
                set: { new in change(id) { $0.text = new } })
    }

    private func change(_ id: UUID, _ edit: (inout PosterChip) -> Void) {
        var chips = poster.chips
        guard let i = chips.firstIndex(where: { $0.id == id }) else { return }
        edit(&chips[i])
        poster.chips = chips
    }

    /// Removed tags stay on offer below, in case that was a slip.
    private func remove(_ id: UUID) {
        withAnimation(.snappy) { change(id) { $0.enabled = false } }
    }

    private func show(_ id: UUID) {
        withAnimation(.snappy) {
            var chips = poster.chips
            guard let i = chips.firstIndex(where: { $0.id == id }) else { return }
            var tag = chips.remove(at: i)
            tag.enabled = true
            chips.append(tag)
            poster.chips = chips
        }
    }

    private func addBlank() {
        let tag = PosterChip(text: "", enabled: true, confidence: 1)
        withAnimation(.snappy) { poster.chips.append(tag) }
        focused = tag.id
    }
}

// MARK: - What the photos suggest

/// Things the app may have seen in the photos but won't print by itself. A tap
/// adds one to the LOOK FOR line; another tap takes it out.
struct PosterSuggestionChips: View {
    @Bindable var poster: Poster

    private var suggestions: [String] { poster.content.reading?.suggestions ?? [] }

    var body: some View {
        if !suggestions.isEmpty {
            VStack(alignment: .leading, spacing: 9) {
                Text("Did we see these right? Tap the ones that fit.")
                    .font(DoggoTextStyle.caption).foregroundStyle(DoggoColor.inkMuted)
                FlowLayout(spacing: 8) {
                    ForEach(suggestions, id: \.self) { phrase in chip(phrase) }
                }
            }
            .sensoryFeedback(.selection, trigger: poster.content.openSuggestions.count)
        }
    }

    private func chip(_ phrase: String) -> some View {
        let added = poster.content.mentions(phrase)
        return Button {
            withAnimation(.snappy) {
                var content = poster.content
                content.toggle(phrase)
                poster.content = content
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: added ? "checkmark" : "plus")
                    .font(.system(size: 11, weight: .bold))
                    .contentTransition(.symbolEffect(.replace))
                Text(phrase.capitalizedFirstOnly)
            }
            .font(DoggoFont.body(14, weight: .semibold))
            .foregroundStyle(DoggoColor.ink)
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(added ? DoggoColor.marigold : DoggoColor.cardWhite, in: Capsule())
            .overlay { Capsule().strokeBorder(added ? .clear : DoggoColor.inputBorder, lineWidth: 1.5) }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(added ? .isSelected : [])
    }
}

extension String {
    var capitalizedFirst: String {
        guard let f = first else { return self }
        return f.uppercased() + dropFirst().lowercased()
    }
}

// MARK: - Faces

/// A tiny abstract poster in one accent — its ground, the kicker pill, the
/// hero bloom, the contact bar — so a colour choice reads as "your poster in
/// this colour", not a bare swatch.
struct PosterAccentGlyph: View {
    let accent: PosterAccent

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack {
                RoundedRectangle(cornerRadius: min(w, h) * 0.16, style: .continuous)
                    .fill(accent.groundGradient)
                VStack(spacing: h * 0.07) {
                    Capsule().fill(accent.accent)
                        .frame(width: w * 0.56, height: h * 0.12)
                        .rotationEffect(.degrees(-2))
                    Circle().fill(.white.opacity(0.9))
                        .frame(width: min(w * 0.42, h * 0.3))
                    Spacer(minLength: 0)
                    RoundedRectangle(cornerRadius: h * 0.06, style: .continuous).fill(accent.deep)
                        .frame(width: w * 0.74, height: h * 0.13)
                }
                .padding(.vertical, h * 0.1)
            }
        }
    }
}

/// A live miniature of the real poster — vector, so it's cheap.
struct PosterThumbnail: View {
    let model: PosterRenderModel

    var body: some View {
        GeometryReader { g in
            let aspect = PosterView.width / PosterView.height
            let width = min(g.size.width, g.size.height * aspect)
            let scale = width / PosterView.width
            PosterView(model: model)
                .frame(width: PosterView.width, height: PosterView.height)
                .scaleEffect(scale, anchor: .topLeading)
                .frame(width: width, height: width / aspect, alignment: .topLeading)
                .clipShape(RoundedRectangle(cornerRadius: width * 0.085, style: .continuous))
                .frame(width: g.size.width, height: g.size.height)
        }
        .allowsHitTesting(false)
    }
}

/// One gallery photo, filled into whatever frame it's given.
struct PosterPhotoFace: View {
    let photo: DogPhoto

    var body: some View {
        Color.clear.overlay {
            if let img = PhotoDecoder.image(from: photo.imageData, size: .tile, cacheKey: photo.id.uuidString) {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                PolkaDotPlaceholder(seed: photo.id.hashValue)
            }
        }
        .clipped()
    }
}

//
//  PosterEditView.swift
//  DoggoCollector
//
//  The finished-poster state — the real poster with the edit bar overlaid at
//  the bottom (Edit details / Layout / Colour / Number / Add a line) and
//  Share / Replay. The poster is the form: every accent, layout and field is
//  curated so a guardian cannot produce an unreadable poster (spec §11).
//  Editing mutates the persisted `Poster`; the poster re-renders live.
//  On iPhone Duo the poster is a card fitted to its PosterStage and the
//  controls sit beside it (PosterToolColumn / PosterStudioPanel).
//

import SwiftUI

struct PosterEditView: View {
    @Bindable var poster: Poster
    let images: PosterImages
    let photos: [DogPhoto]
    let stage: PosterStage
    let dogName: String
    /// The photos are still being read; what they show lands when it's done.
    let isReadingPhotos: Bool
    var onShare: () -> Void
    var onClose: () -> Void
    var onPickHero: (UUID) -> Void

    @State private var sheet: EditSheet?
    @State private var showChrome = false
    /// The Duo tool column's open crown drum, if any.
    @State private var drumTool: PosterDrumTool?

    @State private var askForDescription = false
    @State private var askForNumber = false

    enum EditSheet: Int, Identifiable { case details, colour, layout, addLine, hero, lookFor; var id: Int { rawValue } }

    private var model: PosterRenderModel { images.model(for: poster) }

    private let tools: [(String, EditSheet?)] = [
        ("Edit details", .details), ("Layout", .layout), ("Colour", .colour),
        ("Hero photo", .hero), ("Add a line", .addLine)
    ]

    var body: some View {
        Group {
            if stage.isStudioLayout { cardBody } else { phoneBody }
        }
        .sheet(item: $sheet) { which in
            sheetContent(which)
                .presentationDetents(which == .details ? [.large] : [.medium])
                .presentationDragIndicator(.visible)
        }
        .onAppear {
            withAnimation(.spring(response: 0.5, dampingFraction: 0.82).delay(0.05)) {
                showChrome = true
            }
        }
        .alert("Add your phone number?", isPresented: $askForNumber) {
            Button("Add number") { sheet = .details }
            Button("Share without a number") {
                poster.numberVisible = false
                onShare()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("People need a way to reach you. Without a number, the poster asks them to message whoever shared it.")
        }
        .alert("Add what to look for?", isPresented: $askForDescription) {
            Button("Add description") { sheet = .lookFor }
            Button("Share anyway", role: .cancel) { onShare() }
        } message: {
            Text("Coat colour, markings, a collar — a description is what helps people spot \(poster.content.name.isEmpty ? "them" : poster.content.name).")
        }
    }

    /// A poster nobody can answer is no use, so ask before one goes out still
    /// saying "Add your number". And when the photos don't agree on what the dog
    /// looks like, a Missing poster's LOOK FOR line stays blank: ask about that too.
    private func requestShare() {
        let lookFor = poster.content.blockBottomText.trimmingCharacters(in: .whitespacesAndNewlines)
        let phone = poster.content.phone.trimmingCharacters(in: .whitespacesAndNewlines)
        if poster.numberVisible && phone.isEmpty {
            askForNumber = true
        } else if poster.purpose == .missing && lookFor.isEmpty {
            askForDescription = true
        } else {
            onShare()
        }
    }

    // MARK: - Phone (full-bleed, unchanged)

    private var phoneBody: some View {
        ZStack(alignment: .topLeading) {
            // The poster's own ground fills the screen, so the strips above and
            // below the full-bleed poster read as one surface with it.
            PosterPhoneBackdrop(accent: model.accent, posterRect: stage.posterRect)

            // Exactly where the ceremony built it.
            PosterCard(stage: stage, accent: model.accent) {
                PosterView(model: model)
            }

            // Only the chrome animates in — the edit bar rises. Close rides in
            // the bar beside Share, so nothing covers the poster.
            VStack {
                Spacer(minLength: 0)
                if showChrome {
                    editBar
                        // The studio lays out in screen coordinates: clear the
                        // home indicator explicitly.
                        .padding(.bottom, stage.insets.bottom)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .frame(width: stage.screen.width, height: stage.screen.height)
        }
        .ignoresSafeArea(.container)
    }

    // MARK: - iPhone Duo (the poster as a card, controls beside it)

    private var cardBody: some View {
        ZStack(alignment: .topLeading) {
            PosterStageBackdrop(accent: model.accent)

            // Exactly where the ceremony built it.
            PosterCard(stage: stage, accent: model.accent) {
                PosterView(model: model)
            }
            .onTapGesture {
                // Tapping the poster puts an open drum away.
                if drumTool != nil { withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) { drumTool = nil } }
            }

            controls.placed(in: stage.controlsRect)
        }
        .ignoresSafeArea(.container)
    }

    @ViewBuilder
    private var controls: some View {
        switch stage.mode {
        case .column, .phone:
            PosterToolColumn(
                poster: poster, images: images, photos: photos, activeTool: $drumTool,
                appeared: showChrome, onShare: requestShare,
                onDetails: { sheet = .details }, onLookFor: { sheet = .lookFor }, onAddLine: { sheet = .addLine },
                onPickHero: onPickHero)
        case .split, .tabletop:
            PosterStudioPanel(
                poster: poster, images: images, photos: photos, dogName: dogName,
                appeared: showChrome, onShare: requestShare,
                onDetails: { sheet = .details }, onLookFor: { sheet = .lookFor }, onAddLine: { sheet = .addLine },
                onPickHero: onPickHero)
        }
    }

    // MARK: - Edit bar

    private var editBar: some View {
        VStack(spacing: 11) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if poster.purpose == .missing {
                        Button { sheet = .lookFor } label: { toolLabel(lookForLabel) }
                            .buttonStyle(.plain)
                    }
                    ForEach(Array(tools.enumerated()), id: \.offset) { _, tool in
                        Button { if let s = tool.1 { sheet = s } } label: {
                            toolLabel(Text(tool.0))
                        }
                        .buttonStyle(.plain)
                    }
                    // Number visibility is an inline toggle, not a sheet.
                    Button { withAnimation(.easeOut(duration: 0.2)) { poster.numberVisible.toggle() } } label: {
                        toolLabel(HStack(spacing: 5) {
                            Image(systemName: poster.numberVisible ? "phone.fill" : "bubble.left.fill")
                                .contentTransition(.symbolEffect(.replace))
                            Text(poster.numberVisible ? "Number" : "Message")
                                .contentTransition(.interpolate)
                        })
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 18)
            }

            HStack(spacing: 10) {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(PosterPurpose.ink)
                        .glassCircleChrome(size: 54)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")

                Button(action: requestShare) {
                    Text("Share to status")
                        .font(PosterFont.baloo(18)).foregroundStyle(Color(hex: 0x2B2013))
                        .frame(maxWidth: .infinity).frame(height: 54)
                        .background(DoggoColor.marigold, in: RoundedRectangle(cornerRadius: 27))
                        .shadow(color: DoggoColor.marigold.opacity(0.45), radius: 12, y: 6)
                }
                .buttonStyle(ScalePressButtonStyle())
            }
            .padding(.horizontal, 18)
        }
        .padding(.top, 10)
        .padding(.bottom, 8)
    }

    /// "Look for", with how many things from the photos are waiting for a yes.
    private var lookForLabel: some View {
        let waiting = poster.content.openSuggestions.count
        return HStack(spacing: 6) {
            Text("Look for")
            if waiting > 0 {
                Text("\(waiting)")
                    .font(.system(size: 11, weight: .heavy, design: .rounded))
                    .foregroundStyle(DoggoColor.ink)
                    .contentTransition(.numericText(value: Double(waiting)))
                    .frame(minWidth: 18, minHeight: 18)
                    .background(DoggoColor.marigold, in: Circle())
                    .accessibilityLabel("\(waiting) to check")
            }
        }
        .animation(.snappy, value: waiting)
    }

    /// A Liquid-Glass edit-bar pill (the bar floats over the poster's ground,
    /// so real `.glassEffect` renders correctly here — unlike the poster
    /// itself, which is rasterized for export).
    private func toolLabel<V: View>(_ content: V) -> some View {
        content
            .font(PosterFont.nunito(13, weight: .extraBold))
            .foregroundStyle(PosterPurpose.ink)
            .padding(.horizontal, 15).padding(.vertical, 10)
            .glassEffect(.regular, in: .capsule)
    }

    // MARK: - Sheets

    @ViewBuilder
    private func sheetContent(_ which: EditSheet) -> some View {
        switch which {
        case .details: PosterDetailsSheet(poster: poster)
        case .lookFor: PosterLookForSheet(poster: poster, dogName: dogName, isReadingPhotos: isReadingPhotos)
        case .colour: PosterColourSheet(poster: poster)
        case .layout: PosterLayoutSheet(poster: poster, choices: images.layoutChoices)
        case .addLine: PosterAddLineSheet(poster: poster)
        case .hero: PosterHeroSheet(photos: photos, selectedID: poster.heroPhotoID) { onPickHero($0) }
        }
    }
}

// MARK: - Look-for sheet

/// What the poster asks people to look for: the line the photos gave, the
/// owner's to change, and what the photos might also show.
private struct PosterLookForSheet: View {
    @Bindable var poster: Poster
    let dogName: String
    let isReadingPhotos: Bool

    private var explanation: String {
        if isReadingPhotos { return "Still looking at the photos. What they show will appear here." }
        if let reading = poster.content.reading, !(reading.line.isEmpty && reading.suggestions.isEmpty) {
            return "Read from the photos. Please check it: you know \(dogName) best."
        }
        return "The photos didn\u{2019}t tell us enough. Add coat colour, ears, markings, a collar."
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("What to look for").font(PosterFont.baloo(22)).foregroundStyle(DoggoColor.ink)
                    Text(explanation)
                        .font(DoggoTextStyle.caption).foregroundStyle(DoggoColor.inkMuted)
                        .contentTransition(.interpolate)
                        .animation(.snappy, value: explanation)
                }
                field("Description", prompt: "e.g. Tan & white coat, ears up", \.blockBottomText)
                PosterSuggestionChips(poster: poster)
                field("Collar", prompt: "e.g. red collar, or no collar", \.blockBottomChip)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(DoggoColor.cream.ignoresSafeArea())
    }

    private func field(_ title: String, prompt: String, _ keyPath: WritableKeyPath<PosterContent, String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased())
                .font(PosterFont.nunito(10.5)).tracking(1.8).foregroundStyle(DoggoColor.inkMuted)
            TextField(prompt, text: poster.binding(keyPath), axis: .vertical)
                .font(DoggoTextStyle.bodyRegular)
                .padding(12)
                .background(DoggoColor.cardWhite, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(DoggoColor.inputBorder, lineWidth: 1.5) }
        }
    }
}

// MARK: - Colour sheet

private struct PosterColourSheet: View {
    @Bindable var poster: Poster
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Colour").font(PosterFont.baloo(22)).foregroundStyle(DoggoColor.ink)
            Text("Five accents, each on its own matched ground.")
                .font(DoggoTextStyle.caption).foregroundStyle(DoggoColor.inkMuted)
            HStack(spacing: 12) {
                ForEach(Array(poster.purpose.accents.enumerated()), id: \.offset) { i, accent in
                    Button {
                        withAnimation(.easeOut(duration: 0.2)) { poster.accentIndex = i }
                    } label: {
                        RoundedRectangle(cornerRadius: 12).fill(accent.accent)
                            .frame(width: 46, height: 46)
                            .overlay {
                                if i == poster.accentIndex {
                                    RoundedRectangle(cornerRadius: 12).stroke(DoggoColor.ink, lineWidth: 3)
                                        .padding(-3).overlay(RoundedRectangle(cornerRadius: 12).stroke(.white, lineWidth: 2))
                                }
                            }
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            }
            Spacer()
        }
        .padding(24)
        .background(DoggoColor.cream.ignoresSafeArea())
    }
}

// MARK: - Layout sheet

private struct PosterLayoutSheet: View {
    @Bindable var poster: Poster
    let choices: [PosterLayout]
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Layout").font(PosterFont.baloo(22)).foregroundStyle(DoggoColor.ink)
            Text(choices.count > 1
                 ? "Photo uses no cut-out \u{2014} best when the background is busy."
                 : "This photo didn\u{2019}t cut out cleanly, so the poster uses the whole photo.")
                .font(DoggoTextStyle.caption).foregroundStyle(DoggoColor.inkMuted)
            ForEach(choices, id: \.self) { layout in
                let selected = (poster.layout == .heroRight ? .heroCentred : poster.layout) == layout
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { poster.layout = layout }
                } label: {
                    HStack {
                        Text(layout.title).font(DoggoTextStyle.bodySemibold).foregroundStyle(DoggoColor.ink)
                        Spacer()
                        if selected { Image(systemName: "checkmark").foregroundStyle(DoggoColor.marigold) }
                    }
                    .padding(14)
                    .background(DoggoColor.cardWhite, in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(selected ? DoggoColor.marigold : .clear, lineWidth: 2))
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(24)
        .background(DoggoColor.cream.ignoresSafeArea())
    }
}

// MARK: - Add-a-line sheet

private struct PosterAddLineSheet: View {
    @Bindable var poster: Poster
    @State private var text = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add a line").font(PosterFont.baloo(22)).foregroundStyle(DoggoColor.ink)
            Text("One line of your own. It goes in the message you share with the poster.")
                .font(DoggoTextStyle.caption).foregroundStyle(DoggoColor.inkMuted)
            TextField("e.g. He loves everyone he meets", text: $text, axis: .vertical)
                .font(PosterFont.caveat(22))
                .padding(12)
                .background(DoggoColor.cardWhite, in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(DoggoColor.inputBorder, lineWidth: 1.5))
                .onChange(of: text) { _, v in
                    if v.count > 90 { text = String(v.prefix(90)) }
                    poster.content.freeLine = text
                }
            Text("\(text.count)/90").font(DoggoTextStyle.caption).foregroundStyle(DoggoColor.inkMuted)
                .contentTransition(.numericText(value: Double(text.count)))
                .animation(.snappy, value: text.count)
                .frame(maxWidth: .infinity, alignment: .trailing)
            Spacer()
        }
        .padding(24)
        .background(DoggoColor.cream.ignoresSafeArea())
        .onAppear { text = poster.content.freeLine }
    }
}

// MARK: - Details sheet (the poster's editable copy)

private struct PosterDetailsSheet: View {
    @Bindable var poster: Poster
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                ForEach(PosterField.sections(for: poster), id: \.title) { group in
                    Section(group.title) {
                        ForEach(group.fields) { field in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(field.label.uppercased()).font(.system(size: 10, weight: .bold)).foregroundStyle(DoggoColor.inkMuted)
                                TextField(field.label, text: poster.binding(field.keyPath), axis: .vertical)
                                    .font(DoggoTextStyle.bodyRegular)
                                    .keyboardType(field.isPhone ? .phonePad : .default)
                                    .autocorrectionDisabled()   // names and places
                                    .accessibilityLabel(field.label)
                            }
                        }
                    }
                    if group.title == "Contact" { PosterTagsSection(poster: poster) }
                }
            }
            .navigationTitle("Edit details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}

// MARK: - Hero picker sheet

private struct PosterHeroSheet: View {
    let photos: [DogPhoto]
    let selectedID: UUID?
    var onPick: (UUID) -> Void
    @Environment(\.dismiss) private var dismiss
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 3)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Hero photo").font(PosterFont.baloo(22)).foregroundStyle(DoggoColor.ink)
            Text("The one we lift out as the cutout.").font(DoggoTextStyle.caption).foregroundStyle(DoggoColor.inkMuted)
            ScrollView {
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(photos) { photo in
                        Button { onPick(photo.id); dismiss() } label: {
                            Color.clear.frame(height: 100)
                                .overlay {
                                    if let img = PhotoDecoder.image(from: photo.imageData, size: .tile, cacheKey: photo.id.uuidString) {
                                        Image(uiImage: img).resizable().scaledToFill()
                                    } else { PolkaDotPlaceholder(seed: photo.id.hashValue) }
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .overlay(RoundedRectangle(cornerRadius: 12).stroke(photo.id == selectedID ? DoggoColor.marigold : .clear, lineWidth: 3))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(24)
        .background(DoggoColor.cream.ignoresSafeArea())
    }
}

//
//  CrownDrum.swift
//  DoggoCollector
//
//  A Digital-Crown-style picker: every choice is a face of one cylinder, and
//  whatever turns into the marigold centre window is the selection. Built for
//  iPhone Duo's side columns, where a narrow, tall strip is the natural shape
//  for a picker. Used by the Gotcha screen's "Who's this?" (PackWheel) and the
//  poster studio's Colour / Layout / Hero photo tools.
//
//  The drum: faces butt against each other. The scroll viewport's edges map
//  to exactly ±90° (θ = d·π/H), so a face finishes turning away precisely as
//  it leaves the viewport — no face vanishes half-visible. Each face takes
//  `faceHeight·2/π` points of scroll (the arc a face covers on an R = H/2
//  drum) but is drawn at full size and projected: its two edges land at
//  R·sin(θ ± a), so neighbours share edges exactly. Faces narrow with depth,
//  darken as they turn from the light, and fade on a smoothstep to the rim.
//
//  Each face that clicks into the window gives one rigid tick and a
//  synthesised "tik" (TickPlayer). With more than two faces, it rolls one
//  face down and back once on appear — a quiet "this turns".
//

import SwiftUI

struct CrownDrum<Item: Identifiable, Face: View>: View {
    let items: [Item]
    @Binding var selection: Item.ID
    var faceHeight: CGFloat = 76
    var accessibilityTitle: String
    var accessibilityName: (Item) -> String
    @ViewBuilder var face: (Item) -> Face

    /// Index of the face in the centre window.
    @State private var centered: Int?
    @State private var ticker = TickPlayer()
    /// True while the opening hint plays — it turns without selecting,
    /// ticking or buzzing.
    @State private var isHinting = false

    private static var turn: Animation { .snappy(duration: 0.3) }

    var body: some View {
        GeometryReader { geo in
            let height = geo.size.height
            let radius = height / 2
            let k = Double.pi / max(height, 1)
            let slot = faceHeight * 2 / .pi
            let margin = max((height - slot) / 2, 0)
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(Array(items.indices), id: \.self) { index in
                        faceView(items[index], index: index, width: geo.size.width, radius: radius, k: k, slot: slot)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .contentMargins(.vertical, margin, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned(limitBehavior: .never))
            .scrollPosition(id: $centered, anchor: .center)
            // The centre window: whatever sits in it is the choice.
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(DoggoColor.marigold, lineWidth: 3)
                    .frame(width: geo.size.width + 4, height: faceHeight + 4)
                    .shadow(color: DoggoColor.marigold.opacity(0.4), radius: 8)
                    .allowsHitTesting(false)
            }
        }
        // Crown detents: one crisp tick per face that clicks into the window.
        .sensoryFeedback(.impact(flexibility: .rigid, intensity: 0.8), trigger: centered) { _, _ in !isHinting }
        .onAppear {
            centered = index(of: selection)
            ticker.prepare()
        }
        .onDisappear { ticker.stop() }
        .task {
            guard items.count > 2 else { return }
            try? await Task.sleep(for: .milliseconds(900))
            guard let start = centered, !Task.isCancelled else { return }
            let hinted = start + 1 < items.count ? start + 1 : start - 1
            isHinting = true
            withAnimation(.snappy(duration: 0.42)) { centered = hinted }
            try? await Task.sleep(for: .milliseconds(520))
            withAnimation(.snappy(duration: 0.42)) { centered = start }
            try? await Task.sleep(for: .milliseconds(460))
            isHinting = false
        }
        .onChange(of: centered) { old, index in
            guard let index, items.indices.contains(index), !isHinting else { return }
            if old != nil { ticker.tick() }
            let id = items[index].id
            // Animated, so everything that depends on the choice transitions
            // with the turn.
            if id != selection {
                withAnimation(.snappy(duration: 0.32)) { selection = id }
            }
        }
        // Chosen from elsewhere: turn to it.
        .onChange(of: selection) { _, id in
            guard let current = centered, items.indices.contains(current), items[current].id != id else { return }
            withAnimation(Self.turn) { centered = index(of: id) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityTitle)
    }

    private func index(of id: Item.ID) -> Int {
        items.firstIndex { $0.id == id } ?? 0
    }

    private func faceView(_ item: Item, index: Int, width: CGFloat, radius: CGFloat,
                          k: Double, slot: CGFloat) -> some View {
        let height = faceHeight
        return face(item)
            .frame(width: width, height: height)
            // A clear Liquid Glass pane per face, butted against its
            // neighbours so the drum reads as one glass surface.
            .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .shadow(color: .black.opacity(0.14), radius: 5, x: -1, y: 3)
            // Laid out in its slot of scroll; drawn full size and projected.
            .frame(height: slot)
            .visualEffect { view, proxy in
                // Both in the scroll view's own space (`bounds(of:)` is in the
                // face's local space — only its size is usable).
                let frame = proxy.frame(in: .scrollView(axis: .vertical))
                let viewport = proxy.bounds(of: .scrollView(axis: .vertical))?.size.height ?? 0
                let d = frame.midY - viewport / 2
                let theta = d * k
                let a = Double(height / (2 * radius))
                let facing = max(cos(theta), 0)
                let projectedCentre = radius * sin(theta) * cos(a)
                let projectedHeight = 2 * radius * facing * sin(a)
                let depth = radius * (1 - facing)
                let widthScale = (1.6 * radius) / (1.6 * radius + depth)
                let fade = min(1, facing / 0.55)
                return view
                    .scaleEffect(x: widthScale, y: max(projectedHeight / height, 0.001))
                    .offset(y: projectedCentre - d)
                    .brightness(-0.3 * Double(1 - facing))
                    .opacity(Double(fade * fade * (3 - 2 * fade)))
            }
            .id(index)
            .contentShape(Rectangle())
            .onTapGesture { withAnimation(Self.turn) { centered = index } }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityName(item))
            .accessibilityAddTraits(centered == index ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { withAnimation(Self.turn) { centered = index } }
    }
}

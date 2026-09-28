//
//  PhotoDeckView.swift
//  DoggoCollector
//
//  A stack of photo cards you can flick through, like iMessage's multi-photo
//  bubble: the top card sits square-on, the next few peek out behind it,
//  fanned alternately left and right. Flick the top card sideways (or tap
//  it) and it's thrown off, then slides back in BEHIND the others.
//
//  Each card carries a `"shot-<id>"` matchedGeometryEffect id, so the camera's
//  shot stack flies straight into this deck (decision #43).
//

import SwiftUI

struct PhotoDeckView: View {
    struct Card: Identifiable {
        let id: UUID
        let image: UIImage?
        let placeholderSeed: Int
    }

    /// Top card first.
    let cards: [Card]
    var namespace: Namespace.ID
    var cornerRadius: CGFloat = 28
    /// Card width ÷ height. 3:4 portrait — the camera keeps the viewfinder's
    /// full frame (decision #44), so the cards show exactly what was framed.
    var aspect: CGFloat = 3.0 / 4.0

    /// Card ids, top first. Advancing moves the first to the back.
    @State private var order: [UUID] = []
    @State private var dragX: CGFloat = 0
    /// The top card, thrown off to one side, before it tucks in behind.
    @State private var thrownX: CGFloat = 0
    @State private var isThrowing = false

    /// Cards past this depth sit invisibly at the last visible slot, so they
    /// still have a frame to fly into from the camera stack.
    private static let visibleDepth = 3
    private static let settle = Animation.spring(response: 0.34, dampingFraction: 0.86)
    private static let throwOut = Animation.timingCurve(0.22, 1, 0.36, 1, duration: 0.22)

    var body: some View {
        GeometryReader { geo in
            // The largest card of `aspect` that leaves room for the fan.
            let width = min(geo.size.width * 0.86, geo.size.height * 0.94 * aspect)
            ZStack {
                ForEach(cards) { card in
                    let depth = order.firstIndex(of: card.id) ?? 0
                    cardView(card, width: width, depth: depth)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .onAppear { if order.isEmpty { order = cards.map(\.id) } }
        .sensoryFeedback(.selection, trigger: order.first)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(cards.count) photos")
        .accessibilityAction(named: "Next photo") { advance(direction: -1) }
    }

    private func cardView(_ card: Card, width side: CGFloat, depth: Int) -> some View {
        let isTop = depth == 0
        let d = CGFloat(min(depth, Self.visibleDepth))
        // Alternate sides: 1st behind → left, 2nd → right, 3rd → left…
        let sideSign: CGFloat = depth % 2 == 1 ? -1 : 1
        let fanX = depth == 0 ? 0 : sideSign * d * side * 0.045
        let fanAngle = depth == 0 ? 0 : Double(sideSign) * Double(d) * 3.2
        let x = isTop ? dragX + thrownX : fanX
        let dragAngle = isTop ? Double((dragX + thrownX) / side) * 14 : 0

        return Group {
            if let image = card.image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                PolkaDotPlaceholder(seed: card.placeholderSeed)
            }
        }
        .frame(width: side, height: side / aspect)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .matchedGeometryEffect(id: "shot-\(card.id)", in: namespace)
        .shadow(color: .black.opacity(isTop ? 0.22 : 0.12), radius: isTop ? 18 : 8, y: isTop ? 10 : 4)
        .scaleEffect(1 - d * 0.045)
        .rotationEffect(.degrees(fanAngle + dragAngle))
        .offset(x: x, y: d * -side * 0.012)
        .opacity(depth > Self.visibleDepth ? 0 : 1)
        .zIndex(Double(cards.count - depth))
        .gesture(isTop && cards.count > 1 ? dragGesture(side: side) : nil)
        .onTapGesture { if isTop, cards.count > 1 { advance(direction: -1) } }
    }

    private func dragGesture(side: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                guard !isThrowing else { return }
                dragX = value.translation.width
            }
            .onEnded { value in
                guard !isThrowing else { return }
                let flung = abs(value.predictedEndTranslation.width) > side * 0.35
                    || abs(value.translation.width) > side * 0.25
                if flung {
                    advance(direction: value.translation.width < 0 ? -1 : 1)
                } else {
                    withAnimation(Self.settle) { dragX = 0 }
                }
            }
    }

    /// Throws the top card off toward `direction`, then tucks it in at the
    /// back — the card is re-ordered while still off to the side, so it
    /// slides back in BEHIND the rest instead of over them.
    private func advance(direction: CGFloat) {
        guard order.count > 1, !isThrowing else { return }
        isThrowing = true
        withAnimation(Self.throwOut) {
            thrownX = direction * 260 - dragX
        } completion: {
            withAnimation(Self.settle) {
                order.append(order.removeFirst())
                thrownX = 0
                dragX = 0
            }
            isThrowing = false
        }
    }
}

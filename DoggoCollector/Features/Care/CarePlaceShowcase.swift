//
//  CarePlaceShowcase.swift
//  DoggoCollector
//
//  The left pane of Nearby Care on a wide display (the unfolded iPhone Duo):
//  a big map of every place in the list with the selected one highlighted,
//  and below it Apple's own place card for that place.
//
//  Why Apple's card rather than our own rows: MapKit exposes name, category,
//  address, phone and website as data — but opening hours, open-now, ratings
//  and drive time are NOT fields on MKMapItem (decision #13 confirmed there's
//  no hours field). They're only available through `MKMapItemDetailViewController`
//  (iOS 18+), which renders exactly what Apple Maps shows for a place. So the
//  card is embedded, and our own fallback only appears for a place without an
//  MKMapItem (mock/preview content).
//
//  Everything sits in one concentric container: its corners are the
//  display's corner less the screen inset, and every inner piece's corners
//  are that less the container's own padding — so all the curves share
//  centres with the device's.
//

import MapKit
import SwiftUI

struct CarePlaceShowcase: View {
    let places: [CarePlace]
    @Binding var selected: CarePlace?
    /// The container's corner radius (concentric with the display).
    let cornerRadius: CGFloat

    @State private var camera: MapCameraPosition = .userLocation(fallback: .automatic)
    /// Driving time to the selected place, from MKDirections (nil until it
    /// resolves, or if it can't — the chip then shows distance alone).
    @State private var driveTime: TimeInterval?

    private let padding: CGFloat = DoggoSpacing.md
    private var innerRadius: CGFloat { max(cornerRadius - padding, 12) }

    var body: some View {
        // A fixed layout, NOT one scroll: Apple's place card is rendered
        // out-of-process (MapKit hosts it as a remote view — `_EXHostView` /
        // `_UISceneHostingView`), so there's no scroll view in our process to
        // switch off or measure. It scrolls its own content, like the card in
        // Apple Maps; drags on it never reach an outer ScrollView. So the map
        // takes a fixed share and the card fills everything below it, and
        // "Open in Google Maps" rides on the map where it's always visible.
        GeometryReader { geo in
            VStack(spacing: padding) {
                map
                    // Top, not bottom: the bottom-left corner carries the
                    // Apple Maps logo + Legal link, which must stay visible.
                    .overlay(alignment: .topLeading) { travelChip }
                    .overlay(alignment: .topTrailing) { googleMapsChip }
                    .frame(height: geo.size.height * 0.40)
                    .clipShape(RoundedRectangle(cornerRadius: innerRadius, style: .continuous))

                details
                    .frame(maxHeight: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: innerRadius, style: .continuous))
            }
            .padding(padding)
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        // Clear Liquid Glass — the page's warm gradient reads through it.
        .glassEffect(.clear, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .onChange(of: selected?.id, initial: true) { _, _ in focusSelected() }
        .task(id: selected?.id) { await loadDriveTime() }
    }

    // MARK: - Map

    private var map: some View {
        Map(position: $camera) {
            UserAnnotation()
            ForEach(places) { place in
                Annotation(place.name, coordinate: place.coordinate, anchor: .bottom) {
                    pin(for: place)
                        .onTapGesture {
                            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { selected = place }
                        }
                }
                .annotationTitles(place.id == selected?.id ? .visible : .hidden)
            }
        }
        .mapControls { MapCompass() }
    }

    private func pin(for place: CarePlace) -> some View {
        let isSelected = place.id == selected?.id
        return Image(systemName: place.category == .vet ? "cross.case.fill" : "house.fill")
            .font(.system(size: isSelected ? 16 : 12, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: isSelected ? 38 : 28, height: isSelected ? 38 : 28)
            .background(isSelected ? DoggoColor.marigold : DoggoColor.inkMuted, in: Circle())
            .overlay(Circle().stroke(.white, lineWidth: 2))
            .shadow(color: .black.opacity(0.2), radius: 4, y: 2)
            .animation(.spring(response: 0.35, dampingFraction: 0.7), value: isSelected)
    }

    private func focusSelected() {
        guard let place = selected else { return }
        withAnimation(.easeInOut(duration: 0.6)) {
            camera = .camera(MapCamera(centerCoordinate: place.coordinate, distance: 2_500))
        }
    }

    // MARK: - Distance & drive time

    /// Our own guaranteed facts, since Apple's card only shows the sections it
    /// has data for (drive time/hours/ratings are often missing for small
    /// local clinics).
    @ViewBuilder
    private var travelChip: some View {
        if let place = selected {
            HStack(spacing: DoggoSpacing.xs) {
                if let driveTime {
                    Image(systemName: "car.fill")
                    Text(Duration.seconds(driveTime).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)))
                    Text("·")
                }
                Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                Text(place.distanceText)
            }
            .font(DoggoTextStyle.caption.weight(.semibold))
            .foregroundStyle(DoggoColor.ink)
            .padding(.horizontal, DoggoSpacing.md)
            .padding(.vertical, DoggoSpacing.sm)
            .glassEffect(.regular, in: .capsule)
            .padding(DoggoSpacing.md)
            .animation(.easeInOut(duration: 0.25), value: driveTime)
        }
    }

    /// Always on screen (on the map), so it never depends on scrolling.
    @ViewBuilder
    private var googleMapsChip: some View {
        if let url = selected?.googleMapsURL {
            Button {
                EventTracker.track("care_place_action", ["action": "google_maps", "name": .optional(selected?.name)])
                UIApplication.shared.open(url)
            } label: {
                Label("Google Maps", systemImage: "arrow.up.right.square")
                    .font(DoggoTextStyle.caption.weight(.semibold))
                    .foregroundStyle(DoggoColor.ink)
                    .padding(.horizontal, DoggoSpacing.md)
                    .padding(.vertical, DoggoSpacing.sm)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .capsule)
            .padding(DoggoSpacing.md)
            .accessibilityLabel("Open in Google Maps")
        }
    }

    private func loadDriveTime() async {
        driveTime = nil
        guard let item = selected?.mapItem else { return }
        let request = MKDirections.Request()
        request.source = .forCurrentLocation()
        request.destination = item
        request.transportType = .automobile
        driveTime = try? await MKDirections(request: request).calculateETA().expectedTravelTime
    }

    // MARK: - Details

    @ViewBuilder
    private var details: some View {
        if let place = selected {
            if let item = place.mapItem {
                // Apple's card has its own ✕ — it clears the selection.
                PlaceCardView(mapItem: item) {
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { selected = nil }
                }
                .id(place.id)
            } else {
                fallbackDetails(place)
            }
        } else {
            VStack(spacing: DoggoSpacing.md) {
                SymbolTile(name: "mappin.and.ellipse", tone: .sky, size: 70)
                Text("Pick a place to see its hours, ratings and directions.")
                    .font(DoggoTextStyle.bodyRegular)
                    .foregroundStyle(DoggoColor.inkMuted)
                    .multilineTextAlignment(.center)
            }
            .padding(DoggoSpacing.xl)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(DoggoColor.cardWhite)
        }
    }

    /// Only for places with no Apple Maps item behind them.
    private func fallbackDetails(_ place: CarePlace) -> some View {
        VStack(alignment: .leading, spacing: DoggoSpacing.sm) {
            Text(place.name)
                .font(DoggoTextStyle.headline)
                .foregroundStyle(DoggoColor.ink)
            Text(place.address)
                .font(DoggoTextStyle.bodyRegular)
                .foregroundStyle(DoggoColor.inkMuted)
            Text(place.distanceText)
                .font(DoggoTextStyle.caption)
                .foregroundStyle(DoggoColor.inkMuted)
            Spacer(minLength: 0)
        }
        .padding(DoggoSpacing.lg)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(DoggoColor.cardWhite)
    }
}

/// Apple's place card — the same view Apple Maps shows for a place: open /
/// closed and hours, ratings, drive time and distance, call, website, and
/// directions. `displaysMap: false` because the showcase already has one.
/// Rendered out-of-process by MapKit, so it scrolls its own content.
private struct PlaceCardView: UIViewControllerRepresentable {
    let mapItem: MKMapItem
    let onClose: () -> Void

    func makeUIViewController(context: Context) -> MKMapItemDetailViewController {
        let controller = MKMapItemDetailViewController(mapItem: mapItem, displaysMap: false)
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: MKMapItemDetailViewController, context: Context) {
        context.coordinator.onClose = onClose
        if controller.mapItem !== mapItem { controller.mapItem = mapItem }
    }

    func makeCoordinator() -> Coordinator { Coordinator(onClose: onClose) }

    final class Coordinator: NSObject, MKMapItemDetailViewControllerDelegate {
        var onClose: () -> Void
        init(onClose: @escaping () -> Void) { self.onClose = onClose }

        func mapItemDetailViewControllerDidFinish(_ detailViewController: MKMapItemDetailViewController) {
            onClose()
        }
    }
}

//
//  CareView.swift
//  DoggoCollector
//
//  Nearby Care (Flow 2) — a warm directory, not a diagnostic tool. Entry
//  points: the paw button on Collection, and Card Detail's insight-panel
//  link. Carries its own Profile button — per the nav restructure, Profile
//  now nests one level under Care instead of hanging off Collection.
//
//  Backed by LiveCareDirectory (real MKLocalSearch) — see CLAUDE.md decision
//  #8. Search center prefers the user's actual live location over the mean
//  of their catch history, since "near me" is the whole point of the search.
//

import SwiftUI
import SwiftData
import CoreLocation
import UIKit

struct CareView: View {
    @Environment(\.dismiss) private var dismiss
    @Query private var catches: [CaughtDog]

    @State private var category: CareCategory = .vet
    @State private var radiusKm: Double = 5
    /// The place shown in the detail sheet (phones / the folded Duo).
    @State private var selectedPlace: CarePlace?
    /// The place shown in the left-hand showcase on a wide display.
    @State private var focusedPlace: CarePlace?
    @State private var containerWidth: CGFloat = 0
    @State private var fold: DoggoFold = .none
    @Environment(DisplayMetrics.self) private var displayMetrics
    @State private var locationProvider = LocationProvider()

    @State private var places: [CarePlace]?
    @State private var searchFailed = false
    /// The radius actually used for the last completed search — may be
    /// larger than `radiusKm` (see `fetchWithMinimum`), so copy that
    /// references "within N km" stays accurate.
    @State private var lastSearchRadiusKm: Double = 5

    private let directory: CarePlaceProviding = LiveCareDirectory()
    private let minimumResultCount = 10
    /// Shelters/NGOs are genuinely sparse (CLAUDE.md decision #13) — a
    /// strict 5 km cutoff can surface just one real org even though the
    /// city has more. These are the radii tried, in order, until at least
    /// `minimumResultCount` results come back or the list runs out of
    /// tiers — capped at 50 km so a genuinely remote location doesn't
    /// trigger unbounded network calls.
    private let escalationTiersKm: [Double] = [15, 50]

    private var averageCoordinate: CLLocationCoordinate2D? {
        guard !catches.isEmpty else { return nil }
        let lat = catches.map(\.latitude).reduce(0, +) / Double(catches.count)
        let lon = catches.map(\.longitude).reduce(0, +) / Double(catches.count)
        guard lat != 0 || lon != 0 else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }

    private var hasLocationPermission: Bool {
        switch locationProvider.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways: true
        default: false
        }
    }

    var body: some View {
        ZStack {
            // No photos here, so it steps through a few app-palette moods
            // every 1.5s instead of photo colours.
            LivingBackground(cycling: BackgroundPalette.careCycle)

            if hasLocationPermission && isWide {
                // Unfolded Duo: a big map + Apple's place card for the
                // selected place on the left, the list on the right.
                // Widths come from a GeometryReader (fixed by its parent), never
                // from `containerWidth` — sizing a child from a measurement of
                // its own container is the feedback-loop class decision #34
                // rule 1 warns about.
                GeometryReader { geo in
                    let inset = DoggoSpacing.lg
                    let safe = geo.safeAreaInsets
                    let pane = leftPaneWidth(in: geo.size.width)
                    HStack(spacing: 0) {
                        // The showcase sits the SAME distance from the
                        // physical screen's top, left and bottom edges —
                        // measured from the screen, not the safe area (whose
                        // top/bottom insets made the gaps uneven), which is
                        // also what keeps its corners concentric with the
                        // display's. Drawn as an overlay + offset so it can
                        // reach past the safe area without resizing anything
                        // (decision #35 rules 6-7).
                        Color.clear
                            .frame(width: pane)
                            .overlay(alignment: .topLeading) {
                                CarePlaceShowcase(places: places ?? [], selected: $focusedPlace,
                                                  cornerRadius: showcaseCornerRadius)
                                    .frame(width: max(pane + safe.leading - inset - DoggoSpacing.sm, 0),
                                           height: max(geo.size.height + safe.top + safe.bottom - inset * 2, 0))
                                    .offset(x: inset - safe.leading, y: inset - safe.top)
                            }
                        listColumn
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                }
            } else if hasLocationPermission {
                listColumn
            } else {
                VStack(spacing: DoggoSpacing.lg) {
                    header
                        .padding(.horizontal, DoggoSpacing.lg)
                        .padding(.top, DoggoSpacing.lg)
                    noPermissionState
                        .padding(.horizontal, DoggoSpacing.lg)
                        .doggoReadableWidth()
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { containerWidth = $0 }
        .onFoldChange { fold = $0 }
        // On a wide display a place is always showing: the nearest one until
        // the user picks another (and again whenever the list changes).
        .onChange(of: places?.map(\.id)) { _, _ in keepFocusValid() }
        .onChange(of: isWide) { _, _ in keepFocusValid() }
        .trackScreen("nearby_care")
        .navigationBarBackButtonHidden(true)
        .toolbar {
            // No .glassCircleChrome() on toolbar item content — the native
            // bar already supplies its own glass circle per item; adding
            // ours too stacks two glass layers on one button.
            ToolbarItem(placement: .topBarLeading) {
                Button(action: { dismiss() }) {
                    Label("Back", systemImage: "chevron.left")
                        .labelStyle(.iconOnly)
                        .foregroundStyle(DoggoColor.marigold)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(value: ProfileDestination()) {
                    Label("Profile", systemImage: "person.fill")
                        .labelStyle(.iconOnly)
                        .foregroundStyle(DoggoColor.marigold)
                }
            }
        }
        .task { locationProvider.requestAuthorization() }
        .task(id: "\(category)-\(radiusKm)-\(hasLocationPermission)") {
            guard hasLocationPermission else { return }
            await search()
        }
        .sheet(item: $selectedPlace) { place in
            CarePlaceDetailSheet(place: place)
        }
    }

    // MARK: - Wide (unfolded Duo) layout

    private var isWide: Bool { containerWidth >= DoggoAdaptive.wideWidth }

    /// The left pane runs to the fold when one is reported, else half.
    private func leftPaneWidth(in width: CGFloat) -> CGFloat {
        if let division = fold.divisionFrame, division.minX > 0 { return min(division.minX, width) }
        return width / 2
    }

    /// Concentric with the display's own corners, inset by the screen margin.
    private var showcaseCornerRadius: CGFloat {
        DoggoAdaptive.viewfinderCornerRadius(displayCorner: displayMetrics.displayCornerRadius)
    }

    private func keepFocusValid() {
        guard isWide, let places, !places.isEmpty else { return }
        if focusedPlace == nil || !places.contains(where: { $0.id == focusedPlace?.id }) {
            focusedPlace = places.first
        }
    }

    private func select(_ place: CarePlace) {
        EventTracker.track("care_place_opened", ["category": .string("\(place.category)"), "name": .string(place.name),
                                                 "distance_m": .double(place.distanceMeters)])
        if isWide {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { focusedPlace = place }
        } else {
            selectedPlace = place
        }
    }

    /// Header + list scrolling together, with the Vets/Shelters control
    /// pinned at the bottom — the whole screen on a phone, the right pane on
    /// a wide display.
    private var listColumn: some View {
        ScrollView {
            VStack(spacing: DoggoSpacing.lg) {
                header
                permissionedContent
            }
            .padding(.horizontal, DoggoSpacing.lg)
            .padding(.top, DoggoSpacing.lg)
            // Room so the last row clears the pinned bottom segment.
            .padding(.bottom, 96)
            // One readable column instead of ~900pt-wide rows on the inner
            // display. No-op at phone width.
            .doggoReadableWidth()
        }
        .refreshable { await search() }
        .overlay(alignment: .bottom) {
            pinnedSegment
                .doggoReadableWidth()
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: DoggoSpacing.xs) {
            Text("CARE")
                .font(DoggoTextStyle.eyebrow)
                .foregroundStyle(DoggoColor.inkMuted)
            Text("Nearby Care")
                .font(DoggoTextStyle.displayMedium)
                .foregroundStyle(DoggoColor.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Native segmented control in the app's shared marigold style (see
    /// SegmentedAppearance — also used by the Map).
    private var categoryPicker: some View {
        SegmentedAppearance.apply()
        return Picker("Care category", selection: $category) {
            ForEach(CareCategory.allCases, id: \.self) { cat in
                Text(cat.title).tag(cat)
            }
        }
        .pickerStyle(.segmented)
    }

    /// The one Vets/Shelters control, pinned at the bottom of the screen. Sits
    /// on a clear Liquid Glass capsule sized to match the control, so the list
    /// scrolling behind it lenses through the glass rather than being hidden by
    /// a solid bar.
    private var pinnedSegment: some View {
        categoryPicker
            .padding(.horizontal, DoggoSpacing.xs)
            .padding(.vertical, DoggoSpacing.xs)
            .glassEffect(.clear, in: .capsule)
            .padding(.horizontal, DoggoSpacing.lg)
            .padding(.bottom, DoggoSpacing.sm)
            .frame(maxWidth: .infinity)
    }

    /// The part below the header, inside the shared ScrollView.
    /// The list is a plain LazyVStack (the outer ScrollView does the scrolling);
    /// the loading/empty/error states get a min height so their Spacers still
    /// center them within the visible area even though the scroll is unbounded.
    @ViewBuilder
    private var permissionedContent: some View {
        if searchFailed {
            searchFailedState
                .frame(maxWidth: .infinity)
                .doggoCenteredScrollState()
        } else if let places {
            if places.isEmpty {
                noResultsState
                    .frame(maxWidth: .infinity)
                .doggoCenteredScrollState()
            } else {
                LazyVStack(spacing: DoggoSpacing.sm) {
                    ForEach(places) { place in
                        Button {
                            select(place)
                        } label: {
                            placeRow(place)
                        }
                        .buttonStyle(.plain)
                    }
                    Text("Listings come from Apple Maps \u{2014} details may occasionally be out of date.")
                        .font(DoggoTextStyle.caption)
                        .foregroundStyle(DoggoColor.inkMuted)
                        .padding(.top, DoggoSpacing.sm)
                }
            }
        } else {
            loadingState
                .frame(maxWidth: .infinity)
                .doggoCenteredScrollState()
        }
    }

    // The centered loading/empty/error states get their height from the
    // scroll container (see `doggoCenteredScrollState`), not from the main
    // screen — which is ambiguous on a two-display device.

    private var loadingState: some View {
        VStack(spacing: DoggoSpacing.lg) {
            Spacer()
            ScoutMascot(expression: .curious, size: 90)
            VStack(spacing: DoggoSpacing.sm) {
                Text("Scout's sniffing around the neighborhood\u{2026}")
                    .font(DoggoTextStyle.bodyRegular)
                    .foregroundStyle(DoggoColor.inkMuted)
                BouncingDotsView()
            }
            Spacer()
        }
    }

    private var searchFailedState: some View {
        VStack(spacing: DoggoSpacing.lg) {
            Spacer()
            ScoutMascot(expression: .sad, size: 90)
                .opacity(0.8)
            VStack(spacing: DoggoSpacing.xs) {
                Text("Scout couldn't sniff out the neighborhood")
                    .font(DoggoTextStyle.headline)
                    .foregroundStyle(DoggoColor.ink)
                Text("Check your connection and try again.")
                    .font(DoggoTextStyle.bodyRegular)
                    .foregroundStyle(DoggoColor.inkMuted)
            }
            .multilineTextAlignment(.center)
            PillButton(title: "Try again") {
                Task { await search() }
            }
            .padding(.horizontal, DoggoSpacing.xxl)
            Spacer()
        }
    }

    private var noPermissionState: some View {
        VStack(spacing: DoggoSpacing.lg) {
            Spacer()
            ScoutMascot(expression: .sad, size: 100)
                .opacity(0.8)
                .floatingIdle()
            VStack(spacing: DoggoSpacing.xs) {
                Text("Scout needs to know where you are")
                    .font(DoggoTextStyle.headline)
                    .foregroundStyle(DoggoColor.ink)
                Text("Turn on location to see care nearby.")
                    .font(DoggoTextStyle.bodyRegular)
                    .foregroundStyle(DoggoColor.inkMuted)
            }
            .multilineTextAlignment(.center)
            PillButton(title: "Turn on location", action: requestLocation)
                .padding(.horizontal, DoggoSpacing.xxl)
            Spacer()
        }
    }

    private var noResultsState: some View {
        VStack(spacing: DoggoSpacing.lg) {
            Spacer()
            ScoutMascot(expression: .sad, size: 90)
                .opacity(0.8)
            Text("No \(category.title.lowercased()) within \(Int(lastSearchRadiusKm)) km yet")
                .font(DoggoTextStyle.bodyRegular)
                .foregroundStyle(DoggoColor.inkMuted)
                .multilineTextAlignment(.center)
            Spacer()
        }
    }

    private func placeRow(_ place: CarePlace) -> some View {
        HStack(alignment: .top, spacing: DoggoSpacing.md) {
            VStack(alignment: .leading, spacing: 4) {
                Text(place.name)
                    .font(DoggoTextStyle.bodySemibold)
                    .foregroundStyle(DoggoColor.ink)
                if place.category == .shelter, let description = place.description {
                    Text(description)
                        .font(DoggoTextStyle.caption)
                        .foregroundStyle(DoggoColor.inkMuted)
                } else if place.category == .shelter {
                    Text(place.address)
                        .font(DoggoTextStyle.caption)
                        .foregroundStyle(DoggoColor.inkMuted)
                }
                Text(place.distanceText)
                    .font(DoggoTextStyle.caption)
                    .foregroundStyle(DoggoColor.inkMuted)
            }
            Spacer()
        }
        .padding(DoggoSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DoggoColor.cardWhite.opacity(isFocused(place) ? 0.9 : 0.5),
                    in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(DoggoColor.marigold.opacity(isFocused(place) ? 1 : 0.5),
                              lineWidth: isFocused(place) ? 2 : 0.35)
        }
    }

    /// The row whose place is showing in the wide layout's left pane.
    private func isFocused(_ place: CarePlace) -> Bool {
        isWide && focusedPlace?.id == place.id
    }

    private func requestLocation() {
        switch locationProvider.authorizationStatus {
        case .notDetermined:
            locationProvider.requestAuthorization()
        default:
            if let url = URL(string: UIApplication.openSettingsURLString) {
                UIApplication.shared.open(url)
            }
        }
    }

    /// Resolves a search center (live location, falling back to the mean of
    /// the user's catch history) and calls the directory, racing a ~500ms
    /// minimum delay so the loading state always reads as real work rather
    /// than a flash (same idiom as InsightPanelView). Also used by
    /// pull-to-refresh, so a lingering visit can pick up a fresher location
    /// fix without leaving and re-entering the screen.
    private func search() async {
        places = nil
        searchFailed = false

        guard let center = await locationProvider.currentLocation()?.coordinate ?? averageCoordinate else {
            searchFailed = true
            return
        }

        async let minimumDelay: ()? = try? Task.sleep(for: .milliseconds(500))
        do {
            let (result, searchedRadius) = try await fetchWithMinimum(center: center)
            _ = await minimumDelay
            withAnimation(.easeInOut(duration: 0.3)) {
                places = result
                lastSearchRadiusKm = searchedRadius
            }
            EventTracker.track("care_searched", ["category": .string("\(category)"), "results": .int(result.count),
                                                 "radius_km": .double(searchedRadius)])
        } catch {
            _ = await minimumDelay
            EventTracker.track("care_search_failed", ["category": .string("\(category)"),
                                                      "error": .string(error.localizedDescription)])
            withAnimation(.easeInOut(duration: 0.3)) {
                searchFailed = true
            }
        }
    }

    /// Tries `radiusKm` first, then escalates through `escalationTiersKm`
    /// until at least `minimumResultCount` results come back or the tiers
    /// run out — at that point, whatever came back is genuinely all that's
    /// nearby. Returns the radius actually used so the UI can report it
    /// accurately.
    private func fetchWithMinimum(center: CLLocationCoordinate2D) async throws -> (places: [CarePlace], radiusKm: Double) {
        var radius = radiusKm
        var result = try await directory.places(category: category, around: center, radiusKm: radius)
        for tier in escalationTiersKm where result.count < minimumResultCount && tier > radius {
            radius = tier
            result = try await directory.places(category: category, around: center, radiusKm: radius)
        }
        return (result, radius)
    }
}

#Preview {
    CareView()
        .modelContainer(for: [UserProfile.self, CaughtDog.self], inMemory: true)
}

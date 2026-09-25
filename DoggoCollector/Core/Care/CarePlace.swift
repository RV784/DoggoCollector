//
//  CarePlace.swift
//  DoggoCollector
//
//  Nearby Care (Flow 2) — a warm directory, not a diagnostic tool. Vets vs.
//  shelters render differently (see CareView), hence the shared category.
//

import CoreLocation
import Foundation
import MapKit

enum CareCategory: CaseIterable, Hashable {
    case vet
    case shelter

    var title: String {
        switch self {
        case .vet: "Vets"
        case .shelter: "Shelters & NGOs"
        }
    }
}

struct CarePlace: Identifiable {
    /// Provider-supplied stable identity — `MKMapItem.identifier` when
    /// available, else a derived key (see `LiveCareDirectory`). Not a fresh
    /// `UUID()` per instantiation, so the same real-world place keeps its
    /// identity across re-searches (e.g. dedupe across merged shelter
    /// queries, or `.sheet(item:)` re-presenting the same row).
    let id: String
    let name: String
    let category: CareCategory
    let distanceMeters: Double
    let address: String
    let phoneNumber: String?
    /// Real `MKMapItem.url`, when present — shelters/NGOs surface this more
    /// often than vets do.
    let websiteURL: URL?
    /// Shelters/NGOs only — vet rows don't show this (per brief, vets vary
    /// little; shelters vary org-to-org). Always nil from live search; kept
    /// for the model's shape and mock/preview content.
    let description: String?
    let coordinate: CLLocationCoordinate2D
    /// The Apple Maps place this came from (nil for mock/preview content).
    /// Carried so the unfolded-Duo layout can show Apple's own place card —
    /// hours, open-now, ratings and the rest are only available through that
    /// card (`MKMapItemDetailViewController`), never as `MKMapItem` fields.
    var mapItem: MKMapItem? = nil

    /// Google Maps search for this place. A universal link: opens the Google
    /// Maps app when it's installed, the website otherwise — so it needs no
    /// `LSApplicationQueriesSchemes` entry or `canOpenURL` check. Name +
    /// address rather than bare coordinates, so Google lands on the listing
    /// itself (with its own hours/reviews) instead of a dropped pin.
    var googleMapsURL: URL? {
        var components = URLComponents(string: "https://www.google.com/maps/search/")
        components?.queryItems = [
            URLQueryItem(name: "api", value: "1"),
            URLQueryItem(name: "query", value: "\(name), \(address)"),
        ]
        return components?.url
    }

    var distanceText: String {
        let km = distanceMeters / 1000
        return km < 1 ? "\(Int(distanceMeters)) m" : String(format: "%.1f km", km)
    }
}

//
//  EventTracker.swift
//  DoggoCollector
//
//  Behavioural events — what the user DOES (screens, taps, funnels) — sent
//  to Firebase Analytics (decision #52). Not Supabase: the free plan there
//  can't hold raw events for ~50k monthly users (decision #51), while
//  Firebase Analytics is free with no cap on event volume.
//
//  This file is the ONLY place that knows about Firebase. Call sites use
//      EventTracker.track("dog_caught", ["shots": 3, "breed": .string(breed)])
//      SomeView().trackScreen("pack")
//  so the analytics backend can change again without touching them.
//
//  Firebase already measures sessions, engagement time, first open, app
//  version, device, OS and city/country (from IP) on its own, so none of
//  that is sent by hand. Precise location is never sent. No advertising ID:
//  only the `FirebaseAnalytics` product is linked, not the IDFA add-on.
//
//  Firebase's limits, which every event here respects: ≤500 distinct event
//  names, names ≤40 chars [a-z0-9_], ≤25 parameters per event, parameter
//  string values ≤100 chars (longer ones are truncated here).
//
//  If GoogleService-Info.plist isn't in the bundle, Firebase is never
//  configured and every call is a silent no-op — builds keep working.
//

import Foundation
import SwiftUI
import FirebaseAnalytics
import FirebaseCore

/// A property value, constructible from literals so call sites stay terse.
nonisolated enum EventValue: Sendable, Equatable,
                             ExpressibleByStringLiteral, ExpressibleByIntegerLiteral,
                             ExpressibleByFloatLiteral, ExpressibleByBooleanLiteral {
    case string(String), int(Int), double(Double), bool(Bool), null

    init(stringLiteral value: String) { self = .string(value) }
    init(integerLiteral value: Int) { self = .int(value) }
    init(floatLiteral value: Double) { self = .double(value) }
    init(booleanLiteral value: Bool) { self = .bool(value) }

    static func optional(_ value: String?) -> EventValue { value.map { .string($0) } ?? .null }
    static func optional(_ value: Double?) -> EventValue { value.map { .double($0) } ?? .null }
    static func id(_ value: UUID?) -> EventValue { value.map { .string($0.uuidString.lowercased()) } ?? .null }

    /// What Firebase accepts: NSString / NSNumber. Booleans go as 0/1 so they
    /// can be summed in reports; nil values are dropped.
    var firebaseValue: Any? {
        switch self {
        case .string(let v): String(v.prefix(100))
        case .int(let v): v
        case .double(let v): v
        case .bool(let v): v ? 1 : 0
        case .null: nil
        }
    }
}

typealias EventProperties = [String: EventValue]

@MainActor
final class EventTracker {
    static let shared = EventTracker()

    /// Shorthand for `EventTracker.shared.track(...)`.
    static func track(_ name: String, _ properties: EventProperties = [:]) {
        shared.track(name, properties)
    }

    private(set) var isEnabled = false
    private(set) var currentScreen: String?

    private init() {}

    /// Call once at launch, before anything is tracked.
    func start() {
        guard !isEnabled,
              Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist") != nil else { return }
        if FirebaseApp.app() == nil { FirebaseApp.configure() }
        isEnabled = true
    }

    func track(_ name: String, _ properties: EventProperties = [:]) {
        guard isEnabled else { return }
        var parameters = properties.compactMapValues(\.firebaseValue)
        if let currentScreen { parameters["screen"] = currentScreen }
        Analytics.logEvent(name, parameters: parameters.isEmpty ? nil : parameters)
    }

    func screen(_ name: String) {
        guard name != currentScreen else { return }
        currentScreen = name
        guard isEnabled else { return }
        Analytics.logEvent(AnalyticsEventScreenView, parameters: [
            AnalyticsParameterScreenName: name,
            AnalyticsParameterScreenClass: name,
        ])
    }

    /// Ties events to the account (the Supabase user id, never an email or
    /// name), so one person's events line up across their devices.
    func identify(accountID: String?) {
        guard isEnabled else { return }
        Analytics.setUserID(accountID)
    }

    /// Slow-changing facts about the user, attached to all their events.
    /// Firebase limits: ≤25 properties, names ≤24 chars, values ≤36 chars.
    func setUserProperties(_ properties: [String: String?]) {
        guard isEnabled else { return }
        for (name, value) in properties {
            Analytics.setUserProperty(value.map { String($0.prefix(36)) }, forName: name)
        }
    }

    /// Account deletion: forget the user and wipe this install's analytics id.
    func reset() {
        guard isEnabled else { return }
        Analytics.setUserID(nil)
        Analytics.resetAnalyticsData()
    }
}

// MARK: - Device info (used by the Supabase profile row)

enum DeviceInfo {
    static let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
    static let appBuild = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
    static let osVersion = "iOS \(ProcessInfo.processInfo.operatingSystemVersionString)"
    /// Hardware identifier, e.g. "iPhone18,3" (the simulator reports its host model).
    static let model: String = {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return "\(simulated) (Simulator)" }
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }()
}

// MARK: - Screen tracking

extension View {
    /// Logs a Firebase `screen_view` each time this screen appears.
    func trackScreen(_ name: String) -> some View {
        onAppear { EventTracker.shared.screen(name) }
    }
}

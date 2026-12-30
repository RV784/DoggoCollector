//
//  AppConfig.swift
//  DoggoCollector
//
//  Per-app configuration for the Collector family. Doggo is the first
//  instance; Cat/Flower will each ship their own AppConfig (different
//  subjectType/theme) while reusing everything in Core/ and DesignSystem/.
//

import Foundation

enum AppConfig {
    static let subjectType = "dog"
    static let tenantId = "doggo-collector"
    static let theme = "sunny-fetch"

    /// Shows Settings' Developer section (dummy-dog seeding). The shared
    /// scheme's Run action builds Release, so this can't be `#if DEBUG` —
    /// turn it on locally when needed, never in an uploaded build.
    static let showsDeveloperTools = false

    /// The app is free for now: every pledge is free and nothing is sold.
    /// Set to false to bring back the paid unlock after six wards, which
    /// also needs the in-app purchase created in App Store Connect.
    static let isEverythingFree = true

    /// The published privacy policy. While it's nil, nobody is asked to share
    /// dog photos for training and Settings doesn't offer it (TrainingShare):
    /// set this only once the policy that covers it is online.
    static let privacyPolicyURL: URL? = nil

    /// Instagram refuses a Story from an app without a Facebook App ID (since
    /// January 2023). While it's nil, "Share to Story" opens the share sheet.
    static let facebookAppID: String? = nil
}

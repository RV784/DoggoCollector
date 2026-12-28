//
//  SupabaseConfig.swift
//  DoggoCollector
//
//  The Supabase project this app talks to. The publishable (anon) key is
//  designed to ship inside apps — every table is protected by row-level
//  security (see supabase/schema.sql), so the key alone grants nothing
//  beyond what a signed-in user may do to their OWN rows.
//
//  Until both values are filled in, `isConfigured` is false and the app
//  runs exactly as it did before Supabase: local username onboarding, no
//  sign-in screen, no uploads. That keeps every build runnable while the
//  project is being set up.
//

import Foundation

enum SupabaseConfig {
    /// e.g. https://abcdefghijklmnop.supabase.co
    static let projectURLString = "https://gkwlxgmgdbfauptfzhdw.supabase.co"
    /// Project Settings → API Keys → publishable / anon key.
    static let publishableKey = "sb_publishable_7LS06_pzTWopZIZbUQ030Q_AJgQJwZ1"

    /// The "Wag Club iOS" OAuth client (Google Cloud → Clients; a public id,
    /// not a secret). It must be listed under Supabase → Auth → Providers →
    /// Google → Client IDs, and its reversed form is the URL scheme in
    /// Info.plist — change all three together.
    static let googleClientID = "735360895430-12e438drhvf0eog2l9plbvdgh7qarnvq.apps.googleusercontent.com"

    /// Supabase's default redirect for web-based auth. Nothing uses a web
    /// flow since Google moved to its own SDK (decision #56).
    static let redirectURL = URL(string: "doggocollector://auth-callback")!

    /// Private Storage bucket for medical-record attachments (vet PDFs and
    /// photos of documents). Dog pictures aren't backed up here;
    /// the only ones that upload are those people chose to share for training
    /// (TrainingShare, its own bucket).
    static let medicalBucket = "medical-records"

    static var projectURL: URL? {
        guard !projectURLString.isEmpty, !publishableKey.isEmpty else { return nil }
        return URL(string: projectURLString)
    }

    static var isConfigured: Bool { projectURL != nil }
}

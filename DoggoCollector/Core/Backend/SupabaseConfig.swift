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

    /// Where the Google web-OAuth flow returns to. ASWebAuthenticationSession
    /// intercepts this scheme itself, so it needs no Info.plist URL type —
    /// but it MUST be listed under Auth → URL Configuration → Redirect URLs.
    static let redirectURL = URL(string: "doggocollector://auth-callback")!

    /// Private Storage bucket for medical-record attachments (vet PDFs and
    /// photos of documents). Dog pictures are never uploaded.
    static let medicalBucket = "medical-records"

    static var projectURL: URL? {
        guard !projectURLString.isEmpty, !publishableKey.isEmpty else { return nil }
        return URL(string: projectURLString)
    }

    static var isConfigured: Bool { projectURL != nil }
}

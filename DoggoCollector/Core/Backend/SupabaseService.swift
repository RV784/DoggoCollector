//
//  SupabaseService.swift
//  DoggoCollector
//
//  The one shared SupabaseClient. nil until SupabaseConfig is filled in, so
//  every caller has to handle "no backend" — which is also the honest state
//  of a build whose project hasn't been set up yet.
//

import Foundation
import Supabase

enum SupabaseService {
    static let client: SupabaseClient? = {
        guard let url = SupabaseConfig.projectURL else { return nil }
        return SupabaseClient(
            supabaseURL: url,
            supabaseKey: SupabaseConfig.publishableKey,
            options: SupabaseClientOptions(
                auth: .init(
                    redirectToURL: SupabaseConfig.redirectURL,
                    // Emit the keychain session straight away at launch, so a
                    // signed-in user never sees the sign-in screen flash.
                    emitLocalSessionAsInitialSession: true
                )
            )
        )
    }()
}

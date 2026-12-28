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
                    // No background hourly refresh: every refresh is a logged
                    // request, and the free plan's log budget is tight
                    // (decision #51). An expired token is refreshed on demand,
                    // right before the next request that needs it.
                    autoRefreshToken: false,
                    // Emit the keychain session straight away at launch, so a
                    // signed-in user never sees the sign-in screen flash.
                    emitLocalSessionAsInitialSession: true
                )
            )
        )
    }()

    /// Deletes every file a person has in a bucket, page by page (a list
    /// returns at most 100 unless asked otherwise). Lists their folder rather
    /// than trusting this phone's own notes: another phone may have sent some
    /// of it. Throws if anything is left.
    static func deleteAllFiles(in bucket: String, of userID: UUID, client: SupabaseClient) async throws {
        let folder = userID.uuidString.lowercased()
        let files = client.storage.from(bucket)
        while true {
            let page = try await files.list(path: folder, options: SearchOptions(limit: 100))
            guard !page.isEmpty else { return }
            let removed = try await files.remove(paths: page.map { "\(folder)/\($0.name)" })
            // Asked to delete, nothing went: say so instead of looping.
            guard !removed.isEmpty else { throw DeletionError.filesLeft }
        }
    }

    private enum DeletionError: Error { case filesLeft }
}

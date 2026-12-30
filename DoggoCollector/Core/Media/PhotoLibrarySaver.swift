//
//  PhotoLibrarySaver.swift
//  DoggoCollector
//
//  Saves every photo taken in the app (a catch, or another photo of a dog
//  you already have) to the user's own Photos library — the ORIGINAL camera
//  file, full resolution, not the app's 1080px square crop. When the shot
//  was a Live Photo, the raw movie is attached as the paired video so it
//  lands in Photos as a real Live Photo (the still's file data already
//  carries the matching pairing identifier from AVCapturePhotoOutput).
//
//  Only ever asks for add-only access, and does nothing silently if the
//  user declines or turned it off in Settings ("Save to Photos"). Failure
//  here must never affect the catch itself.
//

import Foundation
import Photos
import UIKit

enum PhotoLibrarySaver {
    /// UserDefaults key behind Settings' "Save to Photos" toggle.
    static let enabledKey = "saveCapturesToPhotos"

    /// Defaults ON — an unset key means the user never turned it off.
    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    /// Copies a movie the camera pipeline is about to delete, so the save
    /// can run on its own schedule (a first-time permission prompt can sit
    /// on screen for as long as the user likes). The saver deletes the copy.
    static func stageCopy(of movieURL: URL) -> URL? {
        let copy = FileManager.default.temporaryDirectory
            .appendingPathComponent("photos-\(UUID().uuidString)")
            .appendingPathExtension(movieURL.pathExtension.isEmpty ? "mov" : movieURL.pathExtension)
        do {
            try FileManager.default.copyItem(at: movieURL, to: copy)
            return copy
        } catch {
            return nil
        }
    }

    /// Saves the still (and, if given, its paired Live Photo movie). The
    /// movie URL must be a staged copy — it's deleted afterwards either way.
    static func save(stillData: Data, pairedMovieURL: URL? = nil) async {
        defer {
            if let pairedMovieURL { try? FileManager.default.removeItem(at: pairedMovieURL) }
        }
        guard isEnabled else { return }

        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { return }

        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, data: stillData, options: nil)
                if let pairedMovieURL {
                    let options = PHAssetResourceCreationOptions()
                    options.shouldMoveFile = false
                    request.addResource(with: .pairedVideo, fileURL: pairedMovieURL, options: options)
                }
            }
        } catch {
            // A paired save can fail if the movie's pairing metadata doesn't
            // match the still — fall back to saving the still on its own
            // rather than losing the photo entirely.
            guard pairedMovieURL != nil else { return }
            try? await PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.forAsset().addResource(with: .photo, data: stillData, options: nil)
            }
        }
    }

    /// Saves a picture the person asked to keep (a share card). False when
    /// Photos access is refused or the save failed.
    static func save(_ image: UIImage) async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { return false }
        do {
            try await PHPhotoLibrary.shared().performChanges { PHAssetCreationRequest.creationRequestForAsset(from: image) }
            return true
        } catch {
            return false
        }
    }
}

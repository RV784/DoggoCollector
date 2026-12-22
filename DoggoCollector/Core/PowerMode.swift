//
//  PowerMode.swift
//  DoggoCollector
//
//  Low Power Mode, observable — looping movies and the living background
//  both hold still while it's on.
//

import Foundation

@Observable
final class PowerMode {
    static let shared = PowerMode()

    private(set) var isLow = ProcessInfo.processInfo.isLowPowerModeEnabled

    private init() {
        // Lives as long as the app, so the observer is never removed.
        NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main
        ) { _ in
            Task { @MainActor in
                PowerMode.shared.isLow = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
        }
    }
}

//
//  SegmentedAppearance.swift
//  DoggoCollector
//
//  The app's native segmented controls (Care's Vets/Shelters, Map's
//  Mine/Neighborhood) share one look: marigold selection, white-on-selected,
//  ink-on-normal. Explicit title colours are what keep these legible — the
//  unstyled control rendered white-on-glass on this toolchain (decision #11).
//  Applied through the global UISegmentedControl appearance, once.
//

import SwiftUI
import UIKit

enum SegmentedAppearance {
    private static let applyOnce: Void = {
        let appearance = UISegmentedControl.appearance()
        appearance.selectedSegmentTintColor = UIColor(DoggoColor.marigold)
        appearance.setTitleTextAttributes([.foregroundColor: UIColor.white], for: .selected)
        appearance.setTitleTextAttributes([.foregroundColor: UIColor(DoggoColor.ink)], for: .normal)
    }()

    static func apply() { _ = applyOnce }
}

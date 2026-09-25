//
//  HingeStatus.swift
//  DoggoCollector
//
//  The foldable's hinge pose — closed, partially open (a "book" or "tent"),
//  or fully open — via UIKit's UIHingeInteraction (iOS 27.1+). The fold's
//  reserved region (DoggoFold) says WHERE the crease is but not how open the
//  device is, and some layouts genuinely differ between a half-open book and
//  a flat tablet (the Welcome screen's controls sit in the right half while
//  partially folded, then centre once fully open).
//
//  Everywhere else — conventional iPhones, older OS — this reports `.unknown`
//  once and never changes.
//

import SwiftUI
import UIKit

enum DoggoHingeStatus: Equatable {
    case unknown, closed, partiallyOpen, fullyOpen
}

extension View {
    /// Calls `action` with the hinge pose now and whenever it changes.
    func onHingeStatusChange(_ action: @escaping (DoggoHingeStatus) -> Void) -> some View {
        background(HingeReader(onChange: action).allowsHitTesting(false))
    }
}

private struct HingeReader: UIViewRepresentable {
    let onChange: (DoggoHingeStatus) -> Void

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        let coordinator = context.coordinator
        if #available(iOS 27.1, *) {
            let interaction = UIHingeInteraction { _, update in
                let status: DoggoHingeStatus
                switch update.hinge?.status {
                case .closed: status = .closed
                case .partiallyOpen: status = .partiallyOpen
                case .fullyOpen: status = .fullyOpen
                default: status = .unknown
                }
                coordinator.report(status)
            }
            view.addInteraction(interaction)
        }
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.onChange = onChange
    }

    func makeCoordinator() -> Coordinator { Coordinator(onChange: onChange) }

    final class Coordinator {
        var onChange: (DoggoHingeStatus) -> Void
        private var last: DoggoHingeStatus?
        init(onChange: @escaping (DoggoHingeStatus) -> Void) { self.onChange = onChange }

        func report(_ status: DoggoHingeStatus) {
            guard status != last else { return }
            last = status
            onChange(status)
        }
    }
}

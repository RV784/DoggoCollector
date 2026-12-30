//
//  ActivityView.swift
//  DoggoCollector
//

import SwiftUI

struct ActivityView: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

/// What a share sheet opens with. Present it with `.sheet(item:)`: a separate
/// "is it showing" flag opened the sheet before its picture arrived, blank.
struct ShareItems: Identifiable {
    let id = UUID()
    let items: [Any]
}

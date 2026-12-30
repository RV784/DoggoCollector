//
//  ShelterPassView.swift
//  DoggoCollector
//
//  Host for the redesigned Shelter Pass (Shelter Pass.dc.html). Builds the
//  flattened ShelterPassModel, presents the on-screen LivingShelterPass
//  with the once-per-issuance ceremony gate, and renders the flat
//  ShelterPassPrintDocument to PDF for Print / Share.
//
//  Split of screen (Life A, LivingShelterPass) vs artifact (Life B,
//  ShelterPassPrintDocument) is deliberate — the two are different views now,
//  not one shared body. See shelter_pass_redesign_implementation.md.
//

import SwiftUI
import SwiftData
import UIKit

struct ShelterPassView: View {
    let dog: CaughtDog

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(AccountAuthProvider.self) private var authProvider

    @State private var model: ShelterPassModel?
    @State private var sharing: ShareItems?


    var body: some View {
        NavigationStack {
            passContent
                // Visible (so the close item renders) but transparent, so the
                // light field stays full-bleed under it.
                .toolbarBackground(.hidden, for: .navigationBar)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    // A real ToolbarItem, so iPhone Duo moves it into the
                    // system's vertical bar. Plain icon — the bar supplies the
                    // glass circle (never .glassCircleChrome() in a toolbar).
                    ToolbarItem(placement: .topBarLeading) {
                        Button { dismiss() } label: {
                            Label("Close", systemImage: "xmark")
                                .labelStyle(.iconOnly)
                                .foregroundStyle(DoggoColor.ink)
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { printPass() } label: {
                            Label("Print or save PDF", systemImage: "printer.fill")
                                .labelStyle(.iconOnly)
                                .foregroundStyle(DoggoColor.marigold)
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { sharePass() } label: {
                            Label("Share", systemImage: "square.and.arrow.up")
                                .labelStyle(.iconOnly)
                                .foregroundStyle(DoggoColor.ink)
                        }
                    }
                }
        }
        .trackScreen("shelter_pass")
        .onAppear(perform: prepare)
        .sheet(item: $sharing) { ActivityView(activityItems: $0.items) }
    }

    private var passContent: some View {
        ZStack {
            // The ceremony ignites from dark, so a black hold while the model
            // resolves transitions seamlessly into the light field coming up.
            Color.black.ignoresSafeArea()

            if let model {
                LivingShelterPass(
                    model: model,
                    // Play the staggered reveal every time the pass is opened,
                    // not just the first — the reveal is the point of the screen.
                    runFullCeremony: true,
                    onIssued: {
                        guard dog.shelterPassIssuedAt == nil else { return }
                        dog.shelterPassIssuedAt = .now
                        try? modelContext.save()
                    }
                )
            }
        }
    }

    // MARK: - Prepare

    private func prepare() {
        guard model == nil else { return }
        let username = authProvider.currentUsername ?? "friend"
        // No age: the app only ever guessed one from the breed's name, or at
        // random, which has no place on something a vet will read.
        model = ShelterPassModel.make(dog: dog, username: username)
    }

    // MARK: - Export

    private func renderPassPDF() -> URL? {
        guard let model else { return nil }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(ShelterPassModel.fileName(for: dog.name))
        let ok = CardRenderer.renderPDF(
            ShelterPassPrintDocument(model: model),
            size: CGSize(width: 612, height: 900),
            to: url)
        return ok ? url : nil
    }

    private func printPass() {
        guard let url = renderPassPDF() else { return }
        EventTracker.track("shelter_pass_printed", ["dog_id": .id(dog.id)])
        let printInfo = UIPrintInfo(dictionary: nil)
        printInfo.outputType = .general
        printInfo.jobName = "\(dog.name) Shelter Pass"
        let controller = UIPrintInteractionController.shared
        controller.printInfo = printInfo
        controller.printingItem = url
        controller.present(animated: true, completionHandler: nil)
    }

    private func sharePass() {
        guard let url = renderPassPDF() else { return }
        EventTracker.track("shelter_pass_shared", ["dog_id": .id(dog.id)])
        sharing = ShareItems(items: [url])
    }
}

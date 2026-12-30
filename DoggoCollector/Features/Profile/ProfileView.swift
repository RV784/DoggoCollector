//
//  ProfileView.swift
//  DoggoCollector
//

import SwiftUI
import SwiftData

struct ProfileView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AccountAuthProvider.self) private var authProvider
    @Query private var catches: [CaughtDog]

    private let mechanic = PackCollectorMechanic()

    var body: some View {
        ZStack {
            LivingBackground()

            VStack(spacing: DoggoSpacing.xl) {
                PackPicture(name: authProvider.currentUsername, size: 112)

                Text(authProvider.currentUsername ?? "friend")
                    .font(DoggoTextStyle.displayMedium)
                    .foregroundStyle(DoggoColor.ink)

                HStack(spacing: DoggoSpacing.sm) {
                    ForEach(mechanic.stats(for: catches)) { stat in
                        StatChip(text: stat.label, isActive: stat.isPrimary)
                    }
                }

                NavigationLink(value: SettingsDestination()) {
                    HStack {
                        Label("Settings", systemImage: "gearshape.fill")
                        Spacer()
                        Image(systemName: "chevron.right")
                    }
                    .font(DoggoTextStyle.bodySemibold)
                    .foregroundStyle(DoggoColor.ink)
                    .padding(DoggoSpacing.lg)
                    .background(DoggoColor.cardWhite, in: RoundedRectangle(cornerRadius: DoggoRadius.control))
                }

                Spacer()
            }
            .padding(DoggoSpacing.lg)
            .doggoReadableWidth()
        }
        // A REAL toolbar, not a hand-drawn bar. This is what lets the back
        // button move to the vertical side bar on iPhone Duo along with the
        // rest of the app's navigation — Care, Settings, Past Wards and Card
        // Detail already do this, and Profile sitting between them with a
        // top-left button was the one inconsistency in the chain.
        //
        // No .glassCircleChrome() on toolbar content: the native bar supplies
        // its own glass circle per item (decision #14's overlapping-circles bug).
        .trackScreen("profile")
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button(action: { dismiss() }) {
                    Label("Back", systemImage: "chevron.left")
                        .labelStyle(.iconOnly)
                        .foregroundStyle(DoggoColor.marigold)
                }
            }
        }
        .navigationDestination(for: SettingsDestination.self) { _ in SettingsView() }
    }
}

private struct SettingsDestination: Hashable {}

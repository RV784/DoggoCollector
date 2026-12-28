//
//  TrainingConsentSheet.swift
//  DoggoCollector
//
//  The one question behind TrainingShare: may we use your dog photos and
//  descriptions to train our own model? Shown once after the first dog, and
//  again only when someone turns the switch on in Settings. Yes and No are the
//  same button, and closing the sheet is a No.
//

import SwiftUI

struct TrainingConsentSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var contentHeight: CGFloat = 480

    var body: some View {
        ScrollView {
            VStack(spacing: DoggoSpacing.lg) {
                ScoutMascot(expression: .curious, size: 88)

                VStack(spacing: DoggoSpacing.sm) {
                    Text("Help Scout learn?")
                        .font(DoggoTextStyle.displayMedium)
                        .foregroundStyle(DoggoColor.ink)
                    Text("Share your dog photos to improve how the app describes dogs.")
                        .font(DoggoTextStyle.bodyRegular)
                        .foregroundStyle(DoggoColor.inkMuted)
                }
                .multilineTextAlignment(.center)

                VStack(alignment: .leading, spacing: DoggoSpacing.md) {
                    point("photo.on.rectangle", "**What we get:** up to 4 photos of each dog, cropped to the dog, and how you and the app describe it. Used only to train our own model.")
                    point("eye.slash", "**What we never get from this:** names, phone numbers or places.")
                    point("arrow.uturn.backward", "**Change your mind any time** in Settings. That deletes the photos you shared, but a model already trained on them can't forget them.")
                }

                HStack(spacing: DoggoSpacing.md) {
                    PillButton(title: "No") { answer(false) }
                    PillButton(title: "Yes") { answer(true) }
                }

                VStack(spacing: DoggoSpacing.xs) {
                    Text("The app works the same either way.")
                    if let url = AppConfig.privacyPolicyURL {
                        Link("Privacy policy", destination: url).underline()
                    }
                }
                .font(DoggoTextStyle.caption)
                .foregroundStyle(DoggoColor.inkMuted)
            }
            .padding(DoggoSpacing.xl)
            .padding(.top, DoggoSpacing.sm)
            .doggoReadableWidth()
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .background { LivingBackground().ignoresSafeArea() }
        .presentationDetents([.height(contentHeight)])
        .presentationDragIndicator(.visible)
        .onAppear { TrainingShare.shared.questionShown() }
        .trackScreen("training_share_question")
    }

    private func answer(_ yes: Bool) {
        TrainingShare.shared.answer(yes)
        dismiss()
    }

    private func point(_ icon: String, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DoggoSpacing.md) {
            Image(systemName: icon)
                .foregroundStyle(DoggoColor.marigoldDark)
                .frame(width: 24)
            Text(text)
                .font(DoggoTextStyle.bodyRegular)
                .foregroundStyle(DoggoColor.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

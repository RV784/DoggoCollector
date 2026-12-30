//
//  CareTimelineSection.swift
//  DoggoCollector
//
//  The dossier's care history: the last few days, one short line each, with
//  every entry behind "See all".
//

import SwiftUI

struct CareTimelineSection: View {
    @Bindable var dog: CaughtDog
    @State private var showHistory = false

    private static let daysShown = 3

    var body: some View {
        let days = CareDay.days(from: dog.careEntries ?? [])
        VStack(alignment: .leading, spacing: DoggoSpacing.md) {
            HStack {
                Text("CARE TIMELINE")
                    .font(DoggoTextStyle.eyebrow)
                    .foregroundStyle(DoggoColor.inkMuted)
                Spacer()
                if !days.isEmpty {
                    Button { showHistory = true } label: {
                        Text("See all")
                            .font(.system(size: 12.5, weight: .bold, design: .rounded))
                            .foregroundStyle(DoggoColor.marigold)
                            .contentShape(Rectangle().inset(by: -10))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("See all care")
                }
            }

            if days.isEmpty {
                Text("Nothing logged yet — tap Log Interaction when you feed or check on \(dog.name).")
                    .font(DoggoTextStyle.bodyRegular)
                    .foregroundStyle(DoggoColor.inkMuted)
                    .padding(DoggoSpacing.lg)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(DoggoColor.chipCream, in: RoundedRectangle(cornerRadius: DoggoRadius.control))
            } else {
                Button { showHistory = true } label: {
                    VStack(spacing: 0) {
                        ForEach(days.prefix(Self.daysShown)) { day in
                            if day.id != days.first?.id { Divider().padding(.horizontal, DoggoSpacing.lg) }
                            row(day)
                        }
                    }
                    .background(DoggoColor.cardWhite, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .animation(.snappy, value: days.first?.entries.count)
        .sheet(isPresented: $showHistory) { CareHistoryView(dog: dog) }
    }

    private func row(_ day: CareDay) -> some View {
        HStack(alignment: .top, spacing: DoggoSpacing.md) {
            VStack(alignment: .leading, spacing: 3) {
                Text(day.title())
                    .font(DoggoTextStyle.bodySemibold)
                    .foregroundStyle(DoggoColor.ink)
                Text(day.summary)
                    .font(DoggoTextStyle.caption)
                    .foregroundStyle(DoggoColor.inkMuted)
                    .contentTransition(.interpolate)
                ForEach(Array(day.notes.prefix(2).enumerated()), id: \.offset) { _, note in
                    Text("\u{201C}\(note)\u{201D}")
                        .font(DoggoTextStyle.caption)
                        .foregroundStyle(DoggoColor.ink)
                        .lineLimit(2)
                }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 4) {
                ForEach(day.types, id: \.self) { type in
                    Image(systemName: type.icon)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(type.fg)
                        .frame(width: 28, height: 28)
                        .background(type.bg, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
            }
            .accessibilityHidden(true)
        }
        .padding(DoggoSpacing.lg)
    }
}

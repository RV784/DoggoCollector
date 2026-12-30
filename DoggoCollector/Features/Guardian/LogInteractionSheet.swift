//
//  LogInteractionSheet.swift
//  DoggoCollector
//
//  Logging care. Feeding is one tap. "Medicated" asks which medicine and marks
//  it as given; an injury check or a vaccination takes an optional note. The
//  steps share one sheet, never a sheet from a sheet.
//

import SwiftUI
import SwiftData

struct LogInteractionSheet: View {
    let dog: CaughtDog
    /// Called with the words for the confirmation, once something is logged.
    var onLogged: (String) -> Void

    private enum Step: Equatable { case choose, medicines, note(CareEntryType) }

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var step: Step = .choose
    @State private var picked: Set<UUID> = []
    @State private var note = ""
    @FocusState private var noteFocused: Bool

    private let columns = [GridItem(.flexible(), spacing: DoggoSpacing.md), GridItem(.flexible(), spacing: DoggoSpacing.md)]

    private var medicines: [MedicationSchedule] { dog.activeMedicationSchedules }
    private var entries: [CareEntry] { dog.careEntries ?? [] }

    private var title: String {
        switch step {
        case .choose: "Log Interaction"
        case .medicines: "Which medicine?"
        case .note(let type): type.title
        }
    }

    private var subtitle: String {
        switch step {
        case .choose: "What did you do for \(dog.name)?"
        case .medicines: "Pick what you gave \(dog.name)."
        case .note(let type): type.noteQuestion(for: dog.name)
        }
    }

    var body: some View {
        VStack(spacing: DoggoSpacing.lg) {
            header

            Group {
                switch step {
                case .choose: choices
                case .medicines: medicineList
                case .note(let type): noteForm(type)
                }
            }
            .transition(.blurReplace)

            Spacer(minLength: 0)
        }
        .background { LivingBackground() }
        .trackScreen("log_interaction")
        .presentationDetents(step == .medicines ? [.medium, .large] : [.height(350)])
        .presentationDragIndicator(.visible)
    }

    private var header: some View {
        VStack(spacing: DoggoSpacing.xs) {
            Text(title)
                .font(DoggoTextStyle.headline)
                .foregroundStyle(DoggoColor.ink)
                .contentTransition(.interpolate)
            Text(subtitle)
                .font(DoggoTextStyle.caption)
                .foregroundStyle(DoggoColor.inkMuted)
                .contentTransition(.interpolate)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 56)   // clear of the back button
        .frame(maxWidth: .infinity)
        .overlay(alignment: .leading) {
            if step != .choose {
                Button { go(to: .choose) } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(DoggoColor.ink)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.leading, DoggoSpacing.sm)
                .accessibilityLabel("Back to the choices")
                .transition(.opacity)
            }
        }
        .padding(.top, DoggoSpacing.xxl)
    }

    private func go(to next: Step) {
        note = ""
        // One medicine due is almost certainly the one that was just given.
        let due = medicines.filter { !$0.isCurrentlyGiven(in: entries) }
        picked = due.count == 1 ? Set(due.map(\.id)) : []
        withAnimation(.snappy) { step = next }
        if case .note = next { noteFocused = true }
    }

    // MARK: - What happened

    private var choices: some View {
        LazyVGrid(columns: columns, spacing: DoggoSpacing.md) {
            ForEach(CareEntryType.allCases, id: \.self) { type in
                tile(type)
            }
        }
        .padding(.horizontal, DoggoSpacing.lg)
    }

    private func tile(_ type: CareEntryType) -> some View {
        Button {
            switch type {
            case .fed: log(type)
            // No medicine set up: let them write down what it was instead.
            case .medicated: go(to: medicines.isEmpty ? .note(type) : .medicines)
            case .injuryCheck, .vaccinated: go(to: .note(type))
            }
        } label: {
            VStack(spacing: DoggoSpacing.sm) {
                Image(systemName: type.icon)
                    .font(.system(size: 26))
                    .foregroundStyle(type.fg)
                    .frame(width: 56, height: 56)
                    .background(type.bg, in: RoundedRectangle(cornerRadius: DoggoRadius.control))
                Text(type.title)
                    .font(DoggoTextStyle.bodySemibold)
                    .foregroundStyle(DoggoColor.ink)
            }
            .frame(maxWidth: .infinity)
            .padding(DoggoSpacing.lg)
            .background(DoggoColor.cardWhite, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(alignment: .topTrailing) {
                if type == .vaccinated {
                    Text("TRACKED")
                        .font(DoggoTextStyle.eyebrow)
                        .foregroundStyle(.white)
                        .padding(.horizontal, DoggoSpacing.xs + 2)
                        .padding(.vertical, 2)
                        .background(DoggoColor.marigold, in: Capsule())
                        .padding(DoggoSpacing.sm)
                }
            }
        }
        .buttonStyle(ScalePressButtonStyle())
    }

    // MARK: - Which medicine

    private var medicineList: some View {
        VStack(spacing: DoggoSpacing.lg) {
            ScrollView {
                VStack(spacing: DoggoSpacing.sm) {
                    ForEach(medicines) { medicineRow($0) }
                    Button("Something else") { go(to: .note(.medicated)) }
                        .font(DoggoTextStyle.bodySemibold)
                        .foregroundStyle(DoggoColor.marigoldDark)
                        .padding(DoggoSpacing.md)
                }
                .padding(.horizontal, DoggoSpacing.lg)
            }
            .scrollBounceBehavior(.basedOnSize)

            PillButton(title: picked.count > 1 ? "Mark \(picked.count) as given" : "Mark as given", action: giveDoses)
                .disabled(picked.isEmpty)
                .opacity(picked.isEmpty ? 0.45 : 1)
                .padding(.horizontal, DoggoSpacing.lg)
                .padding(.bottom, DoggoSpacing.sm)
        }
        .sensoryFeedback(.selection, trigger: picked)
    }

    private func medicineRow(_ schedule: MedicationSchedule) -> some View {
        let given = schedule.isCurrentlyGiven(in: entries)
        let due = MedicationSchedule.dueText(schedule.nextDueDate(in: entries))
        let isPicked = picked.contains(schedule.id)
        return Button {
            withAnimation(.snappy) { picked.formSymmetricDifference([schedule.id]) }
        } label: {
            HStack(spacing: DoggoSpacing.md) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(schedule.drugName)
                        .font(DoggoTextStyle.bodySemibold)
                        .foregroundStyle(DoggoColor.ink)
                    Text(given ? "Given. Next \(due.text)" : [schedule.dosage, "due \(due.text)"].filter { !$0.isEmpty }.joined(separator: " \u{00B7} "))
                        .font(DoggoTextStyle.caption)
                        .foregroundStyle(DoggoColor.inkMuted)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: DoggoSpacing.sm)
                Image(systemName: given || isPicked ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 24))
                    .foregroundStyle(given ? DoggoColor.statusDoneAccent : DoggoColor.marigold)
                    .contentTransition(.symbolEffect(.replace))
            }
            .padding(DoggoSpacing.lg)
            .background(DoggoColor.cardWhite, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(isPicked ? DoggoColor.marigold : .clear, lineWidth: 2)
            }
            .opacity(given ? 0.6 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(given)
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }

    private func giveDoses() {
        let given = medicines.filter { picked.contains($0.id) }
        guard !given.isEmpty else { return }
        for schedule in given { CareLog.giveDose(of: schedule, to: dog, in: modelContext) }
        finish(given.count == 1 ? "\(given[0].drugName) given \u{2713}" : "\(given.count) medicines given \u{2713}")
    }

    // MARK: - A note

    private func noteForm(_ type: CareEntryType) -> some View {
        VStack(spacing: DoggoSpacing.lg) {
            TextField(type.notePrompt, text: $note, axis: .vertical)
                .font(DoggoTextStyle.bodyRegular)
                .lineLimit(1...3)
                .autocorrectionDisabled(type != .injuryCheck)   // medicine names
                .focused($noteFocused)
                .padding(DoggoSpacing.md)
                .background(DoggoColor.cardWhite, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(DoggoColor.inputBorder, lineWidth: 2)
                }
                .accessibilityLabel("Note")
            PillButton(title: note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Log without a note" : "Save") {
                log(type)
            }
            .animation(.snappy, value: note.isEmpty)
        }
        .padding(.horizontal, DoggoSpacing.lg)
    }

    // MARK: - Saving

    private func log(_ type: CareEntryType) {
        CareLog.add(type, note: note, to: dog, in: modelContext)
        finish("\(type.title) logged \u{2713}")
    }

    private func finish(_ message: String) {
        dismiss()
        onLogged(message)
    }
}

extension CareEntryType {
    func noteQuestion(for dogName: String) -> String {
        switch self {
        case .fed: "What did \(dogName) eat?"
        case .medicated: "What did you give \(dogName)?"
        case .injuryCheck: "What did you see?"
        case .vaccinated: "Which vaccine was it?"
        }
    }

    var notePrompt: String {
        switch self {
        case .fed: "e.g. Rice and chicken"
        case .medicated: "e.g. Deworming tablet"
        case .injuryCheck: "e.g. Small cut on the left paw"
        case .vaccinated: "e.g. Anti-rabies"
        }
    }
}

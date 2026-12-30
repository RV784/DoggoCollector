//
//  CareHistoryView.swift
//  DoggoCollector
//
//  "See all" from the care timeline: every entry, grouped by day. Swipe one
//  (or tap Edit) to delete it, tap one to add or change its note.
//

import SwiftUI
import SwiftData

struct CareHistoryView: View {
    @Bindable var dog: CaughtDog

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var editing: CareEntry?
    @State private var isEditingNote = false
    @State private var note = ""

    var body: some View {
        let days = CareDay.days(from: dog.careEntries ?? [])
        NavigationStack {
            List {
                ForEach(days) { day in
                    Section(day.title()) {
                        ForEach(day.entries) { entry in
                            row(entry)
                                .swipeActions(allowsFullSwipe: false) {
                                    Button("Delete", role: .destructive) { remove([entry]) }
                                }
                        }
                        .onDelete { offsets in remove(offsets.map { day.entries[$0] }) }
                    }
                }
                .listRowBackground(DoggoColor.cardWhite)
            }
            .scrollContentBackground(.hidden)
            .background { LivingBackground() }
            .overlay {
                if days.isEmpty {
                    Text("Nothing logged for \(dog.name).")
                        .font(DoggoTextStyle.bodyRegular)
                        .foregroundStyle(DoggoColor.inkMuted)
                }
            }
            .navigationTitle("\(dog.name)\u{2019}s care")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(action: { dismiss() }) {
                        Label("Close", systemImage: "xmark").labelStyle(.iconOnly).foregroundStyle(DoggoColor.ink)
                    }
                }
                if !days.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) { EditButton().tint(DoggoColor.marigoldDark) }
                }
            }
        }
        .trackScreen("care_history")
        .alert(editing?.type.title ?? "", isPresented: $isEditingNote, presenting: editing) { entry in
            TextField(entry.type.notePrompt, text: $note)
                .autocorrectionDisabled(entry.type != .injuryCheck)   // medicine names
            Button("Save") {
                entry.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
                try? modelContext.save()
            }
            Button("Cancel", role: .cancel) {}
        } message: { entry in
            Text(entry.type.noteQuestion(for: dog.name))
        }
    }

    @ViewBuilder
    private func row(_ entry: CareEntry) -> some View {
        // A dose's note is the medicine it marked as given, so it stays as is.
        if entry.scheduleId != nil {
            label(entry)
        } else {
            Button {
                note = entry.note
                editing = entry
                isEditingNote = true
            } label: {
                label(entry)
            }
            .accessibilityHint("Edits the note")
        }
    }

    private func label(_ entry: CareEntry) -> some View {
        HStack(spacing: DoggoSpacing.md) {
            Image(systemName: entry.type.icon)
                .foregroundStyle(entry.type.fg)
                .frame(width: 36, height: 36)
                .background(entry.type.bg, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.type.title)
                    .font(DoggoTextStyle.bodySemibold)
                    .foregroundStyle(DoggoColor.ink)
                if !entry.note.isEmpty {
                    Text(entry.note)
                        .font(DoggoTextStyle.caption)
                        .foregroundStyle(DoggoColor.inkMuted)
                } else if entry.type != .fed {
                    Text("Add a note")
                        .font(DoggoTextStyle.caption)
                        .foregroundStyle(DoggoColor.marigoldDark)
                }
            }
            Spacer(minLength: DoggoSpacing.sm)
            Text(entry.timestamp.formatted(date: .omitted, time: .shortened))
                .font(DoggoTextStyle.caption)
                .foregroundStyle(DoggoColor.inkMuted)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func remove(_ entries: [CareEntry]) {
        withAnimation(.snappy) {
            for entry in entries { CareLog.remove(entry, from: dog, in: modelContext) }
        }
    }
}

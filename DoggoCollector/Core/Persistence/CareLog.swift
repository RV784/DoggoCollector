//
//  CareLog.swift
//  DoggoCollector
//
//  The one place care entries are added and removed, and the way they're read
//  back: a day at a time, because one line per tap runs to hundreds a month.
//

import Foundation
import SwiftData

enum CareLog {
    static func add(_ type: CareEntryType, note: String = "", to dog: CaughtDog, in context: ModelContext) {
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        context.insert(CareEntry(type: type, note: note, dog: dog))
        try? context.save()
        EventTracker.track("care_logged", ["dog_id": .id(dog.id), "type": .string(type.rawValue),
                                           "has_note": .bool(!note.isEmpty)])
    }

    /// Marks one medicine as given: its next dose, and its reminder, count
    /// from now.
    static func giveDose(of schedule: MedicationSchedule, to dog: CaughtDog, in context: ModelContext) {
        let note = [schedule.drugName, schedule.dosage].filter { !$0.isEmpty }.joined(separator: " \u{00B7} ")
        let entry = CareEntry(type: .medicated, note: note, dog: dog)
        entry.scheduleId = schedule.id
        context.insert(entry)
        try? context.save()
        // A past ward's reminders were cancelled when it was archived. Its
        // dossier can still be opened, so a dose logged there mustn't bring
        // them back.
        if dog.isActiveWard { MedicationReminder.reanchor(schedule, dogName: dog.name) }
        EventTracker.track("dose_given", ["dog_id": .id(dog.id), "schedule_id": .id(schedule.id),
                                          "drug": .string(schedule.drugName)])
    }

    /// Takes back an entry logged by mistake. Everything that reads the log
    /// follows: a dose removed makes its medicine due again, a vaccination
    /// removed leaves the shelter pass.
    static func remove(_ entry: CareEntry, from dog: CaughtDog, in context: ModelContext) {
        EventTracker.track("care_entry_deleted", ["dog_id": .id(dog.id), "type": .string(entry.typeRaw)])
        // Out of the list first, so no view is left drawing a deleted entry.
        dog.careEntries?.removeAll { $0.id == entry.id }
        context.delete(entry)
        try? context.save()
    }
}

/// Everything logged for one dog on one day.
struct CareDay: Identifiable {
    let date: Date
    /// Newest first.
    let entries: [CareEntry]

    var id: Date { date }

    /// Newest day first; days with nothing logged aren't there.
    static func days(from entries: [CareEntry], calendar: Calendar = .current) -> [CareDay] {
        Dictionary(grouping: entries) { calendar.startOfDay(for: $0.timestamp) }
            .map { CareDay(date: $0.key, entries: $0.value.sorted { $0.timestamp > $1.timestamp }) }
            .sorted { $0.date > $1.date }
    }

    func title(now: Date = .now, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        let style = Date.FormatStyle.dateTime.weekday(.abbreviated).day().month(.abbreviated)
        return date.formatted(calendar.isDate(date, equalTo: now, toGranularity: .year) ? style : style.year())
    }

    /// The kinds of care given that day, always in the same order.
    var types: [CareEntryType] {
        CareEntryType.allCases.filter { type in entries.contains { $0.type == type } }
    }

    /// "Fed twice · 3 doses given · Checked for injuries"
    var summary: String {
        types.map { type in
            let count = entries.count { $0.type == type }
            let times = switch count { case 1: ""; case 2: " twice"; default: " \(count) times" }
            return switch type {
            case .fed: "Fed" + times
            case .medicated: count == 1 ? "1 dose given" : "\(count) doses given"
            case .injuryCheck: "Checked for injuries" + times
            case .vaccinated: "Vaccinated" + times
            }
        }
        .joined(separator: " \u{00B7} ")
    }

    /// What was written about injuries and vaccinations. Doses carry the
    /// medicine's name in their note, which the summary already counts.
    var notes: [String] {
        entries.filter { $0.type == .injuryCheck || $0.type == .vaccinated }.map(\.note).filter { !$0.isEmpty }
    }
}

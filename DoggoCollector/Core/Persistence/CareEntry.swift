//
//  CareEntry.swift
//  DoggoCollector
//
//  One thing done for a ward: fed, medicated, checked for injuries or
//  vaccinated. Added and removed only through `CareLog`.
//

import Foundation
import SwiftData

@Model
final class CareEntry {
    var id: UUID = UUID()
    var typeRaw: String = CareEntryType.fed.rawValue
    var note: String = ""
    var timestamp: Date = Date.now
    var dog: CaughtDog?
    /// The medicine this dose belongs to; nil for everything else.
    var scheduleId: UUID? = nil

    init(type: CareEntryType, note: String = "", timestamp: Date = .now, dog: CaughtDog? = nil) {
        self.id = UUID()
        self.typeRaw = type.rawValue
        self.note = note
        self.timestamp = timestamp
        self.dog = dog
    }

    var type: CareEntryType {
        get { CareEntryType(rawValue: typeRaw) ?? .fed }
        set { typeRaw = newValue.rawValue }
    }
}

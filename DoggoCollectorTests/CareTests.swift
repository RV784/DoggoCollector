//
//  CareTests.swift
//  DoggoCollectorTests
//
//  Medicines, Today's Care and the shelter pass.
//

import SwiftData
import Testing
import UIKit
@testable import DoggoCollector

@MainActor
struct MedicineTests {
    private let hour: TimeInterval = 3600

    @Test func newMedicineIsDueStraightAway() throws {
        let pack = try TestPack()
        let dog = pack.dog(ward: true)
        let medicine = pack.medicine(for: dog, start: .now.addingTimeInterval(-60))
        #expect(!medicine.isCurrentlyGiven(in: dog.careEntries ?? []))
        #expect(TodaysCare.dueTodayCount(for: [dog]) == 1)
    }

    @Test func givingADoseClearsItUntilTheNextOne() throws {
        let pack = try TestPack()
        let dog = pack.dog(ward: true)
        let medicine = pack.medicine(for: dog, every: 12)
        let given = Date.now.addingTimeInterval(-60)
        pack.giveDose(of: medicine, to: dog, at: given)
        #expect(medicine.isCurrentlyGiven(in: dog.careEntries ?? []))
        #expect(TodaysCare.dueTodayCount(for: [dog]) == 0)
        #expect(abs(medicine.nextDueDate(in: dog.careEntries ?? []).timeIntervalSince(given) - 12 * hour) < 1)
    }

    @Test func anOldDoseMakesItDueAgain() throws {
        let pack = try TestPack()
        let dog = pack.dog(ward: true)
        let medicine = pack.medicine(for: dog, every: 8, start: .now.addingTimeInterval(-72 * hour))
        pack.giveDose(of: medicine, to: dog, at: .now.addingTimeInterval(-48 * hour))
        let rows = TodaysCare.rows(for: [dog])
        #expect(rows.count == 1)
        #expect(rows.first?.state == .overdue)
    }

    @Test func aDoseOfOneMedicineDoesNotCoverAnother() throws {
        let pack = try TestPack()
        let dog = pack.dog(ward: true)
        let first = pack.medicine(for: dog, start: .now.addingTimeInterval(-60))
        pack.medicine(for: dog, start: .now.addingTimeInterval(-60))
        pack.giveDose(of: first, to: dog)
        #expect(TodaysCare.dueTodayCount(for: [dog]) == 1)
    }

    @Test func endedCoursesAndPastWardsAreNotDue() throws {
        let pack = try TestPack()
        let ended = pack.dog("Ended", ward: true)
        pack.medicine(for: ended, start: .now.addingTimeInterval(-hour), end: .now.addingTimeInterval(-60))
        let adopted = pack.dog("Adopted", ward: true)
        pack.medicine(for: adopted, start: .now.addingTimeInterval(-hour))
        adopted.wardStatus = .adopted
        #expect(ended.activeMedicationSchedules.isEmpty)
        #expect(TodaysCare.dueTodayCount(for: [ended, adopted]) == 0)
    }

    @Test func aCourseLastsThroughItsEndDate() throws {
        let today = MedicationSchedule.endOfDay(.now)
        #expect(today > .now)
        #expect(Calendar.current.isDateInToday(today))
        let pack = try TestPack()
        let dog = pack.dog(ward: true)
        #expect(pack.medicine(for: dog, end: today).isActive)
    }

    @Test func drugNamesAreSuggestedWithoutDoses() {
        let matches = DrugNameDirectory.matches(for: "rimad")
        #expect(matches.contains { $0.name.lowercased().hasPrefix("rimadyl") })
        #expect(DrugNameDirectory.matches(for: "").isEmpty)
        #expect(DrugNameDirectory.matches(for: "zzzzqq").isEmpty)
        #expect(DrugNameDirectory.matches(for: "a").count <= 5)
    }
}

@MainActor
struct CareLogTests {
    private func entry(_ type: CareEntryType, _ note: String = "", at date: Date = .now) -> CareEntry {
        CareEntry(type: type, note: note, timestamp: date)
    }

    @Test func aDayReadsAsOneLine() throws {
        let noon = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: .now)!
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: noon)!
        let days = CareDay.days(from: [
            entry(.medicated, "Rimadyl", at: noon), entry(.fed, at: noon), entry(.medicated, "Doxy", at: noon),
            entry(.injuryCheck, "Cut on the paw", at: noon), entry(.fed, at: noon.addingTimeInterval(-3600)),
            entry(.vaccinated, at: yesterday), entry(.medicated, at: yesterday), entry(.fed, at: yesterday)
        ])
        #expect(days.map { $0.title() } == ["Today", "Yesterday"])
        #expect(days[0].summary == "Fed twice \u{00B7} 2 doses given \u{00B7} Checked for injuries")
        #expect(days[0].notes == ["Cut on the paw"])
        #expect(days[1].summary == "Fed \u{00B7} 1 dose given \u{00B7} Vaccinated")
        #expect(CareDay.days(from: []).isEmpty)
    }

    @Test func aMonthOfDosesStaysShort() throws {
        let start = Calendar.current.startOfDay(for: .now)
        let doses = (0..<180).map { entry(.medicated, at: start.addingTimeInterval(Double($0) * -4 * 3600)) }
        let days = CareDay.days(from: doses)
        #expect((30...32).contains(days.count))
        #expect(days.reduce(0) { $0 + $1.entries.count } == 180)
        #expect(days.map(\.date) == days.map(\.date).sorted(by: >))
    }

    @Test func removingADoseMakesItDueAgain() throws {
        let pack = try TestPack()
        let dog = pack.dog(ward: true)
        let medicine = pack.medicine(for: dog, start: .now.addingTimeInterval(-60))
        CareLog.giveDose(of: medicine, to: dog, in: pack.context)
        #expect(medicine.isCurrentlyGiven(in: dog.careEntries ?? []))
        #expect(dog.careEntries?.first?.note == "Rimadyl \u{00B7} 1 tablet")
        CareLog.remove(try #require(dog.careEntries?.first), from: dog, in: pack.context)
        #expect(!medicine.isCurrentlyGiven(in: dog.careEntries ?? []))
        #expect(TodaysCare.dueTodayCount(for: [dog]) == 1)
        #expect(try pack.count(CareEntry.self) == 0)
    }

    @Test func removingAVaccinationTakesItOffThePass() throws {
        let pack = try TestPack()
        let dog = pack.dog(ward: true)
        CareLog.add(.fed, to: dog, in: pack.context)
        CareLog.add(.vaccinated, note: "  Anti-rabies ", to: dog, in: pack.context)
        #expect(ShelterPassModel.make(dog: dog, username: "asha").vaxDone)
        #expect(ShelterPassModel.make(dog: dog, username: "asha").careLog.contains { $0.sub == "Anti-rabies" })
        CareLog.remove(try #require(dog.careEntries?.first { $0.type == .vaccinated }), from: dog, in: pack.context)
        #expect(!ShelterPassModel.make(dog: dog, username: "asha").vaxDone)
        #expect(dog.careEntries?.map(\.type) == [.fed])
    }
}

@MainActor
struct ShelterPassTests {
    @Test func passCarriesWhatIsKnown() throws {
        let pack = try TestPack()
        let dog = pack.dog("Laddu", ward: true, serial: 14)
        dog.sex = "Female"
        dog.sterilization = .done
        dog.assignedClinicName = "Cessna"
        pack.medicine(for: dog)
        for hour in 0..<8 {
            pack.context.insert(CareEntry(type: .fed, timestamp: .now.addingTimeInterval(Double(-hour) * 3600), dog: dog))
        }
        pack.context.insert(CareEntry(type: .vaccinated, dog: dog))

        let pass = ShelterPassModel.make(dog: dog, username: "asha")
        #expect(pass.serialDisplay == "#014")
        #expect(pass.sex == "Female")
        #expect(pass.sterDone && pass.vaxDone)
        #expect(pass.hasClinic)
        #expect(pass.medications.count == 1)
        #expect(pass.logCount == 9)
        #expect(pass.moreLabel == "+ 4 earlier entries")
    }

    @Test func passIsHonestAboutWhatIsNotKnown() throws {
        let pack = try TestPack()
        let pass = ShelterPassModel.make(dog: pack.dog(ward: true), username: "asha")
        #expect(!pass.sterKnown && !pass.vaxDone)
        #expect(pass.vaxLabel == "Not recorded")
        #expect(pass.sex == nil && !pass.hasClinic && pass.moreLabel == nil)
    }

    @Test func aSlashInTheNameStillMakesAFile() {
        #expect(ShelterPassModel.fileName(for: "Black/White: Jr") == "ShelterPass-Black-White- Jr.pdf")
    }

    @Test func passPrintsAsOnePagePDF() throws {
        let pack = try TestPack()
        let dog = pack.dog("Laddu", ward: true, image: TestImage.jpeg())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        let model = ShelterPassModel.make(dog: dog, username: "asha")
        #expect(CardRenderer.renderPDF(ShelterPassPrintDocument(model: model), size: CGSize(width: 612, height: 900), to: url))
        let pdf = try #require(CGPDFDocument(url as CFURL))
        #expect(pdf.numberOfPages == 1)
    }
}

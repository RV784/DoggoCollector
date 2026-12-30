//
//  GuardianUITests.swift
//  DoggoCollectorUITests
//
//  Looking after a dog: the pledge, dossier, medicines, records, the shelter
//  pass and saying goodbye.
//

import XCTest

@MainActor
final class GuardianUITests: AppTestCase {
    func testPledgeDossierAndCareLog() {
        openPack()
        catchDog("Laddu", shots: 1)
        openDog("Laddu")
        app.buttons["Care Mode"].tap()
        waitUntilTappable(app.buttons["I'll look out for them"], timeout: 15)
        shot("pledge")
        app.buttons["I'll look out for them"].tap()
        waitUntilTappable(app.buttons["Log Interaction"], timeout: 20)

        app.buttons["Log Interaction"].tap()
        waitUntilTappable(app.buttons["Fed"])
        shot("log interaction")
        app.buttons["Fed"].tap()

        let diet = button(startingWith: "DIETARY PROFILE")
        scrollTo(diet)
        diet.tap()
        fillAlert(with: "Rice, no bones")
        XCTAssertTrue(text(containing: "Rice, no bones").waitForExistence(timeout: 5)
                      || button(startingWith: "DIETARY PROFILE, Rice").exists)
        let sex = button(startingWith: "SEX")
        scrollTo(sex)
        sex.tap()
        app.buttons["Female"].tap()
        XCTAssertTrue(app.buttons["SEX, Female"].waitForExistence(timeout: 5))
        shot("dossier")
    }

    /// The log used to add a line per tap for ever, with no way to take one back.
    func testCareLogSumsUpTheDayAndMistakesCanBeDeleted() {
        openPack()
        catchDog("Chintu", shots: 1)
        openDog("Chintu")
        pledge("Chintu")
        for _ in 0..<2 {
            waitUntilTappable(app.buttons["Log Interaction"], timeout: 15)
            app.buttons["Log Interaction"].tap()
            waitUntilTappable(app.buttons["Fed"])
            app.buttons["Fed"].tap()
            XCTAssertTrue(app.buttons["Fed"].waitForNonExistence(timeout: 8))
        }
        app.buttons["Log Interaction"].tap()
        waitUntilTappable(app.buttons["Injury check"])
        app.buttons["Injury check"].tap()
        waitUntilTappable(app.buttons["Log without a note"])
        app.typeText("Cut on left paw")
        shot("injury note")
        app.buttons["Save"].firstMatch.tap()

        let all = app.buttons["See all care"]
        XCTAssertTrue(all.waitForExistence(timeout: 8))
        scrollTo(all)
        app.swipeUp(velocity: .slow)
        XCTAssertTrue(text(containing: "Fed twice \u{00B7} Checked for injuries").exists || button(containing: "Fed twice \u{00B7} Checked for injuries").exists)
        XCTAssertTrue(text(containing: "Cut on left paw").exists || button(containing: "Cut on left paw").exists)
        shot("care summary")
        all.tap()

        // Not `cells`: the day's heading counts as one of those.
        let rows = app.collectionViews.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Fed' OR label BEGINSWITH 'Injury check'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 8))
        XCTAssertEqual(rows.count, 3)
        shot("care history")
        rows.element(boundBy: 1).swipeLeft()
        shot("deleting")
        app.buttons["Delete"].firstMatch.tap()
        let two = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == 2"), object: rows)
        XCTAssertEqual(XCTWaiter.wait(for: [two], timeout: 8), .completed, "The entry wasn't deleted")
        // The note can be changed afterwards.
        rows.element(boundBy: 0).tap()
        fillAlert(with: "Healed")
        XCTAssertTrue(text(containing: "Healed").waitForExistence(timeout: 5) || button(containing: "Healed").exists)
        shot("after deleting")
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(button(containing: "Fed \u{00B7} Checked for injuries").waitForExistence(timeout: 8))
    }

    /// "Medicated" used to log something that left every medicine still due.
    func testMedicatedMarksTheMedicineAsGiven() {
        openPack()
        catchDog("Simba", shots: 1)
        openDog("Simba")
        pledge("Simba")

        // With no medicines set up it asks what was given.
        app.buttons["Log Interaction"].tap()
        waitUntilTappable(app.buttons["Medicated"])
        app.buttons["Medicated"].tap()
        XCTAssertTrue(app.staticTexts["What did you give Simba?"].waitForExistence(timeout: 5))
        app.buttons["Back to the choices"].tap()
        waitUntilTappable(app.buttons["Fed"])
        app.buttons["Fed"].tap()
        XCTAssertTrue(app.buttons["Fed"].waitForNonExistence(timeout: 8))

        addMedicine("Doxycycline")
        XCTAssertTrue(button(startingWith: "Give Doxycycline").waitForExistence(timeout: 8))
        addMedicine("Meloxicam")
        XCTAssertTrue(button(startingWith: "Give Meloxicam").waitForExistence(timeout: 8))
        waitUntilTappable(app.buttons["Log Interaction"])
        app.buttons["Log Interaction"].tap()
        waitUntilTappable(app.buttons["Medicated"])
        app.buttons["Medicated"].tap()
        XCTAssertTrue(app.staticTexts["Which medicine?"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Mark as given"].isEnabled, "Two are due, so neither should be assumed")
        button(startingWith: "Meloxicam, 5 ml").tap()
        shot("which medicine")
        app.buttons["Mark as given"].tap()
        XCTAssertTrue(app.buttons["Meloxicam given"].firstMatch.waitForExistence(timeout: 8), "The medicine is still due")
        XCTAssertTrue(app.buttons["Give Doxycycline"].exists, "The other medicine was marked as given too")
        shot("one medicine given")
    }

    func testMedicineFromFirstDoseToTheEndOfTheCourse() {
        openPack()
        catchDog("Tiger", shots: 1)
        openDog("Tiger")
        pledge("Tiger")
        let track = app.buttons["Track a medication"]
        scrollTo(track)
        track.tap()
        let name = app.textFields["Start typing a name\u{2026}"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Rimad")
        let suggestion = button(startingWith: "Rimadyl")
        XCTAssertTrue(suggestion.waitForExistence(timeout: 5), "No drug names were suggested")
        shot("drug suggestions")
        suggestion.tap()
        let dose = app.textFields["e.g. as written on the prescription"]
        dose.tap()
        dose.typeText("1 tablet")
        app.buttons["More hours"].tap()
        XCTAssertTrue(app.staticTexts["14 hrs"].exists)
        app.swipeUp()
        app.buttons["Save schedule"].tap()
        if app.buttons["Not now"].waitForExistence(timeout: 4) {
            shot("reminder question")
            app.buttons["Not now"].tap()
        }
        let give = button(startingWith: "Give Rimadyl")
        XCTAssertTrue(give.waitForExistence(timeout: 10))
        scrollTo(give)
        shot("medicine due")
        give.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Rimadyl' AND label ENDSWITH 'given'")).firstMatch.waitForExistence(timeout: 8))

        app.buttons.matching(NSPredicate(format: "label CONTAINS 'NEXT'")).firstMatch.tap()
        let end = app.buttons["End this course"]
        scrollTo(end, swipes: 3)
        end.tap()
        XCTAssertTrue(app.buttons["Track a medication"].waitForExistence(timeout: 5))
    }

    /// Turning "Ongoing" off used to end the course the moment it was saved.
    func testAMedicineWithAnEndDateStays() {
        openPack()
        catchDog("Bruno", shots: 1)
        openDog("Bruno")
        pledge("Bruno")
        addMedicine("Doxycycline", ongoing: false)
        XCTAssertTrue(button(startingWith: "Give Doxycycline").waitForExistence(timeout: 8),
                      "The medicine disappeared as soon as it was saved")
        app.buttons["Back to photos"].firstMatch.tap()
        app.buttons["Back"].tap()
        let chip = app.buttons.matching(NSPredicate(format: "label CONTAINS 'due today'")).firstMatch
        waitUntilTappable(chip)
        shot("dose due on the pack")
        chip.tap()
        let give = button(startingWith: "Give Doxycycline")
        XCTAssertTrue(give.waitForExistence(timeout: 8))
        shot("today's care")
        give.tap()
        XCTAssertTrue(app.buttons["Doxycycline given"].firstMatch.waitForExistence(timeout: 5))
    }

    func testAddingAMedicalRecord() {
        openPack()
        catchDog("Moti", shots: 1)
        openDog("Moti")
        pledge("Moti")
        let records = button(startingWith: "MEDICAL RECORDS")
        scrollTo(records)
        records.tap()
        let add = app.buttons["Add medical record"]
        scrollTo(add)
        add.tap()
        waitUntilTappable(app.buttons["Photo library"])
        shot("add record")
        app.buttons["Photo library"].tap()
        pickPhotos(1)
        XCTAssertTrue(text(containing: "attached").waitForExistence(timeout: 15))
        shot("record details")
        app.buttons["Prescription"].tap()
        let save = app.buttons["Save record"]
        scrollTo(save, swipes: 4)
        XCTAssertTrue(save.isHittable, "Save record can't be reached")
        save.tap()
        let tile = button(startingWith: "Prescription")
        XCTAssertTrue(tile.waitForExistence(timeout: 5))
        tile.tap()
        sleep(2)
        shot("record opened")
    }

    func testChoosingAClinic() {
        openPack()
        catchDog("Chikku", shots: 1)
        openDog("Chikku")
        pledge("Chikku")
        let clinic = button(startingWith: "ASSIGNED CLINIC")
        scrollTo(clinic)
        XCTAssertTrue(clinic.waitForExistence(timeout: 5))
        clinic.tap()
        XCTAssertTrue(app.textFields["Search clinics"].waitForExistence(timeout: 10))
        let first = app.buttons.matching(NSPredicate(format: "label CONTAINS ' km' OR label CONTAINS ' m'")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 30), "No clinics were found")
        shot("clinic picker")
        first.tap()
        XCTAssertTrue(app.buttons["Call Chikku's clinic"].waitForExistence(timeout: 8))
        XCTAssertFalse(text(containing: "Nuclear").exists, "A human scan centre was assigned as the vet")
    }

    func testShelterPass() {
        openPack()
        catchDog("Rani", shots: 2)
        openDog("Rani")
        pledge("Rani")
        app.buttons["Back to photos"].firstMatch.tap()
        app.buttons["Make poster or shelter pass"].tap()
        app.buttons["Make shelter pass"].tap()
        waitUntilTappable(app.buttons["Close"], timeout: 15)
        sleep(3)
        XCTAssertTrue(text(containing: "Rani").exists)
        shot("shelter pass")
        app.swipeUp()
        shot("shelter pass, lower half")
        app.buttons["Share"].tap()
        checkShareSheet("sharing the pass")
        app.buttons["Close"].tap()
        XCTAssertTrue(app.buttons["Add photos"].waitForExistence(timeout: 5))
    }

    func testAnAdoptedDogMovesToPastWards() {
        openPack()
        catchDog("Sheru", shots: 1)
        openDog("Sheru")
        pledge("Sheru")
        app.buttons["More"].tap()
        app.buttons["Adopted"].firstMatch.tap()
        waitUntilTappable(app.buttons["Care"])
        app.buttons["Back"].tap()
        let wards = button(startingWith: "Guardian Wards")
        waitUntilTappable(wards)
        shot("pack with wards")
        wards.tap()
        let past = button(startingWith: "View Past Wards")
        scrollTo(past, swipes: 4)
        past.tap()
        XCTAssertTrue(card("Sheru").waitForExistence(timeout: 5))
        shot("past wards")
    }
}

extension AppTestCase {
    func addMedicine(_ name: String, ongoing: Bool = true) {
        // "+ Add" once there's already a medicine.
        let track = app.buttons["Track a medication"].exists ? app.buttons["Track a medication"] : app.buttons["+ Add"]
        scrollTo(track)
        track.tap()
        let field = app.textFields["Start typing a name\u{2026}"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(name)
        let dose = app.textFields["e.g. as written on the prescription"]
        dose.tap()
        dose.typeText("5 ml")
        app.swipeUp()
        if !ongoing { app.switches["Ongoing"].firstMatch.exists ? app.switches["Ongoing"].firstMatch.tap() : app.buttons["Ongoing"].tap() }
        shot("medicine form")
        let save = app.buttons["Save schedule"]
        scrollTo(save, swipes: 3)
        save.tap()
        if app.buttons["Not now"].waitForExistence(timeout: 4) { app.buttons["Not now"].tap() }
    }
}

//
//  PosterUITests.swift
//  DoggoCollectorUITests
//

import XCTest

@MainActor
final class PosterUITests: AppTestCase {
    private func makePoster(for name: String, purpose: String) {
        openPack()
        catchDog(name, shots: 1)
        openDog(name)
        pickLibraryPhotos(3)
        XCTAssertTrue(text(containing: "4 Items").waitForExistence(timeout: 20))
        app.buttons["Make poster"].tap()
        waitUntilTappable(app.buttons["Make the poster"], timeout: 15)
        XCTAssertTrue(app.buttons["Found poster"].isSelected, "A dog nobody looks after should start on Found")
        app.buttons["\(purpose) poster"].tap()
        shot("before \(purpose)")
        app.buttons["Make the poster"].tap()
        waitUntilTappable(app.buttons["Share to status"], timeout: 40)
        sleep(1)
        shot("\(purpose) poster")
    }

    func testMissingPoster() {
        makePoster(for: "Kalu", purpose: "Missing")

        // No number yet: sharing has to ask first.
        app.buttons["Share to status"].tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5),
                      "A Missing poster can go out without a phone number")
        shot("asked for a number")
        app.alerts.buttons["Add number"].tap()

        let phone = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Phone number' AND (elementType == 49 OR elementType == 52)")).firstMatch
        XCTAssertTrue(phone.waitForExistence(timeout: 5), "There's nowhere to type the number")
        scrollTo(phone, swipes: 4)
        // A lost digit here would send people to the wrong number.
        for number in ["98450 12345", "9845012345", "+91 98867 04412", "080 2345 6789", "9900011122"] {
            phone.tap()
            phone.typeText(number)
            XCTAssertEqual(phone.value as? String, number)
            shot("details")
            if number != "9900011122" {
                phone.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: number.count))
            }
        }
        app.buttons["Done"].firstMatch.tap()
        waitUntilTappable(app.buttons["Share to status"])
        shot("Missing poster with number")
    }

    func testFoundPosterToolsAndSharing() {
        makePoster(for: "Goldie", purpose: "Found")
        app.buttons["Colour"].tap()
        sleep(1)
        shot("colours")
        app.swipeDown(velocity: .fast)
        if app.buttons["Layout"].waitForExistence(timeout: 5) {
            app.buttons["Layout"].tap()
            sleep(1)
            shot("layouts")
            app.swipeDown(velocity: .fast)
        }
        waitUntilTappable(app.buttons["Share to status"])
        app.buttons["Share to status"].tap()
        app.alerts.buttons["Share without a number"].tap()
        checkShareSheet("sharing the poster")
        waitUntilTappable(app.buttons["Share to status"])
        shot("Found poster without a number")
    }

    /// The breed on a poster can be wrong, so the tags have to be changeable.
    func testTagsCanBeChanged() {
        makePoster(for: "Nugget", purpose: "Found")
        app.buttons["Edit details"].tap()

        // Taken off, it stays on offer; put back, it can be reworded.
        addTag("Pug, male", at: 1)
        app.buttons["Remove tag 1"].tap()
        XCTAssertTrue(app.textFields["Tag 1"].waitForNonExistence(timeout: 5))
        app.buttons["Pug, male"].tap()
        let first = app.textFields["Tag 1"]
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        first.tap()
        first.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 9) + "Indie, male")
        XCTAssertEqual(first.value as? String, "Indie, male")

        addTag("White paws", at: 2)
        addTag("Red collar", at: 3)
        XCTAssertFalse(app.buttons["Write your own"].exists, "Only three tags fit")
        // One too long to fit stops growing instead of being cut off on the poster.
        let third = app.textFields["Tag 3"]
        third.typeText(" with a little silver bell")
        XCTAssertEqual(third.value as? String, "Red collar with a litt")
        third.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12))
        shot("tags")
        app.navigationBars.buttons["Done"].tap()   // the keyboard has a Done too
        waitUntilTappable(app.buttons["Share to status"])
        for tag in ["Indie, male", "White paws", "Red collar"] {
            XCTAssertTrue(app.staticTexts[tag].exists, "\(tag) isn't on the poster")
        }
        XCTAssertFalse(app.staticTexts["Pug, male"].exists)
        shot("poster with new tags")
    }

    private func addTag(_ text: String, at place: Int) {
        app.buttons["Write your own"].tap()
        let field = app.textFields["Tag \(place)"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "There's nowhere to type a tag")
        field.tap()
        field.typeText(text)
        XCTAssertEqual(field.value as? String, text)
    }

    func testAdoptPoster() {
        makePoster(for: "Bholu", purpose: "Adopt")
        app.buttons["Close"].tap()
    }
}

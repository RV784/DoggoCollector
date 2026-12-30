//
//  AroundTheAppUITests.swift
//  DoggoCollectorUITests
//
//  Nearby Care, the map, profile, settings and deleting the account.
//

import XCTest

@MainActor
final class AroundTheAppUITests: AppTestCase {
    func testNearbyCare() {
        openPack()
        app.buttons["Care"].tap()
        XCTAssertTrue(app.staticTexts["Nearby Care"].waitForExistence(timeout: 10))
        let place = app.buttons.matching(NSPredicate(format: "label CONTAINS ' km' OR label CONTAINS ' m'")).firstMatch
        XCTAssertTrue(place.waitForExistence(timeout: 30), "No vets were listed")
        shot("vets")
        app.buttons["Shelters & NGOs"].tap()
        sleep(4)
        shot("shelters")
        app.buttons["Vets"].tap()
        XCTAssertTrue(place.waitForExistence(timeout: 30))
        place.tap()
        XCTAssertTrue(app.buttons["Open in Maps"].waitForExistence(timeout: 5))
        shot("vet details")
    }

    func testMapPinsAndNeighborhood() {
        openPack()
        catchDog("Mapsy", shots: 1)
        app.buttons["Map"].tap()
        XCTAssertTrue(text(containing: "Locations are rounded").waitForExistence(timeout: 10))
        sleep(3)
        shot("map")
        app.buttons["Neighborhood"].tap()
        sleep(5)
        shot("neighborhood")
        app.buttons["Mine"].tap()
        app.buttons["Back"].tap()
        waitUntilTappable(app.buttons["Catch a doggo"])
    }

    func testProfileAndSettings() {
        openPack()
        app.buttons["Care"].tap()
        app.buttons["Profile"].tap()
        shot("profile")
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Settings'")).firstMatch.tap()
        let username = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Username'")).firstMatch
        XCTAssertTrue(username.waitForExistence(timeout: 5))
        shot("settings")
        username.tap()
        fillAlert(with: "ashak")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'ashak'")).firstMatch.waitForExistence(timeout: 5))
        let save = app.switches["Save to Photos"].firstMatch
        XCTAssertTrue(save.exists)
        let before = save.value as? String
        for expected in [before == "1" ? "0" : "1", before] {
            save.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            sleep(1)
            XCTAssertEqual(save.value as? String, expected, "The switch didn't move")
        }
        app.swipeUp()
        shot("settings, lower half")
        XCTAssertFalse(app.buttons["Add dummy dogs"].exists, "Test tools are showing")
        app.buttons["Back"].firstMatch.tap()
        app.buttons["Back"].firstMatch.tap()
        app.buttons["Back"].firstMatch.tap()
        XCTAssertTrue(text(containing: "ASHAK").waitForExistence(timeout: 5))
    }

    /// Only as far as the sign-in choices: a test can't use a real account.
    func testSignInScreenOffersAppleAndGoogle() {
        app.launchArguments = ["-requireSignIn"]
        app.launch()
        let start = app.buttons["Welcome. Get started"]
        waitUntilTappable(start, timeout: 40)
        start.tap()
        let apple = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Apple'")).firstMatch
        let google = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Google'")).firstMatch
        waitUntilTappable(apple)
        waitUntilTappable(google)
        shot("sign in")
    }

    /// Needs the camera refused: `simctl privacy <device> revoke camera com.DoggoCollector`.
    func testARefusedCameraSaysSo() throws {
        openPack()
        app.buttons["Catch a doggo"].tap()
        let settings = app.buttons["Open Settings"]
        guard settings.waitForExistence(timeout: 6) else { throw XCTSkip("The camera is allowed on this simulator") }
        shot("camera refused")
        XCTAssertFalse(app.buttons["Take photo"].isEnabled)
        app.buttons["Close camera"].tap()
        waitUntilTappable(app.buttons["Catch a doggo"])
    }

    func testEdgeSwipeGoesBack() {
        openPack()
        app.buttons["Care"].tap()
        XCTAssertTrue(app.staticTexts["Nearby Care"].waitForExistence(timeout: 10))
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.002, dy: 0.5))
        edge.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)))
        waitUntilTappable(app.buttons["Catch a doggo"])
    }

    /// Runs last (the name sorts after the others): it empties the pack.
    func testZDeletingTheAccountStartsAgain() {
        openPack()
        app.buttons["Care"].tap()
        app.buttons["Profile"].tap()
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Settings'")).firstMatch.tap()
        let delete = app.buttons["Delete account"]
        scrollTo(delete)
        delete.tap()
        shot("delete account question")
        app.alerts.buttons.matching(NSPredicate(format: "label CONTAINS 'Delete'")).firstMatch.tap()
        XCTAssertTrue(app.buttons["Welcome. Get started"].waitForExistence(timeout: 20))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Welcome. Get started"].waitForExistence(timeout: 20), "The old account came back")

        // A new account opens straight onto its empty pack.
        signUp(as: "meera")
        XCTAssertTrue(app.staticTexts["Your pack starts here"].waitForExistence(timeout: 10))
        waitUntilTappable(app.buttons["Catch a doggo"], timeout: 10)
        shot("new empty pack")
        XCTAssertTrue(text(containing: "MEERA").exists)
    }
}

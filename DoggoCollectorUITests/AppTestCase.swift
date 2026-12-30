//
//  AppTestCase.swift
//  DoggoCollectorUITests
//
//  Uses the app the way a person does. Every test makes its own dog, so the
//  tests can run in any order on a simulator that already has a pack.
//
//  Before running: allow location, camera and adding photos for the app, set
//  the simulator's location, and put a few photos in its library.
//

import XCTest

@MainActor
class AppTestCase: XCTestCase {
    let app = XCUIApplication()

    override func setUp() async throws {
        continueAfterFailure = false
        app.launchArguments = ["-hasSeenCameraSafetyTip", "YES", "-hasSeenNeighborhoodConsent", "YES"]
    }

    // MARK: - Getting around

    /// Launches and lands on the Pack, signing up first on a new install.
    func openPack() {
        app.launch()
        let welcome = app.buttons["Welcome. Get started"]
        let catchButton = app.buttons["Catch a doggo"]
        waitForEither(welcome, catchButton, timeout: 40)
        if !catchButton.exists { signUp() }
        waitUntilTappable(catchButton, timeout: 30)
    }

    func signUp(as name: String = "asha") {
        app.buttons["Welcome. Get started"].tap()
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "The username step didn't open")
        field.tap()
        field.typeText(name)
        shot("choosing a username")
        // The simulator's keyboard comes and goes and moves the button.
        let go = app.buttons["Let's go"]
        for _ in 0..<4 where go.exists {
            sleep(1)
            if go.exists, go.isHittable { go.tap() }
            if go.waitForNonExistence(timeout: 4) { break }
        }
    }

    func openCamera() {
        app.buttons["Catch a doggo"].tap()
        allowIfAsked()
        waitUntilTappable(app.buttons["Take photo"])
    }

    /// Takes a burst, names the dog and adds it to the pack.
    func catchDog(_ name: String, shots: Int = 2) {
        openCamera()
        takeBurst(shots)
        rename(to: name)
        let add = app.buttons["Add \(name) to your pack"]
        waitUntilTappable(add)
        add.tap()
        XCTAssertTrue(card(name).waitForExistence(timeout: 15), "\(name) isn't in the pack")
        waitUntilTappable(app.buttons["Catch a doggo"])
    }

    func takeBurst(_ shots: Int) {
        for _ in 0..<shots { app.buttons["Take photo"].tap() }
        let stack = app.buttons["Finish catch with \(shots) photos"]
        waitUntilTappable(stack, timeout: 20)
        stack.tap()
        XCTAssertTrue(app.staticTexts["Gotcha!"].waitForExistence(timeout: 30), "The Gotcha screen didn't open")
    }

    func rename(to name: String) {
        let pill = button(startingWith: "Name:")
        waitUntilTappable(pill)
        pill.tap()
        fillAlert(with: name)
    }

    /// Types through the app, not the field: asked to tap or type into the
    /// alert's field, XCUITest can take the alert for an interruption and press
    /// its Cancel. The field is already focused, with the cursor at the end.
    func fillAlert(with text: String) {
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        let field = alert.textFields.firstMatch
        let old = (field.value as? String) ?? ""
        sleep(1)
        let clear = old == field.placeholderValue ? 0 : old.count
        app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: clear) + text)
        XCTAssertEqual(field.value as? String, text)
        // The simulator's keyboard comes and goes, moving the alert under the
        // tap: wait for it to settle, and tap again if it was missed.
        for _ in 0..<3 where alert.exists {
            sleep(1)
            let save = alert.buttons["Save"]
            guard save.exists, save.isHittable else { continue }
            save.tap()
            if alert.waitForNonExistence(timeout: 3) { break }
        }
        XCTAssertFalse(alert.exists)
    }

    func openDog(_ name: String) {
        scrollTo(card(name))
        card(name).tap()
        XCTAssertTrue(app.buttons["Add photos"].waitForExistence(timeout: 10), "\(name)'s gallery didn't open")
    }

    /// Becomes the dog's guardian from its gallery; lands on the dossier.
    func pledge(_ name: String) {
        app.buttons["Care Mode"].tap()
        let yes = app.buttons["I'll look out for them"]
        waitUntilTappable(yes, timeout: 15)
        yes.tap()
        waitUntilTappable(app.buttons["Log Interaction"], timeout: 20)
    }

    // MARK: - Finding things

    func card(_ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
    }

    func button(containing text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    func button(startingWith text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", text)).firstMatch
    }

    func text(containing words: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }

    func scrollTo(_ element: XCUIElement, swipes: Int = 8) {
        for _ in 0..<swipes where !(element.exists && element.isHittable) { app.swipeUp(velocity: .slow) }
    }

    // MARK: - Waiting

    func waitUntilTappable(_ element: XCUIElement, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) {
        let ready = expectation(for: NSPredicate(format: "exists == true AND isHittable == true AND isEnabled == true"),
                                evaluatedWith: element)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: timeout), .completed,
                       "\(element) can't be tapped", file: file, line: line)
    }

    func waitForEither(_ first: XCUIElement, _ second: XCUIElement, timeout: TimeInterval) {
        let either = expectation(for: NSPredicate { _, _ in first.exists || second.exists }, evaluatedWith: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [either], timeout: timeout), .completed, "The app didn't finish opening")
    }

    /// Answers iOS's own permission question, if one is up.
    func allowIfAsked() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for title in ["Allow While Using App", "Allow", "OK"] where springboard.alerts.buttons[title].exists {
            springboard.alerts.buttons[title].tap()
        }
    }

    /// iOS's share sheet has to have something in it, then goes away.
    func checkShareSheet(_ name: String) {
        let copy = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Copy' OR label BEGINSWITH 'Save'")).firstMatch
        let filled = copy.waitForExistence(timeout: 25)
        shot(name)
        XCTAssertTrue(filled, "The share sheet is empty")
        // The sheet's own ✕, not one on the screen behind it.
        let close = app.buttons["header.closeButton"].firstMatch
        for _ in 0..<3 where copy.exists {
            if close.exists, close.isHittable { close.tap() } else { app.swipeDown(velocity: .fast) }
            if copy.waitForNonExistence(timeout: 4) { break }
        }
    }

    func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

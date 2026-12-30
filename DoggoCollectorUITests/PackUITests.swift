//
//  PackUITests.swift
//  DoggoCollectorUITests
//
//  Catching dogs, their galleries and the photo viewer.
//

import XCTest

@MainActor
final class CatchUITests: AppTestCase {
    func testCatchingANewDog() {
        openPack()
        catchDog("Momo", shots: 3)
        shot("pack with Momo")
        openDog("Momo")
        XCTAssertTrue(text(containing: "3 Items").waitForExistence(timeout: 5))
        shot("Momo's gallery")
    }

    func testDiscardingABurstSavesNothing() {
        openPack()
        openCamera()
        takeBurst(2)
        rename(to: "Ghosty")
        shot("Who's this")
        app.buttons["Discard photos"].tap()
        waitUntilTappable(app.buttons["Catch a doggo"])
        XCTAssertFalse(card("Ghosty").exists)
    }

    func testAddingABurstToADogInThePack() {
        openPack()
        catchDog("Pepper", shots: 1)
        openCamera()
        takeBurst(2)
        let pepper = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Pepper' AND NOT label CONTAINS 'Looks like'")).firstMatch
        XCTAssertTrue(pepper.waitForExistence(timeout: 10))
        // With a big pack the dog may be further along the row.
        let row = app.staticTexts["Who's this?"].coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 300, dy: 60))
        for _ in 0..<8 where pepper.frame.maxX > app.frame.width {
            row.press(forDuration: 0.05, thenDragTo: row.withOffset(CGVector(dx: -250, dy: 0)))
            sleep(1)
        }
        waitUntilTappable(pepper)
        pepper.tap()
        let add = app.buttons["Add 2 photos to Pepper"]
        waitUntilTappable(add)
        shot("adding to Pepper")
        add.tap()
        waitUntilTappable(app.buttons["Catch a doggo"])
        openDog("Pepper")
        XCTAssertTrue(text(containing: "3 Items").waitForExistence(timeout: 5))
    }

    func testSafetyTipAndClosingTheCamera() {
        app.launchArguments = ["-hasSeenNeighborhoodConsent", "YES"]
        openPack()
        openCamera()
        if app.buttons["Got it"].waitForExistence(timeout: 3) {
            shot("camera safety tip")
            app.buttons["Got it"].tap()
        }
        app.buttons["Whistle"].tap()
        shot("camera")
        app.buttons["Close camera"].tap()
        waitUntilTappable(app.buttons["Catch a doggo"])
    }

    func testTheCameraStopsAtTwelveShots() {
        openPack()
        openCamera()
        let shutter = app.buttons["Take photo"]
        for _ in 0..<12 { shutter.tap() }
        XCTAssertTrue(app.buttons["Finish catch with 12 photos"].waitForExistence(timeout: 20))
        XCTAssertFalse(shutter.isEnabled)
        app.buttons["Close camera"].tap()
    }
}

@MainActor
final class GalleryUITests: AppTestCase {
    func testRenamingAndCorrectingTheBreed() {
        openPack()
        catchDog("Rusty", shots: 1)
        openDog("Rusty")
        app.buttons["More"].tap()
        app.buttons["Rename"].tap()
        fillAlert(with: "Rustam")
        XCTAssertTrue(app.staticTexts["Rustam"].waitForExistence(timeout: 5))
        app.buttons["More"].tap()
        app.buttons["Edit breed"].tap()
        fillAlert(with: "Rajapalayam")
        app.buttons["Back"].tap()
        let card = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Rustam' AND label CONTAINS 'Rajapalayam'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10), "The pack card doesn't show the new name and breed")
    }

    func testViewingAndDeletingPhotos() {
        openPack()
        catchDog("Simba", shots: 3)
        openDog("Simba")
        let second = app.buttons["Photo 2 of 3"]
        scrollTo(second, swipes: 3)
        second.tap()
        waitUntilTappable(app.buttons["Delete photo"])
        shot("photo viewer")
        app.swipeLeft()
        app.buttons["Delete photo"].tap()
        app.buttons["Delete Photo"].tap()
        waitUntilTappable(app.buttons["Back"])
        app.buttons["Back"].tap()
        XCTAssertTrue(app.buttons["Photo 1 of 2"].waitForExistence(timeout: 10))
    }

    func testSharingAPhoto() {
        openPack()
        catchDog("Coco", shots: 1)
        openDog("Coco")
        let photo = app.buttons["Photo 1 of 1"]
        scrollTo(photo, swipes: 3)
        photo.tap()
        waitUntilTappable(app.buttons["Share"])
        app.buttons["Share"].tap()
        XCTAssertTrue(text(containing: "Share Coco").waitForExistence(timeout: 10))
        shot("share card")
        app.buttons["Save photo"].tap()
        allowIfAsked()
        XCTAssertTrue(app.buttons["Saved!"].waitForExistence(timeout: 8), "Nothing says the card was saved")
        app.buttons["Share to Story"].tap()   // no Facebook App ID: the share sheet
        checkShareSheet("sharing the card")
    }

    func testAddingPhotosWithTheCameraAndTheLibrary() {
        openPack()
        catchDog("Biscuit", shots: 1)
        openDog("Biscuit")
        app.buttons["Take a photo of Biscuit"].tap()
        waitUntilTappable(app.buttons["Take photo"])
        app.buttons["Take photo"].tap()
        XCTAssertTrue(text(containing: "2 Items").waitForExistence(timeout: 15))
        pickLibraryPhotos(2)
        XCTAssertTrue(text(containing: "4 Items").waitForExistence(timeout: 20))
        shot("gallery with library photos")
    }
}

extension AppTestCase {
    /// Photos' own picker, on its newest photos.
    func pickLibraryPhotos(_ count: Int) {
        app.buttons["Add photos"].tap()
        pickPhotos(count)
    }

    func pickPhotos(_ count: Int) {
        let photos = app.images.matching(NSPredicate(format: "label BEGINSWITH 'Photo,'"))
        XCTAssertTrue(photos.firstMatch.waitForExistence(timeout: 30), "The photo library didn't open")
        sleep(1)   // its "Private Access" card slides in and moves the photos
        for index in 0..<count { photos.element(boundBy: index).tap() }
        let done = app.buttons["Done"]
        for _ in 0..<3 where !(done.exists && done.isEnabled) { photos.firstMatch.tap() }
        done.tap()
    }
}

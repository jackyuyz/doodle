import XCTest

@MainActor final class EditorTests: XCTestCase {
    func testPencilKitRoundTrip() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let key = UUID().uuidString
        print("Synthetic page: \(key)")
        app.launchEnvironment["DOODLE_TEST_PAGE"] = key
        app.launch()
        let count = app.staticTexts["inkCount"]
        let saved = app.staticTexts["saveState"]
        func check(_ label: String) {
            XCTAssertTrue(count.label == label || count.wait(for: \.label, toEqual: label, timeout: 4), "Expected \(label), saw \(count.label)")
            XCTAssertTrue(saved.label == "Saved locally" || saved.wait(for: \.label, toEqual: "Saved locally", timeout: 6))
        }
        func draw(_ x: Double, _ y: Double, _ endX: Double, _ endY: Double) {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: endX, dy: endY))
            start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0)
        }

        XCTAssertTrue(count.waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons["pencil.tip"].label, "Pen")
        XCTAssertEqual(app.buttons["lasso"].label, "Lasso")
        XCTAssertEqual(app.buttons["eraser"].label, "Stroke Eraser")
        XCTAssertEqual(app.buttons["options"].label, "Page Options")
        XCTAssertEqual(app.textViews.firstMatch.label, "Note text")
        app.buttons["sync"].tap()
        XCTAssertTrue(app.staticTexts["Page Sync"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Import Invitation…"].exists)
        XCTAssertFalse(app.buttons["Connect"].isEnabled)
        app.buttons["Done"].tap()
        check("0 strokes")
        draw(0.3, 0.46, 0.55, 0.46)
        check("1 stroke")
        draw(0.3, 0.51, 0.55, 0.51)
        check("2 strokes")
        app.buttons["eraser"].tap()
        draw(0.4, 0.43, 0.4, 0.48)
        check("1 stroke")
        app.buttons["undoInk"].tap()
        check("2 strokes")
        app.buttons["redoInk"].tap()
        check("1 stroke")
        app.buttons["undoInk"].tap()
        check("2 strokes")
        app.buttons["options"].tap()
        XCTAssertTrue(app.buttons["Import Ink"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Export Ink"].exists)
        XCTAssertTrue(app.buttons["Show Stroke IDs"].exists)
        app.buttons["Insert Sample Drawing"].tap()
        check("13 strokes")
        app.terminate()
        app.launch()
        XCTAssertTrue(count.waitForExistence(timeout: 10))
        check("13 strokes")
        app.buttons["lasso"].tap()
        // Select the isolated top of the parabola's vertical axis.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.38)).tap()
        check("1 selected")
        let before = count.value as? String
        XCTAssertNotNil(before)
        app.buttons["Zoom Out"].tap()
        if !app.buttons["83%"].exists { app.buttons["Zoom Out"].tap() }
        XCTAssertTrue(app.buttons["83%"].waitForExistence(timeout: 3))
        if count.label != "1 selected" {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.38)).tap()
        }
        check("1 selected")
        XCTAssertEqual(count.value as? String, before)
        draw(0.5, 0.38, 0.57, 0.38)
        check("1 selected")
        let after = count.value as? String
        XCTAssertEqual(before?.prefix(36), after?.prefix(36))
        XCTAssertNotEqual(before, after)
        // Wait for the next UI event so PencilKit finishes its asynchronous redraw.
        app.buttons["83%"].tap()
        XCTAssertTrue(app.buttons["100%"].waitForExistence(timeout: 3))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.lifetime = .keepAlways
        add(shot)
        let text = app.textViews.firstMatch
        text.tap()
        text.typeText("Doodle M1")
        XCTAssertTrue(saved.wait(for: \.label, toEqual: "Saved locally", timeout: 6))
        app.terminate()
        app.launch()
        XCTAssertTrue(text.waitForExistence(timeout: 10))
        XCTAssertEqual(text.value as? String, "Doodle M1")
        app.buttons["lasso"].tap()
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.584, dy: 0.38)).tap()
        check("1 selected")
        XCTAssertEqual(count.value as? String, after)
    }
}

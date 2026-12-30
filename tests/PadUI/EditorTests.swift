import XCTest

@MainActor final class EditorTests: XCTestCase {
    func testInvalidInvitationKeepsLocalPage() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOODLE_TEST_PAGE"] = UUID().uuidString
        app.launch()
        XCTAssertTrue(app.buttons["sync"].waitForExistence(timeout: 10))
        app.buttons["sync"].tap()
        let field = app.secureTextFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.tap()
        field.typeText("invalid")
        app.buttons["Connect"].tap()
        XCTAssertTrue(app.staticTexts["Check the pairing code and try again."].waitForExistence(timeout: 3))
        app.buttons["Done"].tap()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 3))
    }

    #if targetEnvironment(simulator)
    func testVerifiedRelayAddressChange() throws {
        guard let file = ProcessInfo.processInfo.environment["DOODLE_PAD_TEST_PAIR"] else {
            throw XCTSkip("Run tools/test-pad-relay.sh for the loopback pairing check.")
        }
        let code = try String(contentsOfFile: file, encoding: .utf8)
        guard code.hasPrefix("127.0.0.1|18789|") else { return XCTFail("Expected an isolated loopback relay") }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOODLE_TEST_PAGE"] = UUID().uuidString
        app.launch()
        let sync = app.buttons["sync"]
        XCTAssertTrue(sync.waitForExistence(timeout: 10))
        sync.tap()
        let field = app.secureTextFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 4))
        field.tap()
        field.typeText(code)
        app.buttons["Connect"].tap()
        XCTAssertTrue(sync.wait(for: \.label, toEqual: "Synced", timeout: 15))
        sync.tap()
        app.buttons["Work Offline"].tap()
        app.buttons["Change Address"].tap()
        let host = app.textFields["Host name or IP"]
        XCTAssertTrue(host.waitForExistence(timeout: 4))
        host.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        host.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 9) + "localhost")
        app.buttons["Verify & Save"].tap()
        XCTAssertTrue(sync.wait(for: \.label, toEqual: "Paused", timeout: 15))
        sync.tap()
        XCTAssertTrue(app.staticTexts["localhost:18789"].waitForExistence(timeout: 4))
        app.buttons["Resume Sync"].tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(sync.wait(for: \.label, toEqual: "Synced", timeout: 15))
    }
    #endif

    func testAnswerLayout() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOODLE_TEST_PAGE"] = UUID().uuidString
        app.launchEnvironment["DOODLE_TEST_ANSWER"] = #"""
        ## Difference of squares

        I read \((x+y)(x-y)\). Multiply each term of the first bracket by the second bracket.

        **1. Distribute**
        \[
        (x+y)(x-y)=x(x-y)+y(x-y)
        \]
        **2. Expand and simplify**
        \[
        x^2-xy+xy-y^2=x^2-y^2
        \]
        The terms \(-xy\) and \(+xy\) cancel.
        """#
        app.launch()
        XCTAssertTrue(app.buttons["options"].waitForExistence(timeout: 10))
        app.buttons["options"].tap()
        app.buttons["Insert Sample Drawing"].tap()
        app.buttons["lasso"].tap()
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.38)).tap()
        app.buttons["askAI"].tap()
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Difference of squares"].waitForExistence(timeout: 8))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Typeset answer"
        shot.lifetime = .keepAlways
        add(shot)
        app.buttons["showOriginal"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["Original handwriting"].waitForExistence(timeout: 3))
        app.buttons["Edit Question"].tap()
        XCTAssertTrue(app.buttons["Send to OpenAI"].waitForExistence(timeout: 4))
        app.buttons["askDone"].tap()
        XCTAssertTrue(app.staticTexts["inkCount"].wait(for: \.label, toEqual: "1 selected", timeout: 4))
    }

    func testInsertEditAndUndo() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOODLE_TEST_PAGE"] = UUID().uuidString
        app.launchEnvironment["DOODLE_TEST_ANSWER"] = #"**Parabola**. Compare \(x\) with \[y=x^2\]."#
        app.launch()
        XCTAssertTrue(app.buttons["options"].waitForExistence(timeout: 10))
        app.buttons["options"].tap()
        app.buttons["Insert Sample Drawing"].tap()
        app.buttons["lasso"].tap()
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.38)).tap()
        func confirm() {
            let button = app.buttons["confirmInsertion"]
            XCTAssertTrue(button.waitForExistence(timeout: 4))
            XCTAssertTrue(button.wait(for: \.isEnabled, toEqual: true, timeout: 8))
            button.tap()
            XCTAssertTrue(button.waitForNonExistence(timeout: 4))
        }
        app.buttons["askAI"].tap()
        XCTAssertTrue(app.buttons["insertFormula"].waitForExistence(timeout: 8))
        app.buttons["insertFormula"].tap()
        app.buttons["Next formula"].tap()
        confirm()
        let formula = app.buttons["formulaNote"]
        XCTAssertTrue(formula.waitForExistence(timeout: 5))
        formula.tap()
        let source = app.textViews["latexSource"]
        XCTAssertTrue(source.waitForExistence(timeout: 5))
        XCTAssertEqual(source.value as? String, "y=x^2")
        // Tap past the short first line so placement doesn't depend on keyboard shortcuts.
        source.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.15)).tap()
        source.typeText("+1")
        XCTAssertEqual(source.value as? String, "y=x^2+1")
        let save = app.buttons["saveFormula"]
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 8))
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 5))
        app.buttons["askAI"].tap()
        app.buttons["attachExplanation"].tap()
        confirm()
        let explanation = app.buttons["explanationNote"]
        XCTAssertTrue(explanation.waitForExistence(timeout: 4))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Anchored AI notes"
        shot.lifetime = .keepAlways
        add(shot)
        app.buttons["undoInk"].tap()
        XCTAssertTrue(explanation.waitForNonExistence(timeout: 4))
        XCTAssertTrue(formula.exists)
        app.buttons["redoInk"].tap()
        XCTAssertTrue(explanation.waitForExistence(timeout: 4))
        app.terminate()
        app.launch()
        XCTAssertTrue(explanation.waitForExistence(timeout: 10))
        XCTAssertTrue(formula.waitForExistence(timeout: 4))
        formula.tap()
        XCTAssertTrue(source.waitForExistence(timeout: 4))
        XCTAssertEqual(source.value as? String, "y=x^2+1")
    }

    func testDeviceKeyControls() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOODLE_TEST_PAGE"] = UUID().uuidString
        func settings() {
            app.launch()
            XCTAssertTrue(app.buttons["options"].waitForExistence(timeout: 10))
            app.buttons["options"].tap()
            app.buttons["Settings…"].tap()
            XCTAssertTrue(app.secureTextFields["apiKey"].waitForExistence(timeout: 4))
        }
        settings()
        let test = app.buttons["Test Connection"]
        let key = app.secureTextFields["apiKey"]
        XCTAssertFalse(test.isEnabled)
        key.tap()
        key.typeText("test-one")
        app.buttons["Save Key"].tap()
        XCTAssertTrue(test.wait(for: \.isEnabled, toEqual: true, timeout: 4))
        app.terminate()
        settings()
        XCTAssertTrue(test.wait(for: \.isEnabled, toEqual: true, timeout: 4))
        key.tap()
        key.typeText("test-two")
        XCTAssertFalse(test.isEnabled)
        app.buttons["Replace Key"].tap()
        XCTAssertTrue(test.wait(for: \.isEnabled, toEqual: true, timeout: 4))
        app.buttons["Remove Key"].tap()
        app.alerts.buttons["Remove"].tap()
        XCTAssertTrue(app.buttons["Save Key"].waitForExistence(timeout: 4))
        XCTAssertFalse(test.isEnabled)
        app.buttons["settingsDone"].tap()
        XCTAssertTrue(app.staticTexts["inkCount"].waitForExistence(timeout: 3))
    }

    func testMultipleKeysAndSessionExpiry() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOODLE_TEST_PAGE"] = UUID().uuidString
        let active = app.buttons["activeKey"].firstMatch
        let remember = app.switches["rememberKey"].firstMatch
        let test = app.buttons["Test Connection"]
        func settings() {
            app.launch()
            XCTAssertTrue(app.buttons["options"].waitForExistence(timeout: 10))
            app.buttons["options"].tap()
            app.buttons["Settings…"].tap()
            XCTAssertTrue(test.waitForExistence(timeout: 5))
        }
        func enter(_ name: String) {
            let field = app.textFields["keyName"]
            field.tap()
            field.typeText(name)
            let key = app.secureTextFields["apiKey"]
            key.tap()
            key.typeText("test-" + name)
        }
        func toggle() {
            remember.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
        }
        settings()
        XCTAssertEqual(remember.value as? String, "1")
        enter("Home")
        app.buttons["Save Key"].tap()
        XCTAssertTrue(active.waitForExistence(timeout: 4))
        app.buttons["addKey"].tap()
        XCTAssertEqual(remember.value as? String, "1")
        toggle()
        enter("Work")
        app.buttons["Use for Session"].tap()
        XCTAssertTrue(active.wait(for: \.label, toEqual: "Work", timeout: 4))
        active.tap()
        app.buttons["Home"].tap()
        XCTAssertTrue(active.wait(for: \.label, toEqual: "Home", timeout: 4))
        toggle()
        app.alerts.buttons["Use for Session"].tap()
        XCTAssertTrue(test.wait(for: \.isEnabled, toEqual: true, timeout: 4))
        app.buttons["settingsDone"].tap()
        app.buttons["options"].tap()
        app.buttons["Settings…"].tap()
        XCTAssertTrue(active.waitForExistence(timeout: 4))
        XCTAssertEqual(remember.value as? String, "0")
        app.terminate()
        settings()
        XCTAssertTrue(app.buttons["Save Key"].waitForExistence(timeout: 4))
        XCTAssertFalse(test.isEnabled)
        XCTAssertFalse(active.exists)
    }

    func testOverlayPenHandoff() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOODLE_TEST_PAGE"] = UUID().uuidString
        app.launchEnvironment["DOODLE_TEST_OVERLAY"] = "1"
        app.launch()
        let count = app.staticTexts["inkCount"]
        func check(_ expected: Int) {
            XCTAssertTrue(count.wait(for: \.label, toEqual: "\(expected) strokes", timeout: 6))
            XCTAssertTrue(app.staticTexts["saveState"].wait(for: \.label, toEqual: "Saved locally", timeout: 6))
        }
        func draw(_ y: Double) {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.28, dy: y))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.41, dy: y))
            start.press(forDuration: 0.08, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0)
        }
        XCTAssertTrue(count.waitForExistence(timeout: 10))
        app.buttons["options"].tap()
        app.buttons["Insert Sample Drawing"].tap()
        check(11)
        draw(0.72)
        check(12)
        app.buttons["highlighter"].tap()
        draw(0.78)
        check(13)
        app.buttons["undoInk"].tap()
        check(12)
        app.buttons["redoInk"].tap()
        check(13)
        app.buttons["eraser"].tap()
        draw(0.72)
        check(12)
        app.buttons["pencil.tip"].tap()
        draw(0.68)
        check(13)
        app.terminate()
        app.launch()
        XCTAssertTrue(count.waitForExistence(timeout: 10))
        check(13)
        app.buttons["lasso"].tap()
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.34, dy: 0.78)).tap()
        XCTAssertTrue(count.wait(for: \.label, toEqual: "1 selected", timeout: 5))
    }

    func testMoveLongSelectionOnce() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOODLE_TEST_PAGE"] = UUID().uuidString
        app.launch()
        let count = app.staticTexts["inkCount"]
        func point(_ x: Double, _ y: Double) -> XCUICoordinate {
            app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
        }
        XCTAssertTrue(count.waitForExistence(timeout: 10))
        point(0.19, 0.48).press(forDuration: 0.1, thenDragTo: point(0.81, 0.48))
        XCTAssertTrue(count.wait(for: \.label, toEqual: "1 stroke", timeout: 5))
        app.buttons["lasso"].tap()
        let source = point(0.5, 0.48), target = point(0.5, 0.74)
        source.tap()
        XCTAssertTrue(count.wait(for: \.label, toEqual: "1 selected", timeout: 5))
        let identity = count.value as? String
        XCTAssertNotNil(identity)
        source.press(forDuration: 0.15, thenDragTo: target, withVelocity: 90, thenHoldForDuration: 0.5)
        XCTAssertTrue(app.staticTexts["saveState"].wait(for: \.label, toEqual: "Saved locally", timeout: 6))

        func verify(_ empty: XCUICoordinate, _ occupied: XCUICoordinate) {
            empty.tap()
            XCTAssertTrue(count.wait(for: \.label, toEqual: "1 stroke", timeout: 5))
            occupied.tap()
            XCTAssertTrue(count.wait(for: \.label, toEqual: "1 selected", timeout: 5))
            XCTAssertEqual(count.value as? String, identity)
        }
        verify(source, target)
        app.buttons["undoInk"].tap()
        verify(target, source)
        app.buttons["redoInk"].tap()
        verify(source, target)
    }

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
        app.buttons["askAI"].tap()
        XCTAssertTrue(app.staticTexts["Selected ink"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.images["inkPreview"].exists || app.descendants(matching: .any)["inkPreview"].exists)
        XCTAssertTrue(app.buttons["Send to OpenAI"].exists)
        XCTAssertFalse(app.buttons["Send to OpenAI"].isEnabled)
        let preview = XCTAttachment(screenshot: app.screenshot())
        preview.name = "Selected ink preview"
        preview.lifetime = .keepAlways
        add(preview)
        app.buttons["Add OpenAI Key"].tap()
        XCTAssertTrue(app.secureTextFields["apiKey"].waitForExistence(timeout: 4))
        app.buttons["settingsDone"].tap()
        XCTAssertTrue(app.secureTextFields["apiKey"].waitForNonExistence(timeout: 4))
        XCTAssertTrue(app.buttons["Send to OpenAI"].waitForExistence(timeout: 3))
        app.buttons["askDone"].tap()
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

extension EditorTests {
    func testNotebookPages() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOODLE_TEST_PAGE"] = UUID().uuidString
        app.launch()
        let library = app.buttons["library"]
        let text = app.textViews.firstMatch
        func tap(_ id: String) {
            let button = app.buttons[id].firstMatch
            if !button.exists { XCTAssertTrue(button.waitForExistence(timeout: 6), id) }
            if !button.isEnabled { XCTAssertTrue(button.wait(for: \.isEnabled, toEqual: true, timeout: 5), id) }
            button.tap()
        }
        func create(_ type: String, _ name: String) {
            tap("library")
            tap(type)
            let field = app.textFields["libraryName"]
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            field.tap()
            field.typeText(name)
            tap("saveLibraryName")
            XCTAssertTrue(app.buttons["closeLibrary"].waitForNonExistence(timeout: 6))
        }
        func checkTitle(_ name: String) {
            XCTAssertTrue(library.waitForExistence(timeout: 10))
            let title = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", name), object: library)
            XCTAssertEqual(XCTWaiter.wait(for: [title], timeout: 6), .completed, "Expected \(name), got \(library.value ?? "nil")")
        }
        checkTitle("Page 1")
        create("newNotebook", "Algebra")
        checkTitle("Page 1")
        text.tap()
        text.typeText("First page")
        create("newPage", "Functions")
        checkTitle("Functions")
        XCTAssertNotEqual(text.value as? String, "First page")
        text.tap()
        text.typeText("Second page")
        tap("previousPage")
        checkTitle("Page 1")
        XCTAssertEqual(text.value as? String, "First page")
        tap("nextPage")
        checkTitle("Functions")
        XCTAssertEqual(text.value as? String, "Second page")
        app.terminate()
        app.launch()
        checkTitle("Functions")
        XCTAssertEqual(text.value as? String, "Second page")
        tap("library")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Notebook library"
        shot.lifetime = .keepAlways
        add(shot)
        tap("Options for Functions")
        tap("Move Up")
        tap("closeLibrary")
        tap("nextPage")
        checkTitle("Page 1")
        tap("library")
        tap("Options for Functions")
        tap("Move to Trash")
        tap("Move to Trash")
        tap("libraryTrash")
        tap("Restore Functions")
        tap("Functions")
        checkTitle("Functions")
        XCTAssertEqual(text.value as? String, "Second page")
    }
}

extension EditorTests {
    private func openWorkbook(answer: String? = nil) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        let pdf = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 540, height: 720))
        let bytes = pdf.pdfData { context in
            for number in 1...100 {
                context.beginPage()
                let text = "Practice \(number)" as NSString
                text.draw(at: CGPoint(x: 44, y: 44), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 30)])
                ("Find the slope of the line through (1, 2) and (3, 6)." as NSString)
                    .draw(at: CGPoint(x: 150, y: 282), withAttributes: [.font: UIFont.systemFont(ofSize: 10)])
                UIColor.systemTeal.setFill()
                context.cgContext.fill(CGRect(x: 44, y: 100, width: 450, height: 4))
                for row in 1...8 {
                    context.cgContext.fill(CGRect(x: 44, y: 100 + row * 65, width: 450, height: 1))
                }
            }
        }
        app.launchEnvironment["DOODLE_TEST_PAGE"] = UUID().uuidString
        app.launchEnvironment["DOODLE_TEST_PDF"] = bytes.base64EncodedString()
        app.launchEnvironment["DOODLE_TEST_ANSWER"] = answer
        app.launch()
        let library = app.buttons["library"]
        XCTAssertTrue(library.waitForExistence(timeout: 10))
        library.tap()
        let importButton = app.buttons["importPDF"]
        XCTAssertTrue(importButton.waitForExistence(timeout: 5))
        importButton.tap()
        let next = app.buttons["nextPage"]
        XCTAssertTrue(next.waitForExistence(timeout: 8))
        let image = app.descendants(matching: .any)["pdfBackground"].firstMatch
        XCTAssertTrue(image.waitForExistence(timeout: 6))
        XCTAssertEqual(image.label, "PDF page 1 of 100")
        return app
    }

    func testPDFRegion() {
        let app = openWorkbook(answer: #"**Slope**. Use \[m=\frac{6-2}{3-1}=2\]."#)
        for _ in 0..<4 { app.buttons["Zoom In"].tap() }
        XCTAssertTrue(app.buttons["207%"].waitForExistence(timeout: 4))
        let tool = app.buttons["rectangle.dashed"]
        tool.tap()
        let ask = app.buttons["askAI"]
        XCTAssertFalse(ask.exists)
        func selectQuestion() {
            let first = app.coordinate(withNormalizedOffset: CGVector(dx: 0.065, dy: 0.43))
            let last = app.coordinate(withNormalizedOffset: CGVector(dx: 0.945, dy: 0.52))
            last.press(forDuration: 0.1, thenDragTo: first, withVelocity: .slow, thenHoldForDuration: 0)
            XCTAssertTrue(ask.waitForExistence(timeout: 4))
        }
        func capture(_ name: String) {
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
        selectQuestion()
        capture("Printed question at 207 percent")
        ask.tap()
        XCTAssertTrue(app.buttons["insertFormula"].waitForExistence(timeout: 10))
        app.buttons["showOriginal"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["Original PDF region"].waitForExistence(timeout: 4))
        capture("Printed question with solution")
        app.buttons["Edit Question"].tap()
        XCTAssertTrue(app.staticTexts["Selected PDF region"].waitForExistence(timeout: 4))
        capture("Outgoing PDF region")
        app.buttons["askDone"].tap()
        XCTAssertTrue(ask.waitForExistence(timeout: 4))
        ask.tap()
        XCTAssertTrue(app.buttons["insertFormula"].waitForExistence(timeout: 10))
        app.buttons["insertFormula"].tap()
        let addNote = app.buttons["confirmInsertion"]
        XCTAssertTrue(addNote.wait(for: \.isEnabled, toEqual: true, timeout: 8))
        capture("Region formula placement")
        addNote.tap()
        XCTAssertTrue(addNote.waitForNonExistence(timeout: 5))
        app.buttons["207%"].tap()
        let note = app.buttons["formulaNote"]
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["inkCount"].label, "0 strokes")
        app.buttons["undoInk"].tap()
        XCTAssertTrue(note.waitForNonExistence(timeout: 5))
        app.buttons["redoInk"].tap()
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        XCTAssertTrue(note.waitForExistence(timeout: 10))
        note.tap()
        XCTAssertTrue(app.textViews["latexSource"].waitForExistence(timeout: 4))
        XCTAssertEqual(app.textViews["latexSource"].value as? String, #"m=\frac{6-2}{3-1}=2"#)
    }

    func testTextBoxesOnPDF() {
        let app = openWorkbook()
        let tool = app.buttons["textformat"]
        let field = app.textViews["textBoxEditor"]
        let placed = app.staticTexts.matching(identifier: "placedText").firstMatch
        func capture(_ name: String) {
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        func drag(_ name: String, _ dx: CGFloat, _ dy: CGFloat) {
            let handle = app.descendants(matching: .any)[name].firstMatch
            XCTAssertTrue(handle.waitForExistence(timeout: 4))
            let start = handle.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.12, thenDragTo: start.withOffset(.init(dx: dx, dy: dy)),
                        withVelocity: .slow, thenHoldForDuration: 0)
        }
        tool.tap()
        app.coordinate(withNormalizedOffset: .init(dx: 0.31, dy: 0.38)).tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("Slope = 2")
        let before = field.frame
        drag("MoveBox", 64, 48)
        XCTAssertGreaterThan(field.frame.minX, before.minX + 35)
        drag("ResizeBox", 88, 0)
        XCTAssertGreaterThan(field.frame.width, before.width + 45)
        let inner = field.frame
        capture("Text box actions")
        app.buttons["finishBox"].tap()
        XCTAssertTrue(placed.waitForExistence(timeout: 4))
        XCTAssertEqual(placed.label, "Slope = 2")
        // TextEditor has four points of horizontal padding on each side.
        // Compare identical outer bounds before deletion and after relaunch.
        let after = placed.frame
        XCTAssertEqual(after.midX, inner.midX, accuracy: 1)
        XCTAssertEqual(after.width, inner.width + 8, accuracy: 1)
        placed.tap()
        app.buttons["deleteBox"].tap()
        XCTAssertTrue(placed.waitForNonExistence(timeout: 4))
        XCTAssertTrue(app.buttons["undoInk"].wait(for: \.isEnabled, toEqual: true, timeout: 4))
        app.buttons["undoInk"].tap()
        XCTAssertTrue(placed.waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["saveState"].wait(for: \.label, toEqual: "Saved locally", timeout: 5))
        app.terminate()
        app.launch()
        XCTAssertTrue(placed.waitForExistence(timeout: 10))
        XCTAssertEqual(placed.label, "Slope = 2")
        XCTAssertEqual(placed.frame, after)
        capture("Reopened worksheet with text")
    }

    func testBrushPaletteAndPDFPreview() throws {
        let app = openWorkbook()
        let count = app.staticTexts["inkCount"]
        let palette = app.buttons["brushStyle"]
        func check(_ text: String) {
            XCTAssertTrue(count.wait(for: \.label, toEqual: text, timeout: 5))
            XCTAssertTrue(app.staticTexts["saveState"].wait(for: \.label, toEqual: "Saved locally", timeout: 5))
        }
        func drag(_ from: CGVector, _ to: CGVector) {
            app.coordinate(withNormalizedOffset: from).press(forDuration: 0.08,
                thenDragTo: app.coordinate(withNormalizedOffset: to), withVelocity: .slow, thenHoldForDuration: 0)
        }
        func capture(_ name: String) {
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        XCTAssertEqual(palette.value as? String, "Black, 3 pt")
        palette.tap()
        app.buttons["inkBlue"].tap()
        app.buttons["width-6.0"].tap()
        capture("Pen palette")
        app.buttons["brushDone"].tap()
        XCTAssertEqual(palette.value as? String, "Blue, 6 pt")
        drag(.init(dx: 0.28, dy: 0.54), .init(dx: 0.64, dy: 0.54))
        check("1 stroke")
        app.buttons["highlighter"].tap()
        XCTAssertEqual(palette.value as? String, "Yellow, 18 pt")
        app.buttons["highlighter"].tap()
        app.buttons["inkPink"].tap()
        app.buttons["width-28.0"].tap()
        capture("Highlighter palette")
        app.buttons["brushDone"].tap()
        drag(.init(dx: 0.28, dy: 0.492), .init(dx: 0.74, dy: 0.492))
        check("2 strokes")
        app.buttons["undoInk"].tap()
        check("1 stroke")
        app.buttons["redoInk"].tap()
        check("2 strokes")
        app.terminate()
        app.launch()
        XCTAssertTrue(palette.waitForExistence(timeout: 10))
        check("2 strokes")
        XCTAssertEqual(palette.value as? String, "Blue, 6 pt")
        app.buttons["highlighter"].tap()
        XCTAssertEqual(palette.value as? String, "Pink, 28 pt")
        capture("Highlight across the printed exercise")
        app.buttons["rectangle.dashed"].tap()
        drag(.init(dx: 0.21, dy: 0.42), .init(dx: 0.76, dy: 0.67))
        app.buttons["askAI"].tap()
        XCTAssertTrue(app.switches["includeInk"].firstMatch.waitForExistence(timeout: 6))
        capture("Reopened colored ink in PDF crop")
        let preview = app.descendants(matching: .any)["inkPreview"].firstMatch
        let bitmap = try XCTUnwrap(preview.screenshot().image.cgImage)
        let w = 320, h = 200
        let context = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
            bytesPerRow: 4 * w, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.draw(bitmap, in: CGRect(x: 0, y: 0, width: w, height: h))
        let bytes = try XCTUnwrap(context.data?.assumingMemoryBound(to: UInt8.self))
        var blue = 0, pink = 0
        for pixel in stride(from: 0, to: w * h * 4, by: 4) {
            let r = Int(bytes[pixel]), g = Int(bytes[pixel + 1]), b = Int(bytes[pixel + 2])
            if b > r + 80 && b > g + 60 { blue += 1 }
            if r > g + 30 && b > g + 10 { pink += 1 }
        }
        XCTAssertGreaterThan(blue, 80)
        XCTAssertGreaterThan(pink, blue)
    }

    func testPDFInkHandoff() throws {
        let app = openWorkbook()
        let zoom = app.buttons["Zoom In"]
        for _ in 0..<7 { zoom.tap() }
        let reset = app.buttons["300%"]
        XCTAssertTrue(reset.waitForExistence(timeout: 4))
        func drag(_ x: Double, _ y: Double, _ x1: Double, _ y1: Double) {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: x1, dy: y1))
            start.press(forDuration: 0.08, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0)
        }
        drag(0.23, 0.60, 0.72, 0.67)
        let count = app.staticTexts["inkCount"]
        XCTAssertTrue(count.wait(for: \.label, toEqual: "1 stroke", timeout: 5))
        reset.tap()
        XCTAssertTrue(app.buttons["100%"].waitForExistence(timeout: 3))

        // The band below the exercise contains only light rules and the
        // black test stroke. Check the actual screen, not just the page model.
        func darkPixels(_ label: String, preview: Bool = false) throws -> Int {
            let shot = app.screenshot()
            let attachment = XCTAttachment(screenshot: shot)
            attachment.name = label
            attachment.lifetime = .keepAlways
            add(attachment)
            let full = try XCTUnwrap(shot.image.cgImage)
            let image: CGImage
            if preview {
                let bounds = app.descendants(matching: .any)["inkPreview"].firstMatch.frame
                let scale = CGFloat(full.width) / app.frame.width
                image = try XCTUnwrap(full.cropping(to: bounds.applying(.init(scaleX: scale, y: scale))))
            } else { image = full }
            let w = image.width, h = image.height
            let gray = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
            gray.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            let bytes = try XCTUnwrap(gray.data?.assumingMemoryBound(to: UInt8.self))
            var total = 0
            let band = preview ? 0..<(w * h) : (w * (h * 51 / 100))..<(w * (h * 65 / 100))
            for i in band where bytes[i] < 85 {
                total += 1
            }
            return total
        }
        let original = try darkPixels("Pencil before PDF mode")
        XCTAssertGreaterThan(original, 60)
        app.buttons["rectangle.dashed"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["pdfPicker"].firstMatch.waitForExistence(timeout: 4))
        XCTAssertGreaterThan(try darkPixels("Pencil in PDF mode"), original / 2)
        drag(0.23, 0.44, 0.77, 0.63)
        let ask = app.buttons["askAI"]
        XCTAssertTrue(ask.wait(for: \.isEnabled, toEqual: true, timeout: 4))
        XCTAssertGreaterThan(try darkPixels("Pencil inside PDF box"), original / 2)
        ask.tap()
        XCTAssertTrue(app.staticTexts["Selected PDF region"].waitForExistence(timeout: 6))
        let include = app.switches["includeInk"].firstMatch
        XCTAssertTrue(include.waitForExistence(timeout: 5))
        XCTAssertEqual(include.value as? String, "1")
        let mixed = try darkPixels("PDF preview with handwriting", preview: true)
        include.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        XCTAssertEqual(include.value as? String, "0")
        let plain = try darkPixels("PDF preview without overlay", preview: true)
        XCTAssertGreaterThan(mixed, plain + 50, "Black ink must remain visible against the PDF in either system appearance.")
        app.buttons["askDone"].tap()
        app.buttons["pencil.tip"].tap()
        XCTAssertTrue(count.wait(for: \.label, toEqual: "1 stroke", timeout: 5))
        XCTAssertGreaterThan(try darkPixels("Pencil after PDF mode"), original / 2)
    }

    func testPDFWorkbook() {
        let app = openWorkbook()
        let next = app.buttons["nextPage"]
        let image = app.descendants(matching: .any)["pdfBackground"].firstMatch
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.33, dy: 0.56))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.59))
        start.press(forDuration: 0.08, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0)
        let count = app.staticTexts["inkCount"]
        XCTAssertTrue(count.wait(for: \.label, toEqual: "1 stroke", timeout: 6))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "PDF with ink"
        shot.lifetime = .keepAlways
        add(shot)
        next.tap()
        XCTAssertTrue(image.wait(for: \.label, toEqual: "PDF page 2 of 100", timeout: 6))
        XCTAssertEqual(count.label, "0 strokes")
        app.terminate()
        app.launch()
        XCTAssertTrue(image.waitForExistence(timeout: 10))
        XCTAssertEqual(image.label, "PDF page 2 of 100")
        app.buttons["previousPage"].tap()
        XCTAssertTrue(image.wait(for: \.label, toEqual: "PDF page 1 of 100", timeout: 6))
        XCTAssertTrue(count.wait(for: \.label, toEqual: "1 stroke", timeout: 5))
        func capture(_ name: String) {
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
        for _ in 0..<4 { app.buttons["Zoom In"].tap() }
        XCTAssertTrue(app.buttons["207%"].waitForExistence(timeout: 4))
        capture("Zoomed worksheet")
        app.buttons["pagePosition"].tap()
        let field = app.textFields["jumpNumber"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        capture("Page thumbnails")
        field.tap()
        field.typeText("0")
        XCTAssertFalse(app.buttons["jumpGo"].isEnabled)
        field.typeText(XCUIKeyboardKey.delete.rawValue + "100")
        XCTAssertTrue(app.buttons["jumpGo"].wait(for: \.isHittable, toEqual: true, timeout: 4))
        app.buttons["jumpGo"].tap()
        XCTAssertTrue(image.wait(for: \.label, toEqual: "PDF page 100 of 100", timeout: 6))
        app.buttons["pagePosition"].tap()
        let previous = app.buttons["thumbnail99"]
        XCTAssertTrue(previous.wait(for: \.isHittable, toEqual: true, timeout: 6))
        capture("Last thumbnails")
        previous.tap()
        XCTAssertTrue(image.wait(for: \.label, toEqual: "PDF page 99 of 100", timeout: 6))
        app.buttons["pagePosition"].tap()
        field.tap()
        field.typeText("1\n")
        XCTAssertTrue(image.wait(for: \.label, toEqual: "PDF page 1 of 100", timeout: 6))
        XCTAssertTrue(count.wait(for: \.label, toEqual: "1 stroke", timeout: 5))
        app.buttons["options"].tap()
        app.buttons["Export PDF…"].tap()
        XCTAssertTrue(app.buttons["savePDF"].waitForExistence(timeout: 6))
        app.buttons["savePDF"].tap()
        XCTAssertTrue(app.buttons["Save"].firstMatch.waitForExistence(timeout: 10))
        capture("PDF destination")
        if ProcessInfo.processInfo.environment["DOODLE_SAVE_SIMULATOR_PDF"] == "1" {
            app.staticTexts["On My iPad"].firstMatch.tap()
            app.buttons["Save"].firstMatch.tap()
            XCTAssertTrue(app.buttons["savePDF"].waitForNonExistence(timeout: 10))
            XCTAssertTrue(app.buttons["options"].waitForExistence(timeout: 5))
        }
    }
}

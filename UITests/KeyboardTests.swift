import XCTest

/// Opens the app in a simulator, types with the real keyboard extension and saves pictures.
final class KeyboardTests: XCTestCase {
    let app = XCUIApplication()

    private func shot(_ name: String) {
        let dir = ProcessInfo.processInfo.environment["SHOTS"] ?? "/tmp/shots"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir + "/" + name + ".png"))
    }
    private func key(_ label: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR label == %@", label, label.uppercased())).firstMatch
    }
    private func tap(_ label: String) {
        let k = key(label)
        XCTAssertTrue(k.waitForExistence(timeout: 5), "no key \(label)")
        k.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    func testTyping() throws {
        continueAfterFailure = true
        app.launch()
        sleep(3)
        shot("1-home")
        let field = app.textFields.firstMatch.exists ? app.textFields.firstMatch : app.textViews.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        sleep(5)
        shot("2-keyboard")
        print("TREE " + app.debugDescription)
        for c in ["c", "i", "a", "p"] { tap(c) }
        sleep(1)
        shot("3-suggestions")
        let space = app.descendants(matching: .any).matching(NSPredicate(format: "label IN %@", ["Spazio", "Space"])).firstMatch
        XCTAssertTrue(space.exists, "no space bar")
        if space.exists { space.tap() }
        sleep(1)
        print("TYPED [\(field.value ?? "nil")]")
        shot("4-typed")
        XCTAssertTrue("\(field.value ?? "")".lowercased().contains("ciao"), "autocorrect: \(field.value ?? "nil")")
        for (n, l) in [("5-emoji", "Emoji"), ("6-symbols", "?123")] {
            let e = key(l)
            if e.exists { e.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap(); sleep(2); shot(n) }
            let abc = key("ABC")
            if abc.exists { abc.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap(); sleep(1) }
        }
    }

    func testPages() throws {
        continueAfterFailure = true
        for (i, titles) in [["Colori, forme e sfondo", "Colours, shapes and background"], ["Lingue e layout", "Languages and layouts"], ["Intelligenza artificiale", "Artificial intelligence"], ["Plugin e temi", "Plugins and themes"]].enumerated() {
            app.launch()
            sleep(2)
            let row = app.descendants(matching: .any).matching(NSPredicate(format: "label IN %@", titles)).firstMatch
            for _ in 0..<6 where !row.isHittable { app.swipeUp() }
            if row.isHittable { row.tap(); sleep(2); shot("page-\(i)") }
            XCTAssertEqual(app.state, .runningForeground, titles[1])
        }
    }
}

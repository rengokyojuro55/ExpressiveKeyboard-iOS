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

    private func any(_ a: XCUIApplication, _ labels: [String]) -> XCUIElement {
        a.descendants(matching: .any).matching(NSPredicate(format: "label IN %@", labels)).firstMatch
    }
    private func touch(_ e: XCUIElement) { e.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
    private var ours: Bool { any(app, ["Funzioni", "Tools", "Indietro", "Back"]).exists && any(app, ["?123"]).exists }

    /// Turns the keyboard on the way a person does: Settings, General, Keyboard, Keyboards.
    private func enableKeyboard() {
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.launch()
        sleep(4)
        func go(_ names: [String], partly: Bool = false) -> Bool {
            let p = partly ? NSPredicate(format: "label BEGINSWITH %@ OR label BEGINSWITH %@", names[0], names[names.count - 1]) : NSPredicate(format: "label IN %@", names)
            for _ in 0..<5 {
                for q in [settings.buttons, settings.cells, settings.staticTexts] {
                    let e = q.matching(p).firstMatch
                    if e.exists, e.frame.maxY < settings.frame.maxY - 60, e.frame.minY > 90 { touch(e); sleep(3); print("SETTINGS \(names[0]) ok"); return true }
                }
                settings.swipeUp()
                sleep(1)
            }
            print("SETTINGS \(names[0]) not found")
            print("SETTREE " + settings.debugDescription)
            shot("s-missing-\(names[0])")
            return false
        }
        guard go(["Generali", "General"]), go(["Tastiera", "Keyboard"]), go(["Tastiere", "Keyboards"], partly: true) else { return }
        shot("s1-keyboards")
        if !settings.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Expressive'")).firstMatch.exists {
            guard go(["Aggiungi nuova tastiera", "Add New Keyboard"], partly: true), go(["Expressive"], partly: true) else { return }
        }
        guard go(["Expressive"], partly: true) else { return }
        let sw = settings.switches.firstMatch
        print("SETTINGS full access switch \(sw.waitForExistence(timeout: 5)) \(sw.value ?? "")")
        if sw.exists, "\(sw.value ?? "")" == "0" {
            sw.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
            sleep(2)
            for a in [settings, XCUIApplication(bundleIdentifier: "com.apple.springboard")] {
                let ok = a.buttons.matching(NSPredicate(format: "label IN %@", ["Allow", "Consenti"])).firstMatch
                if ok.waitForExistence(timeout: 4) { ok.tap(); print("SETTINGS allowed"); break }
            }
            sleep(2)
        }
        shot("s2-access")
    }

    func testTyping() throws {
        continueAfterFailure = true
        enableKeyboard()
        app.launch()
        sleep(3)
        shot("1-home")
        let field = app.textFields.firstMatch.exists ? app.textFields.firstMatch : app.textViews.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        sleep(4)
        for _ in 0..<4 where !ours {
            let globe = any(app, ["Next keyboard", "Tastiera successiva", "Next Keyboard", "Emoji"])
            guard globe.waitForExistence(timeout: 3) else { print("GLOBE not found"); break }
            touch(globe)
            sleep(4)
        }
        shot("2-keyboard")
        print("OURS \(ours)")
        print("TREE " + app.debugDescription)
        XCTAssertTrue(ours, "the Expressive keyboard is not on screen")
        guard ours else { return }
        for c in ["c", "i", "a", "p"] { tap(c) }
        sleep(2)
        shot("3-suggestions")
        let space = any(app, ["Spazio", "Space"])
        XCTAssertTrue(space.exists, "no space bar")
        if space.exists { touch(space) }
        sleep(1)
        print("TYPED [\(field.value ?? "nil")]")
        shot("4-typed")
        XCTAssertTrue("\(field.value ?? "")".lowercased().contains("ciao"), "autocorrect: \(field.value ?? "nil")")

        touch(any(app, ["?123"])); sleep(1); shot("6-symbols")
        let abc = any(app, ["ABC", "abc"]); if abc.exists { touch(abc); sleep(1) }
        let e = key("Emoji"); if e.exists { touch(e); sleep(2); shot("5-emoji"); back() }
        for (n, l) in [("7-plugins", ["Plugin", "Plugins"]), ("8-translate", ["Traduttore", "Translator"]), ("9-ai", ["Scrivi con l'IA", "AI writing"]), ("10-gif", ["GIF"]), ("11-clipboard", ["Appunti", "Clipboard"])] {
            var tool = any(app, l)
            if !tool.exists { touch(any(app, ["Funzioni", "Tools"])); sleep(1); tool = any(app, l) }
            print("TOOL \(l[0]) \(tool.exists)")
            XCTAssertTrue(tool.exists, "no tool \(l[0])")
            guard tool.exists else { continue }
            touch(tool)
            sleep(l[0] == "GIF" ? 8 : 3)
            shot(n)
            back()
        }
        shot("12-end")
        print("OURS at the end \(ours)")
        XCTAssertTrue(ours, "the keyboard did not come back")
    }
    private func back() {
        let b = any(app, ["Indietro", "Back"])
        if b.exists { touch(b); sleep(1) }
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

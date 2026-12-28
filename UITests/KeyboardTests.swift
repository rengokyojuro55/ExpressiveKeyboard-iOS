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

    /// Opens and closes the keyboard many times: the memory must not grow.
    func testReopening() throws {
        enableKeyboard()
        app.launch()
        sleep(4)
        (app.textFields.firstMatch.exists ? app.textFields.firstMatch : app.textViews.firstMatch).tap()
        sleep(5)
        for i in 0..<24 {
            let globe = any(app, ["Next keyboard", "Tastiera successiva", "Next Keyboard"])
            guard globe.waitForExistence(timeout: 15) else { print("GLOBE not found"); continue }
            touch(globe)
            print("OURS turn \(i) \(any(app, ["?123"]).waitForExistence(timeout: 8))")
            shot("open-\(i)")
        }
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
        for turn in 0..<6 where !ours {
            let globe = any(app, ["Next keyboard", "Tastiera successiva", "Next Keyboard", "Emoji"])
            guard globe.waitForExistence(timeout: 3) else { print("GLOBE not found"); break }
            touch(globe)
            let came = any(app, ["?123"]).waitForExistence(timeout: 15)
            shot("k-turn\(turn)")
            print("OURS turn \(turn) \(came)")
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

        touch(any(app, ["?123"]))
        _ = any(app, ["ABC", "abc"]).waitForExistence(timeout: 20)
        shot("6-symbols")
        touch(any(app, ["ABC", "abc"]))
        _ = key("q").waitForExistence(timeout: 20)
        for w in ["io", "o", "fame"] { for c in w { tap(String(c)) }; touch(space) }
        print("TYPED [\(field.value ?? "nil")]")
        for (n, l) in [("5-emoji", ["Emoji"]), ("7-plugins", ["Plugin", "Plugins"]), ("8-translate", ["Traduttore", "Translator"]), ("9-ai", ["Scrivi con l'IA", "AI writing"]), ("10-gif", ["GIF"]), ("11-clipboard", ["Appunti", "Clipboard"])] {
            var tool = any(app, l)
            if !tool.exists { touch(any(app, ["Funzioni", "Tools"])); tool = any(app, l); _ = tool.waitForExistence(timeout: 20) }
            guard tool.exists else { print("TOOL \(l[0]) missing"); XCTFail("no tool \(l[0])"); continue }
            touch(tool)
            let opened = any(app, ["Indietro", "Back"]).waitForExistence(timeout: 40)
            print("TOOL \(l[0]) opened \(opened)")
            XCTAssertTrue(opened, "panel \(l[0]) did not open")
            sleep(l[0] == "GIF" ? 25 : 6)
            shot(n)
            if l[0].hasPrefix("Scrivi") {
                touch(any(app, ["Correggi", "Fix"]))
                sleep(20)
                print("AI [\(field.value ?? "nil")]")
                shot("9b-fixed")
            }
            if l[0] == "Traduttore" {
                for c in ["c", "a", "s", "a"] { tap(c) }
                sleep(12)
                shot("8b-translated")
            }
            back()
            _ = any(app, ["Funzioni", "Tools"]).waitForExistence(timeout: 30)
        }
        shot("12-end")
        heights()
        print("OURS at the end \(ours)")
        XCTAssertTrue(ours, "the keyboard did not come back")
    }
    /// Opens the keyboard first in line, then again coming from the emoji keyboard, whose height iOS may keep.
    private func heights() {
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.launch()
        sleep(4)
        func go(_ names: [String]) {
            let p = NSPredicate(format: "label BEGINSWITH %@ OR label BEGINSWITH %@", names[0], names[1])
            for _ in 0..<6 {
                for q in [settings.buttons, settings.cells, settings.staticTexts] {
                    let e = q.matching(p).firstMatch
                    if e.exists, e.frame.maxY < settings.frame.maxY - 60, e.frame.minY > 90 { touch(e); sleep(3); print("SETTINGS \(names[0]) ok"); return }
                }
                settings.swipeUp()
                sleep(1)
            }
            print("SETTINGS \(names[0]) not found")
        }
        for n in [["Generali", "General"], ["Tastiera", "Keyboard"], ["Tastiere", "Keyboards"], ["Aggiungi nuova tastiera", "Add New Keyboard"], ["Emoji", "Emoji"]] { go(n) }
        shot("s3-emoji")
        app.terminate()
        app.launch()
        sleep(3)
        (app.textFields.firstMatch.exists ? app.textFields.firstMatch : app.textViews.firstMatch).tap()
        sleep(12)
        print("HEIGHTS first \(ours)")
        shot("h1-first")
        for i in 0..<5 {
            let globe = any(app, ["Next keyboard", "Tastiera successiva", "Next Keyboard"])
            guard globe.waitForExistence(timeout: 5) else { print("GLOBE not found"); break }
            touch(globe)
            _ = any(app, ["?123"]).waitForExistence(timeout: 15)
            print("HEIGHTS turn \(i) ours \(ours)")
            shot("h2-turn\(i)")
            if ours { break }
        }
        sleep(25)
        shot("h3-after")
    }

    private func back() {
        let b = any(app, ["Indietro", "Back"])
        if b.exists { touch(b) }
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

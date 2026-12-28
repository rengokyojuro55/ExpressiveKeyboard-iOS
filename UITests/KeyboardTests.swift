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

    /// Turns the keyboard on the way a person does: the app's page in Settings, Keyboards, both switches.
    private func enableKeyboard() {
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        let open = any(app, ["Apri Impostazioni", "Open Settings"])
        if open.waitForExistence(timeout: 10) { touch(open) }
        guard settings.wait(for: .runningForeground, timeout: 20) else { print("SETTINGS did not open"); return }
        sleep(4)
        shot("s1-settings")
        let row = any(settings, ["Keyboards", "Tastiere"])
        print("SETTINGS keyboards row \(row.waitForExistence(timeout: 10))")
        guard row.exists else { print("SETTREE " + settings.debugDescription); return }
        touch(row)
        sleep(3)
        for i in 0..<2 {
            let sw = settings.switches.matching(NSPredicate(format: "value == '0'")).firstMatch
            guard sw.waitForExistence(timeout: 5) else { print("SETTINGS switch \(i) not found"); break }
            print("SETTINGS turn on \(sw.label)")
            sw.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
            sleep(2)
            for a in [settings, XCUIApplication(bundleIdentifier: "com.apple.springboard")] {
                let ok = a.alerts.buttons.matching(NSPredicate(format: "label IN %@", ["Allow", "Consenti"])).firstMatch
                if ok.waitForExistence(timeout: 3) { ok.tap(); break }
            }
            sleep(1)
        }
        shot("s2-switches")
        print("SETTREE " + settings.debugDescription)
    }

    func testTyping() throws {
        continueAfterFailure = true
        app.launch()
        sleep(3)
        enableKeyboard()
        app.terminate()
        app.launch()
        sleep(3)
        shot("1-home")
        let field = app.textFields.firstMatch.exists ? app.textFields.firstMatch : app.textViews.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        sleep(4)
        for _ in 0..<4 where !ours {
            let globe = any(app, ["Next keyboard", "Tastiera successiva", "Next Keyboard"])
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

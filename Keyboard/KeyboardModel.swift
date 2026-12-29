import AudioToolbox
import Combine
import SwiftUI
import UIKit

enum Panel: Equatable { case keyboard, emoji, gif, clipboard, plugins, translate, ai }
/// Where the letters go: the app's field, or one of the keyboard's own boxes.
enum InputTarget: Equatable { case field, translator, aiPrompt, emojiSearch, gifSearch, script }

struct Suggestion: Identifiable, Equatable {
    var text: String
    var primary = false
    var kind = Kind.word
    enum Kind { case word, keep, emoji, result, clip }
    var id: String { "\(kind)" + text }
}

final class KeyboardModel: ObservableObject, KeyboardCanvasHost {
    weak var controller: KeyboardViewController?
    let engine = Engine.shared
    let store = SettingsStore.shared
    lazy var scripts = ScriptHost(self)

    @Published var theme = Theme.make(SettingsStore.shared.value, systemDark: false)
    @Published var panel = Panel.keyboard { didSet { if panel != oldValue { controller?.updateLayout(); mark("panel \(panel)") } } }
    @Published var target = InputTarget.field { didSet { if target != oldValue { controller?.updateLayout() } } }
    @Published var toolbarOpen = false
    @Published var suggestions: [Suggestion] = []
    @Published var candidates: [(text: String, consumed: Int)] = []
    @Published var status: String?
    @Published var busyTask: String?
    @Published var buffer = "" { didSet { if buffer != oldValue { bufferChanged() } } }
    @Published var translation = ""
    @Published var translating = false
    @Published var replies: [String] = []
    @Published var fieldEmpty = true
    @Published var clips: [String] = []
    @Published var pinned: [String] = []
    @Published var offer: String?
    @Published var recents: [String] = AppGroup.defaults.stringArray(forKey: "emoji.recents") ?? []
    var scriptPrompt: (title: String, hint: String, done: (String?) -> Void)?

    private(set) var shift = ShiftState.off
    private(set) var page = 0
    private(set) var language: Language
    private var lastShiftTap = Date.distantPast
    private var lastSpace = Date.distantPast
    private var autoSpace = false
    private var correction: (typed: String, fixed: String, tail: String)?
    private var rejected = Set<String>()
    private var raw = "", shown = ""            // composer input and what it currently shows
    private var generation = 0
    private var themeKey: (settings: KBSettings, dark: Bool)?
    private var hostCheck = false
    private var touches: [Float] = []
    private var touchWord = 0
    private var job: Task<Void, Never>?
    private var bag = Set<AnyCancellable>()
    private var undoStack: [Edit] = [], redoStack: [Edit] = []
    private struct Edit { var removed: String; var added: String; var time: Date }
    private let impact = ["LIGHT": UIImpactFeedbackGenerator(style: .light), "SOFT": UIImpactFeedbackGenerator(style: .soft),
                          "RIGID": UIImpactFeedbackGenerator(style: .rigid), "MEDIUM": UIImpactFeedbackGenerator(style: .medium)]
    private let clipStore = ClipStore()

    var s: KBSettings { store.value }
    var proxy: UITextDocumentProxy? { controller?.textDocumentProxy }
    var fullAccess: Bool { controller?.hasFullAccess ?? false }

    init() {
        let langs = LanguageStore.shared.enabled(SettingsStore.shared.value)
        language = langs.first { $0.id == SettingsStore.shared.value.currentLanguage } ?? langs[0]
        (clips, pinned) = clipStore.load()
        store.$value.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] v in self?.settingsChanged(v) }.store(in: &bag)
        PluginStore.shared.$all.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.reloadPlugins() }.store(in: &bag)
    }

    deinit { mark("model gone") }

    // MARK: life cycle

    func appear() {
        store.reload()
        Relay.sayHello(full: fullAccess)   // the app shows whether set-up is complete
        mark("linked \(AppGroup.linked) keychain groups \(Relay.groups.count) design \(s.design)")
        if let r = Relay.get("learned.reset"), r.time > AppGroup.defaults.double(forKey: "learned.done") {
            AppGroup.defaults.set(r.time, forKey: "learned.done")
            engine.forgetAll()
        }
        PluginStore.shared.reloadIfNeeded()
        reloadPlugins()
        loadLanguage()
        EmojiCatalog.warm()
        if fullAccess, s.haptics { impact[s.hapticStyle]?.prepare() }
        target = .field
        panel = .keyboard
        toolbarOpen = false
        resetComposer()
        contextChanged()
        syncClipboard()
        insertVoice()
        scripts.emit("show")
        scripts.emit("start")
    }

    func disappear() {
        engine.save()
        job?.cancel()
        controller?.canvas.cancelTouches()
        scripts.emit("hide")
        scripts.unload()
        panel = .keyboard
    }

    private func reloadPlugins() {
        let active = PluginStore.shared.active(s)
        LayoutBuilder.pluginVariants = active.reduce(into: [:]) { $0.merge($1.variants) { $1 } }
        scripts.load(active)
        themeKey = nil
        controller?.updateLayout()
    }

    private func settingsChanged(_ v: KBSettings) {
        let langs = LanguageStore.shared.enabled(v)
        let next = langs.first { $0.id == v.currentLanguage } ?? langs[0]
        if next != language { language = next; loadLanguage() }
        scripts.settingsChanged(PluginStore.shared.active(v))
        controller?.updateLayout()
        refresh()
    }

    private func loadLanguage() {
        guard engine.language != language || (!engine.hasDictionary && engine.loading == 0) || (s.glide && !engine.glide) else { return }
        mark("load \(language.id)")
        engine.load(language, glide: s.glide) { [weak self] in mark("loaded"); self?.refresh() }
    }

    func resolveTheme(dark: Bool) {
        if let k = themeKey, k.dark == dark, k.settings == s { return }
        themeKey = (s, dark)
        theme = Theme.make(s, systemDark: dark)
    }

    // MARK: text access

    private var before: String { target == .field ? proxy?.documentContextBeforeInput ?? "" : buffer }
    var secure: Bool { target == .field && proxy?.isSecureTextEntry == true }

    /// The word being typed and the two before it in the same sentence.
    private func words() -> (word: String, prev: String, prev2: String) {
        let text = String(before.suffix(200))
        func isWord(_ c: Character) -> Bool { c.isLetter || c == "'" || c == "’" || c.unicodeScalars.allSatisfy { $0.properties.generalCategory == .nonspacingMark || $0.properties.generalCategory == .spacingMark } }
        var list: [String] = [], cur = "", ended = false
        for c in text.reversed() {
            if isWord(c) || (c == "-" && !cur.isEmpty) { cur.insert(c, at: cur.startIndex); continue }
            list.append(cur)
            cur = ""
            if list.count > 2 || ".!?\n…".contains(c) { ended = true; break }
        }
        if !ended { list.append(cur) }
        let w = list.first ?? ""
        let rest = list.dropFirst().filter { !$0.isEmpty }
        return (w, rest.first ?? "", rest.dropFirst().first ?? "")
    }

    func insert(_ t: String, record: Bool = true) {
        guard !t.isEmpty else { return }
        if target == .field { proxy?.insertText(t) } else { buffer += t }
        if record { note(removed: "", added: t) }
    }

    func remove(_ n: Int, record: Bool = true) {
        guard n > 0 else { return }
        if record { note(removed: String(before.suffix(n)), added: "") }
        if target == .field { for _ in 0..<n { proxy?.deleteBackward() } } else { buffer = String(buffer.dropLast(n)) }
    }

    private func note(removed: String, added: String) {
        guard target == .field, !secure else { return }
        redoStack.removeAll()
        if var last = undoStack.last, Date().timeIntervalSince(last.time) < 1.2, !added.contains(" "), !last.added.hasSuffix(" ") {
            if removed.isEmpty { last.added += added }
            else if added.isEmpty, removed.count <= last.added.count { last.added.removeLast(removed.count) }
            else { undoStack.append(Edit(removed: removed, added: added, time: Date())); return }
            last.time = Date()
            undoStack[undoStack.count - 1] = last
        } else { undoStack.append(Edit(removed: removed, added: added, time: Date())) }
        if undoStack.count > 60 { undoStack.removeFirst() }
    }

    func undo() {
        resetComposer()
        while let e = undoStack.popLast() {
            if e.added.isEmpty, e.removed.isEmpty { continue }
            guard before.hasSuffix(e.added) else { undoStack.removeAll(); break }
            remove(e.added.count, record: false)
            insert(e.removed, record: false)
            redoStack.append(e)
            contextChanged()
            return
        }
        flash(T("Niente da annullare", "Nothing to undo"))
    }

    func redo() {
        guard let e = redoStack.popLast(), before.hasSuffix(e.removed) else { flash(T("Niente da ripetere", "Nothing to redo")); return }
        remove(e.removed.count, record: false)
        insert(e.added, record: false)
        undoStack.append(e)
        contextChanged()
    }

    // MARK: shift, page, language

    private func setShift(_ v: ShiftState) { shift = v; controller?.canvas.setShift(v) }
    private func setPage(_ v: Int) { guard v != page else { return }; page = v; controller?.updateLayout() }

    private func autoShift() {
        guard shift != .caps else { return }
        guard language.hasCase, s.autoCapitalize, page == 0 else { setShift(.off); return }
        let b = before
        var type = UITextAutocapitalizationType.none
        if target == .field { type = proxy?.autocapitalizationType ?? .sentences } else if target == .translator || target == .aiPrompt { type = .sentences }
        let plain: Set<UIKeyboardType> = [.emailAddress, .URL, .webSearch]
        var on = false
        switch type {
        case .none: on = false
        case .allCharacters: on = true
        case .words: on = b.isEmpty || b.last?.isWhitespace == true
        default:
            if target == .field, let k = proxy?.keyboardType, plain.contains(k) { break }
            let t = b.trimmingCharacters(in: .whitespaces)
            on = t.isEmpty || t.hasSuffix("\n") || (b.last?.isWhitespace == true && t.last.map { ".!?…".contains($0) } == true && !t.hasSuffix("..."))
        }
        if secure { on = false }
        setShift(on ? .on : .off)
    }

    func selectLanguage(_ id: String) {
        guard !id.isEmpty else { controller?.advanceToNextInputMode(); return }
        resetComposer()
        store.edit { $0.currentLanguage = id }
        page = 0
        controller?.updateLayout()
        autoShift()
        scripts.emit("language", id)
    }

    func nextLanguage(_ d: Int = 1) {
        let langs = LanguageStore.shared.enabled(s)
        guard langs.count > 1, let i = langs.firstIndex(where: { $0.id == language.id }) else { controller?.advanceToNextInputMode(); return }
        selectLanguage(langs[(i + d + langs.count) % langs.count].id)
    }

    // MARK: KeyboardCanvasHost

    var canvasCanDelete: Bool { target == .field ? proxy?.hasText == true || !before.isEmpty : !buffer.isEmpty }

    func canvasKeyDown(_ key: KeyModel) { feedback(key.kind == .character || key.kind == .space ? 1 : 1.35, key.kind) }
    func canvasTick() { feedback(0.7, nil) }

    private func feedback(_ strength: CGFloat, _ kind: KeyKind?) {
        guard fullAccess else { return }
        if s.haptics, let g = impact[s.hapticStyle] { g.impactOccurred(intensity: min(1, 0.6 * strength)); g.prepare() }
        if s.sound, let k = kind { AudioServicesPlaySystemSound(k == .backspace ? 1155 : k == .character ? 1104 : 1156) }
    }

    func canvasCommit(_ key: KeyModel, text: String, offset: CGPoint?) {
        let began = CACurrentMediaTime()
        defer { mark("key \(key.label) \(Int((CACurrentMediaTime() - began) * 10_000)) x0.1ms") }
        switch key.kind {
        case .shift:
            let quick = Date().timeIntervalSince(lastShiftTap) < 0.35
            lastShiftTap = Date()
            setShift(shift == .caps ? .off : quick ? .caps : shift == .on ? .off : .on)
        case .mode: resetComposer(commit: true); setPage(page == 0 ? 1 : 0); autoShift()
        case .page: setPage(page == 1 ? 2 : 1)
        case .globe: nextLanguage()
        case .emoji: open(.emoji)
        case .space: space()
        case .enter: enter()
        case .character: typeText(text, offset: offset)
        case .backspace, .spacer: break
        }
    }

    func canvasMoveCursor(_ steps: Int) {
        guard target == .field else { return }
        resetComposer(commit: true)
        proxy?.adjustTextPosition(byCharacterOffset: steps)
        feedback(0.45, nil)
    }
    func canvasNextLanguage(_ d: Int) { nextLanguage(d) }
    func canvasPickLanguage(_ id: String) { selectLanguage(id) }
    func canvasStatus(_ t: String?) { status = t }

    // MARK: typing

    private func typeText(_ text: String, offset: CGPoint?) {
        var t = text
        if !secure, let r = scripts.key(t) { if r.isEmpty { return }; t = r }
        correction = nil
        let letter = t.first?.isLetter == true || t.unicodeScalars.first.map { $0.properties.isAlphabetic } == true
        if language.composer != "NONE", page == 0, target != .emojiSearch, t.count == 1, letter || (language.isCJK && t == "'" && !raw.isEmpty) || (language.composer == "KANA" && t == "-" && !raw.isEmpty) {
            compose(t)
            if shift == .on { setShift(.off) }
            return
        }
        if language.isCJK, !raw.isEmpty { pick(0) }
        let boundary = t.count == 1 && ".,!?;:…)».".contains(t)
        if boundary, language.composer == "NONE" { autocorrect(tail: t) }
        if language.isCJK, page == 0 || boundary { t = cjkPunctuation(t) }
        if autoSpace, boundary, s.autoSpacePunctuation, before.hasSuffix(" ") {
            remove(1)
            insert(t + " ")
        } else {
            autoSpace = false
            insert(t)
            let close = ["(": ")", "[": "]", "{": "}", "«": "»", "“": "”"]
            if s.autoPair, target == .field, let c = close[t] { proxy?.insertText(c); proxy?.adjustTextPosition(byCharacterOffset: -c.count) }
        }
        if letter, let o = offset { touches += [Float(o.x), Float(o.y)]; touchWord += 1 } else { touches = []; touchWord = 0 }
        if shift == .on { setShift(.off) }
        if boundary { autoShift() }
        if page > 0, s.symbolsReturn { setPage(0) }
        if s.calculator, t == "=", let r = Calculator.afterEquals(before) { suggestions = [Suggestion(text: r, primary: true, kind: .result)]; return }
        scripts.emit("typing")
        refresh()
    }

    private func space() {
        if !raw.isEmpty {
            if language.isCJK { pick(0); return }
            resetComposer(commit: true)
        }
        correction = nil
        let b = before
        if expandShortcut() { return }
        if s.doubleSpacePeriod, target == .field, Date().timeIntervalSince(lastSpace) < 0.45, b.hasSuffix(" "), let c = b.dropLast().last, c.isLetter || c.isNumber || ")»\"'".contains(c) {
            remove(1)
            insert(language.isCJK || language.id == "th" ? " " : ". ")
            lastSpace = .distantPast
            autoShift()
            return
        }
        lastSpace = Date()
        if autoSpace, b.hasSuffix(" ") { autoSpace = false; refresh(); return }
        if !autocorrect(tail: " ") { learnLast() }
        insert(" ")
        touches = []; touchWord = 0
        if page > 0 { setPage(0) }
        autoShift()
        refresh()
    }

    private func enter() {
        if !raw.isEmpty { resetComposer(commit: true); if language.isCJK { return } }
        switch target {
        case .field:
            learnLast()
            proxy?.insertText("\n")
            undoStack.removeAll()
            autoShift()
            refresh()
        case .translator: insertTranslation()
        case .aiPrompt: runAI(.custom, instruction: buffer)
        case .gifSearch: panel = .gif; target = .field       // the panel reads the query from `buffer`
        case .emojiSearch: if let e = EmojiCatalog.shared.search(buffer).first { closeBox(); insert(e.emoji) }
        case .script:
            let p = scriptPrompt, t = buffer
            closeBox()
            p?.done(t)
        }
    }

    func canvasDelete(count: Int) {
        if !raw.isEmpty { compose(nil); return }
        if let c = correction, before.hasSuffix(c.fixed + c.tail) {
            // backspace right after an autocorrection brings back what was typed
            remove(c.fixed.count + c.tail.count, record: false)
            insert(c.typed, record: false)
            rejected.insert(c.typed.lowercased())
            if s.learnWords, !s.incognito { engine.learn(c.typed, after: "", boost: 2) }
            correction = nil
            refresh()
            return
        }
        correction = nil
        autoSpace = false
        if target == .field, proxy?.selectedText?.isEmpty == false { proxy?.deleteBackward() } else { remove(count) }
        if touches.count >= 2 { touches.removeLast(2) }
        autoShift()
        refresh()
    }

    func canvasDeleteWords(_ n: Int) {
        resetComposer()
        var b = Substring(before), count = 0
        for _ in 0..<n {
            while let c = b.last, c.isWhitespace { b.removeLast(); count += 1 }
            let word = b.last.map { $0.isLetter || $0.isNumber } ?? false
            while let c = b.last, !c.isWhitespace, (c.isLetter || c.isNumber || c == "'") == word { b.removeLast(); count += 1 }
        }
        remove(count)
        touches = []
        autoShift()
        refresh()
    }

    private func learnLast() {
        guard s.learnWords, !s.incognito, !secure, target == .field, language.composer == "NONE" else { return }
        let w = words()
        guard w.word.count > 1 else { return }
        engine.learn(w.word, after: w.prev)
        if s.pluginsOn.isEmpty == false { scripts.emit("word", w.word) }
    }

    @discardableResult
    private func autocorrect(tail: String) -> Bool {
        guard s.autoCorrect, language.autoCorrect, engine.hasDictionary, !secure, target != .emojiSearch, target != .gifSearch else { return false }
        if target == .field {
            if proxy?.autocorrectionType == .no { return false }
            if let k = proxy?.keyboardType, k == .emailAddress || k == .URL { return false }
        }
        let w = words()
        guard !w.word.isEmpty, !rejected.contains(w.word.lowercased()) else { return false }
        let slips = touchWord == w.word.count ? touches : nil
        guard let fix = engine.correct(w.word, w.prev, w.prev2, normal: s.correctionStrength == "NORMAL", touches: slips), fix != w.word else { return false }
        remove(w.word.count)
        insert(fix)
        correction = (w.word, fix, tail)
        if s.learnWords, !s.incognito { engine.learn(fix, after: w.prev) }
        return true
    }

    private func expandShortcut() -> Bool {
        let token = before.split(whereSeparator: \.isWhitespace).last.map(String.init) ?? ""
        guard !token.isEmpty, before.last?.isWhitespace == false else { return false }
        for p in PluginStore.shared.active(s) {
            if let t = p.shortcuts[token] {
                remove(token.count)
                insert(Templates.expand(t, clipboard: clips.first ?? "") + " ")
                refresh()
                return true
            }
        }
        return false
    }

    // MARK: composers (Hangul, Telex, Kana, Pinyin, Ethiopic, Bangla)

    private func compose(_ t: String?) {
        if let t = t { raw += t } else { raw.removeLast() }
        let next = language.composer == "PINYIN" ? raw : raw.isEmpty ? "" : engine.compose(language.composer, raw)
        // only the part that changed is rewritten
        let keep = zip(shown, next).prefix { $0 == $1 }.count
        remove(shown.count - keep, record: false)
        insert(String(next.dropFirst(keep)), record: false)
        shown = next
        if language.isCJK { candidates = raw.isEmpty ? [] : engine.candidates(language.composer, raw) } else { refresh() }
    }

    private func resetComposer(commit: Bool = false) {
        raw = ""
        shown = ""
        if !candidates.isEmpty { candidates = [] }
    }

    func pick(_ i: Int) {
        guard candidates.indices.contains(i) else { resetComposer(); return }
        let c = candidates[i]
        remove(shown.count, record: false)
        insert(c.text)
        let rest = String(raw.dropFirst(c.consumed))
        raw = ""
        shown = ""
        candidates = []
        if !rest.isEmpty {
            raw = String(rest.dropLast())
            shown = ""
            compose(String(rest.suffix(1)))
        }
    }

    private func cjkPunctuation(_ t: String) -> String {
        let kana = language.composer == "KANA"
        return [",": kana ? "、" : "，", ".": "。", "?": "？", "!": "！", ":": kana ? ":" : "：", ";": kana ? ";" : "；"][t] ?? t
    }

    // MARK: swipe

    func canvasGlide(_ points: [CGPoint], _ times: [Double], letters: [(Character, CGPoint)], keyWidth: CGFloat) {
        guard engine.hasDictionary, !secure, language.composer == "NONE" else { return }
        let w = words(), high = shift
        generation += 1
        let g = generation
        engine.queue.async { [weak self] in
            guard let self = self else { return }
            let found = self.engine.swipe(points, times, letters, keyWidth, w.word.isEmpty ? w.prev : w.word, w.word.isEmpty ? w.prev2 : w.prev)
            DispatchQueue.main.async {
                guard g == self.generation, let first = found.first else { return }
                func cased(_ s: String) -> String { high == .caps ? s.uppercased() : high == .on ? s.prefix(1).uppercased() + s.dropFirst() : s }
                let gap = self.before.isEmpty || self.before.last?.isWhitespace == true || "'’([«\"“".contains(self.before.last ?? " ") ? "" : " "
                self.insert(gap + cased(first))
                self.correction = nil
                self.touches = []
                if self.s.learnWords, !self.s.incognito { self.engine.learn(first, after: w.prev) }
                self.suggestions = found.enumerated().map { Suggestion(text: cased($0.element), primary: $0.offset == 0) }
                self.setShift(high == .caps ? .caps : .off)
                self.feedback(0.8, nil)
                self.fieldEmpty = false
            }
        }
    }

    // MARK: suggestions

    private func setEmpty(_ v: Bool) { if fieldEmpty != v { fieldEmpty = v } }
    func contextChanged() {
        setEmpty(target == .field && proxy?.hasText != true)
        autoShift()
        refresh()
    }

    /// The host app moved the cursor or changed the text.
    func hostChangedText() {
        // iOS reports every letter twice (text and selection): one check per turn is enough
        guard !hostCheck else { return }
        hostCheck = true
        DispatchQueue.main.async { [weak self] in self?.hostCheck = false; self?.readHost() }
    }
    private func readHost() {
        if !shown.isEmpty, !before.hasSuffix(shown) { resetComposer() }
        setEmpty(target == .field && proxy?.hasText != true)
        if raw.isEmpty { autoShift(); refresh() }
    }

    func refresh() {
        if target == .field { setEmpty(proxy?.hasText != true && before.isEmpty) }
        guard s.suggestions, !secure, language.composer == "NONE" || language.composer == "TELEX" || language.composer == "HANGUL", target != .emojiSearch, target != .gifSearch else {
            if !suggestions.isEmpty { suggestions = [] }
            return
        }
        generation += 1
        let g = generation, w = words(), emoji = s.emojiSuggestions, ready = engine.hasDictionary, locale = language.locale
        let correcting = s.autoCorrect && language.autoCorrect
        engine.queue.asyncAfter(deadline: .now() + 0.03) { [weak self] in
            guard let self = self, g == self.generation else { return }
            var list = ready ? self.engine.suggest(w.word, w.prev, w.prev2) : []
            if list.isEmpty, !w.word.isEmpty { list = SystemWords.suggest(w.word, locale) }
            DispatchQueue.main.async {
                guard g == self.generation else { return }
                var out: [Suggestion] = []
                if w.word.isEmpty {
                    let up = self.shift == .on
                    out = list.prefix(3).map { x -> Suggestion in Suggestion(text: up ? x.prefix(1).uppercased() + x.dropFirst() : x) }
                }
                else {
                    let known = list.contains { $0.lowercased() == w.word.lowercased() }
                    let top = list.filter { $0.lowercased() != w.word.lowercased() }
                    if known || !correcting || top.isEmpty {
                        if let a = top.first { out.append(Suggestion(text: a)) }
                        out.append(Suggestion(text: w.word, primary: true, kind: .keep))
                        if top.count > 1 { out.append(Suggestion(text: top[1])) }
                    } else {
                        out = [Suggestion(text: w.word, kind: .keep), Suggestion(text: top[0], primary: true)]
                        if top.count > 1 { out.append(Suggestion(text: top[1])) }
                    }
                }
                if emoji, EmojiCatalog.ready, let e = EmojiCatalog.shared.suggestion(w.word.isEmpty ? w.prev : w.word) {
                    let item = Suggestion(text: e, kind: .emoji)
                    if out.count >= 3 { out[2] = item } else { out.append(item) }
                }
                if self.suggestions != out { self.suggestions = out }
            }
        }
    }

    func choose(_ x: Suggestion) {
        feedback(0.8, nil)
        switch x.kind {
        case .emoji: insert((before.isEmpty || before.last?.isWhitespace == true ? "" : " ") + x.text); addRecent(x.text)
        case .result: insert(x.text)
        case .clip: insert(x.text); offer = nil
        case .word, .keep:
            let w = words()
            remove(w.word.count)
            insert(x.text + " ")
            autoSpace = true
            if x.kind == .keep { rejected.insert(x.text.lowercased()) }
            if s.learnWords, !s.incognito { engine.learn(x.text, after: w.prev, boost: x.kind == .keep ? 3 : 1) }
        }
        raw = ""; shown = ""
        correction = nil
        touches = []; touchWord = 0
        autoShift()
        refresh()
    }

    func forget(_ word: String) {
        engine.forget(word)
        flash(T("«\(word)» dimenticata", "Forgot “\(word)”"))
        refresh()
    }

    // MARK: panels

    func open(_ p: Panel) {
        resetComposer(commit: true)
        let same = panel == p
        if target != .field { target = .field; buffer = "" }
        toolbarOpen = false
        replies = []
        panel = same ? .keyboard : p
        if panel == .translate { target = .translator }
        if panel == .clipboard { syncClipboard(force: true) }
        if panel == .plugins { scripts.objectWillChange.send() }
        contextChanged()
    }

    /// Back to letters, from any panel or box.
    func closeBox() {
        target = .field
        buffer = ""
        translation = ""
        replies = []
        scriptPrompt = nil
        panel = .keyboard
        contextChanged()
    }

    func search(_ t: InputTarget) { buffer = ""; panel = .keyboard; target = t; contextChanged() }

    func tool(_ id: String) {
        mark("tool \(id)")
        feedback(0.8, nil)
        switch id {
        case "plugins": open(.plugins)
        case "translate": open(.translate)
        case "ai_fix": open(.ai)
        case "gif": open(.gif)
        case "clipboard": open(.clipboard)
        case "emoji": open(.emoji)
        case "undo": undo()
        case "redo": redo()
        case "one_handed": store.edit { $0.oneHanded = $0.oneHanded == "OFF" ? "RIGHT" : $0.oneHanded == "RIGHT" ? "LEFT" : "OFF" }
        case "incognito":
            store.edit { $0.incognito.toggle() }
            flash(s.incognito ? T("Incognito: parole e appunti non vengono salvati", "Incognito: words and clips are not saved") : T("Incognito disattivato", "Incognito off"))
        case "hide": controller?.dismissKeyboard()
        default:
            if id.hasPrefix("btn:") { scripts.press(String(id.dropFirst(4))) }
            if id.hasPrefix("pin:") {
                let p = id.dropFirst(4).split(separator: "#")
                if p.count == 2, let plug = PluginStore.shared.byId(String(p[0])), let i = Int(p[1]), plug.actions.indices.contains(i) { run(plug.actions[i]) }
            }
        }
    }

    func flash(_ t: String) {
        status = t
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in if self?.status == t { self?.status = nil } }
    }

    func addRecent(_ e: String) {
        recents.removeAll { $0 == e }
        recents.insert(e, at: 0)
        if recents.count > 40 { recents.removeLast(recents.count - 40) }
        AppGroup.defaults.set(recents, forKey: "emoji.recents")
    }
    func emoji(_ e: String) { feedback(0.8, nil); insert(e); addRecent(e); fieldEmpty = false }

    // MARK: translator

    private func bufferChanged() {
        guard target == .translator else { return }
        let text = buffer
        job?.cancel()
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { translation = ""; translating = false; return }
        guard fullAccess else { translation = T("Serve l'Accesso completo", "Full Access is needed"); return }
        translating = true
        let to = s.translateTarget
        job = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            if Task.isCancelled { return }
            do {
                let out = try await Translator.translate(text, to: to)
                guard !Task.isCancelled else { return }
                self?.translation = out
            } catch { if !(error is CancellationError) { self?.translation = "⚠︎ " + error.localizedDescription } }
            self?.translating = false
        }
    }
    func setTranslateTarget(_ c: String) {
        store.edit { $0.translateTarget = c; $0.recentTargets = Array(([c] + $0.recentTargets.filter { $0 != c }).prefix(6)) }
        bufferChanged()
    }
    func insertTranslation() {
        guard !translation.isEmpty, !translation.hasPrefix("⚠︎"), !translating else { return }
        let t = translation
        closeBox()
        insert(t)
        contextChanged()
    }

    // MARK: AI

    private struct Scope { let text: String; let selection: Bool; let before: String; let after: String }

    private func scope() -> Scope {
        if let sel = proxy?.selectedText, !sel.isEmpty { return Scope(text: sel, selection: true, before: "", after: "") }
        let b = proxy?.documentContextBeforeInput ?? "", a = proxy?.documentContextAfterInput ?? ""
        return Scope(text: b + a, selection: false, before: b, after: a)
    }

    private func replace(_ x: Scope, with out: String) {
        if x.selection { proxy?.insertText(out); return }
        if !x.after.isEmpty { proxy?.adjustTextPosition(byCharacterOffset: x.after.count) }
        // the host app applies the cursor move asynchronously
        DispatchQueue.main.asyncAfter(deadline: .now() + (x.after.isEmpty ? 0 : 0.08)) { [weak self] in
            guard let self = self else { return }
            for _ in 0..<x.text.count { self.proxy?.deleteBackward() }
            self.proxy?.insertText(out)
            self.undoStack.append(Edit(removed: x.text, added: out, time: .distantPast))
            self.redoStack.removeAll()
            self.contextChanged()
        }
    }

    func runAI(_ task: AITask, instruction: String = "") {
        guard busyTask == nil else { return }
        guard fullAccess else { flash(T("L'IA richiede l'Accesso completo", "AI needs Full Access")); return }
        if task.id == "custom", instruction.trimmingCharacters(in: .whitespaces).isEmpty { return }
        if target != .field { target = .field; buffer = ""; panel = .ai }
        resetComposer()
        let x = scope(), lang = language.base
        busyTask = task.id
        replies = []
        job?.cancel()
        job = Task { @MainActor [weak self] in
            guard let self = self else { return }
            do {
                let (out, who) = try await AI.run(task, text: x.text, instruction: instruction, settings: self.s, language: lang)
                self.busyTask = nil
                mark("ai \(task.id) by \(who): \(x.text) -> \(out)")
                let now = self.scope()
                guard x.text == now.text else { self.flash(T("Il testo è cambiato: riprova", "The text changed: try again")); return }
                switch task.id {
                case "smart_reply": self.replies = out.components(separatedBy: "|||").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                case "continue": self.insert((x.before.last?.isWhitespace == false && out.first?.isPunctuation == false ? " " : "") + out)
                default:
                    if out == x.text { self.flash(T("È già corretto", "Already correct")) } else { self.replace(x, with: out); self.flash("✓ " + who) }
                }
            } catch {
                self.busyTask = nil
                mark("ai failed \(error.localizedDescription)")
                if !(error is CancellationError) { self.flash(error.localizedDescription) }
            }
        }
    }
    func useReply(_ t: String) { replace(scope(), with: t); closeBox() }

    // MARK: GIF

    func send(_ g: GifItem) {
        guard fullAccess else { flash(T("Le GIF richiedono l'Accesso completo", "GIFs need Full Access")); return }
        status = T("Scarico la GIF…", "Downloading the GIF…")
        Task { @MainActor [weak self] in
            do {
                let d = try await Net.data(g.full, timeout: 20)
                guard d.count < 20_000_000 else { throw ServiceError(T("GIF troppo grande", "The GIF is too large")) }
                UIPasteboard.general.setData(d, forPasteboardType: "com.compuserve.gif")
                self?.clipStore.seen = UIPasteboard.general.changeCount
                self?.status = nil
                self?.flash(T("GIF copiata: tieni premuto nel messaggio e scegli Incolla", "GIF copied: press and hold in the message and choose Paste"))
            } catch { self?.status = nil; self?.flash(error.localizedDescription) }
        }
    }

    // MARK: clipboard

    func syncClipboard(force: Bool = false) {
        guard fullAccess, s.clipboardHistory, !s.incognito, !secure else { return }
        let board = UIPasteboard.general
        guard board.changeCount != clipStore.seen, force || s.clipboardOffer else { return }
        clipStore.seen = board.changeCount
        guard board.hasStrings, let t = board.string, !t.isEmpty, t.count < 50_000 else { return }
        clips.removeAll { $0 == t }
        clips.insert(t, at: 0)
        if clips.count > s.clipboardSize { clips.removeLast(clips.count - s.clipboardSize) }
        clipStore.save(clips, pinned)
        if s.clipboardOffer, panel == .keyboard {
            offer = t
            DispatchQueue.main.asyncAfter(deadline: .now() + 40) { [weak self] in if self?.offer == t { self?.offer = nil } }
        }
        scripts.emit("clipboard", t)
    }
    func paste(_ t: String) { feedback(0.8, nil); insert(t); offer = nil; contextChanged() }
    func togglePin(_ t: String) {
        if pinned.contains(t) { pinned.removeAll { $0 == t }; if !clips.contains(t) { clips.insert(t, at: 0) } } else { pinned.insert(t, at: 0) }
        clipStore.save(clips, pinned)
    }
    func removeClip(_ t: String) { clips.removeAll { $0 == t }; pinned.removeAll { $0 == t }; clipStore.save(clips, pinned) }
    func clearClips() { clips = []; clipStore.save(clips, pinned) }

    // MARK: voice (recorded by the app, because iOS keyboards cannot use the microphone)

    func insertVoice() {
        guard let box = Relay.get("voice"), let t = String(data: box.data, encoding: .utf8), !t.isEmpty else { return }
        let age = Date().timeIntervalSince1970 - box.time
        Relay.put("voice", Data())
        guard age < 600, !secure else { return }
        let b = before
        insert((b.isEmpty || b.last?.isWhitespace == true ? "" : " ") + t)
        contextChanged()
        scripts.emit("voice", t)
    }

    // MARK: plugin actions

    func run(_ a: PluginAction) {
        feedback(0.8, nil)
        switch a.type {
        case "insert": insert(Templates.expand(a.text, text: proxy?.selectedText ?? "", clipboard: clips.first ?? ""))
        case "transform":
            if let sel = proxy?.selectedText, !sel.isEmpty { proxy?.insertText(Transforms.apply(a, sel)); return }
            if a.scope == "text" { let x = scope(); if !x.text.isEmpty { replace(x, with: Transforms.apply(a, x.text)) }; return }
            let b = before
            var word = b.split(whereSeparator: \.isWhitespace).last.map(String.init) ?? ""
            if a.transform == "calc" {
                let start = b.lastIndex { !"0123456789.,+-−×÷*/^%() ".contains($0) }.map { b.index(after: $0) } ?? b.startIndex
                word = String(b[start...]).trimmingCharacters(in: .whitespaces)
            }
            guard !word.isEmpty, before.hasSuffix(word) else { flash(T("Scrivi o seleziona del testo", "Type or select some text")); return }
            remove(word.count)
            insert(Transforms.apply(a, word))
        case "key": editKey(a.key)
        case "http":
            guard fullAccess else { flash(T("Serve l'Accesso completo", "Full Access is needed")); return }
            let x = scope(), clip = clips.first ?? ""
            let url = Templates.expand(a.url, text: x.text, clipboard: clip, url: true)
            guard url.hasPrefix("https://") else { flash(T("Sono ammessi solo indirizzi https", "Only https addresses are allowed")); return }
            Task { @MainActor [weak self] in
                do {
                    var h = a.headers.mapValues { Templates.expand($0, text: x.text, clipboard: clip) }
                    if a.method == "POST", h["Content-Type"] == nil { h["Content-Type"] = "application/json" }
                    let d = try await Net.data(url, method: a.method, headers: h, body: a.method == "POST" ? Data(Templates.expand(a.body, text: x.text, clipboard: clip).utf8) : nil)
                    var node: Any? = Net.json(d) ?? String(data: d, encoding: .utf8)
                    for part in a.jsonPath.split(separator: ".") { node = KeyboardModel.step(node, String(part)) }
                    if let n = node { self?.insert("\(n)") }
                } catch { self?.flash(error.localizedDescription) }
            }
        default: break
        }
    }

    /// One step of "a.0.b" inside a JSON answer.
    private static func step(_ node: Any?, _ key: String) -> Any? {
        if let map = node as? JSONMap { return map[key] }
        if let list = node as? [Any], let i = Int(key), list.indices.contains(i) { return list[i] }
        return nil
    }

    func editKey(_ k: String) {
        switch k {
        case "left": proxy?.adjustTextPosition(byCharacterOffset: -1)
        case "right": proxy?.adjustTextPosition(byCharacterOffset: 1)
        case "home": proxy?.adjustTextPosition(byCharacterOffset: -(proxy?.documentContextBeforeInput?.count ?? 0))
        case "end": proxy?.adjustTextPosition(byCharacterOffset: proxy?.documentContextAfterInput?.count ?? 0)
        case "tab": insert("\t")
        case "enter": enter()
        case "delete_word": canvasDeleteWords(1)
        case "undo": undo()
        case "redo": redo()
        case "copy", "cut", "select_all":
            // iOS keyboards cannot create a selection; copy and cut act on the selection or on all the text they can see
            let x = scope()
            guard !x.text.isEmpty, fullAccess else { flash(T("Non c'è testo da copiare", "There is no text to copy")); return }
            UIPasteboard.general.string = x.text
            if k == "cut" { replace(x, with: "") }
            flash(x.selection ? T("Copiato", "Copied") : T("Copiato tutto il testo", "Copied all the text"))
        case "paste": if fullAccess, let t = UIPasteboard.general.string { insert(t) }
        default: break
        }
    }
}

/// Spelling words from iOS for languages without a bundled list.
enum SystemWords {
    private static let checker = UITextChecker()
    static func suggest(_ w: String, _ locale: String) -> [String] {
        let id = locale.replacingOccurrences(of: "-", with: "_")
        guard let lang = UITextChecker.availableLanguages.first(where: { $0 == id || $0.hasPrefix(String(id.prefix(2))) }) else { return [] }
        let r = NSRange(location: 0, length: (w as NSString).length)
        let done = checker.completions(forPartialWordRange: r, in: w, language: lang) ?? []
        let bad = checker.rangeOfMisspelledWord(in: w, range: r, startingAt: 0, wrap: false, language: lang).location != NSNotFound
        let fix = bad ? checker.guesses(forWordRange: r, in: w, language: lang) ?? [] : [w]
        return Array((fix.prefix(2) + done.prefix(3)))
    }
}

final class ClipStore {
    private struct Saved: Codable { var clips: [String]; var pinned: [String] }
    private let file = AppGroup.file("clips.json")
    var seen: Int {
        get { AppGroup.defaults.integer(forKey: "clip.seen") }
        set { AppGroup.defaults.set(newValue, forKey: "clip.seen") }
    }
    func load() -> ([String], [String]) {
        guard let d = try? Data(contentsOf: file), let s = try? JSONDecoder().decode(Saved.self, from: d) else { return ([], []) }
        return (s.clips, s.pinned)
    }
    func save(_ c: [String], _ p: [String]) {
        if let d = try? JSONEncoder().encode(Saved(clips: c, pinned: p)) { try? d.write(to: file, options: [.atomic, .completeFileProtection]) }
    }
}

import Combine
import Foundation

struct CustomAI: Codable, Hashable, Identifiable {
    var id = UUID().uuidString
    var name = "", url = "", model = ""
    var anthropic = false
}

/// Every option, with the defaults of the Android app.
struct KBSettings: Codable, Equatable {
    // look
    var design = "EXPRESSIVE"
    var skin = ""                       // plugin id of the theme, "" = Material Expressive
    var skinOptions: [String: [String: String]] = [:]
    var themeMode = "SYSTEM"            // SYSTEM, LIGHT, DARK, AMOLED
    var seed = "#FF6750A4"
    var colors = ColorOverrides()
    var shape = "COOKIE_12"
    var shapeAmount = "FULL"            // FULL, ACCENTS, NONE
    var font = "ROUNDED"
    var fontWeight = 700
    var labelScale = 1.0
    var cornerRadius = 16.0
    var cornerUser = false
    var keyOpacity = 1.0
    var keyBorders = false
    var keyPlates = true
    var seamless = true                 // no colour of our own above the strip iOS draws below
    var bgImage = 0                     // version of the picture, 0 = none
    var bgDim = 0.35
    var popupPreview = true
    var showHints = true
    var glideTrail = true
    var pressAnimation = true
    var openAnimation = "NONE"          // NONE, SPRING, DOMINO, RIPPLE, CASCADE
    var panelAnimations = true
    var animPanel = "WAVE"              // WAVE, WAVE_SCALE, CENTER, SPLIT, FOLD, FADE, NONE
    var panelAnimSpeed = 1.0
    // size
    var keyHeight = 54.0
    var headerHeight = 48.0
    var keySpacing = 5.0
    var rowSpacing = 8.0
    var sidePadding = 6.0
    var bottomPadding = 4.0
    var keyboardWidth = 1.0
    var oneHanded = "OFF"               // OFF, LEFT, RIGHT
    var oneHandedWidth = 0.7
    var splitLandscape = false
    // layout
    var languages = ["it", "en"]
    var currentLanguage = "it"
    var numberRow = false
    var showGlobe = true
    var showEmojiKey = true
    var spaceLeft = ""
    var spaceRight = ""
    var customRows: [String: [[String]]] = [:]
    // typing
    var autoCorrect = true
    var correctionStrength = "NORMAL"   // SAFE, NORMAL
    var autoCapitalize = true
    var doubleSpacePeriod = true
    var suggestions = true
    var emojiSuggestions = true
    var autoSpacePunctuation = true
    var autoPair = false
    var glide = true
    var swipeUpSymbols = true
    var spaceSwipe = "CURSOR"           // CURSOR, LANGUAGE, OFF
    var backspaceSwipe = true
    var longPressMs = 320.0
    var learnWords = true
    var incognito = false
    var calculator = true
    var symbolsReturn = false
    // feedback
    var haptics = true
    var hapticStyle = "LIGHT"           // LIGHT, SOFT, RIGID, MEDIUM
    var sound = false
    // header
    var showHeader = true
    var showMic = true
    var toolbar = ["plugins", "translate", "ai_fix", "gif", "clipboard", "undo", "redo", "emoji", "one_handed", "incognito", "settings", "hide"]
    var toolbarHidden: [String] = []
    // panels
    var clipboardHistory = true
    var clipboardSize = 50
    var clipboardOffer = true
    var emojiStyle = "SYSTEM"           // SYSTEM, twemoji, noto, blob, openmoji
    var emojiSize = 32.0
    var translateTarget = "en"
    var recentTargets: [String] = []
    // AI
    var aiProvider = "AUTO"
    var aiModels: [String: String] = [:]
    var customAI: [CustomAI] = []
    var voiceCleanup = true
    var voiceLanguage = "AUTO"
    // plugins
    var pluginsOn: [String: Bool] = [:]
    var pluginConfig: [String: [String: String]] = [:]

    init() {
        let code = String((Locale.preferredLanguages.first ?? "en").prefix(2))
        if code != "it", LanguageStore.shared.byId(code) != nil {
            languages = code == "en" ? ["en"] : [code, "en"]
            currentLanguage = code
            translateTarget = code == "en" ? "es" : "en"
        }
    }

    /// Reads saved settings on top of the defaults: a missing or damaged field never loses the others.
    static func read(_ data: Data) -> KBSettings? {
        guard let raw = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let base = try? JSONEncoder().encode(KBSettings()),
              var good = (try? JSONSerialization.jsonObject(with: base)) as? [String: Any] else { return nil }
        func decode(_ map: [String: Any]) -> KBSettings? {
            guard let d = try? JSONSerialization.data(withJSONObject: map) else { return nil }
            return try? JSONDecoder().decode(KBSettings.self, from: d)
        }
        let known = raw.filter { good[$0.key] != nil }
        if let all = decode(good.merging(known) { $1 }) { return all }
        for (k, v) in known {
            var attempt = good
            attempt[k] = v
            if decode(attempt) != nil { good = attempt }
        }
        return decode(good)
    }

    var toolbarVisible: [String] {
        let known = KBSettings.allTools
        let ordered = toolbar.filter { known.contains($0) } + known.filter { !toolbar.contains($0) }
        return ordered.filter { !toolbarHidden.contains($0) }
    }
    static let allTools = ["plugins", "translate", "ai_fix", "gif", "clipboard", "undo", "redo", "emoji", "one_handed", "incognito", "settings", "hide"]
}

/// The one live copy of the settings in each process.
final class SettingsStore: ObservableObject {
    static let shared = SettingsStore()
    private var seen = 0.0              // time of the copy we hold

    @Published var value: KBSettings {
        didSet { if value != oldValue && !loading { save() } }
    }
    private var loading = false
    private var token: NSObjectProtocol?

    private init() {
        Relay.pullFiles()
        let box = Relay.get("settings"), first = AppGroup.defaults.data(forKey: "settings.v1")   // the second is from the first version
        value = (box?.data ?? first).flatMap(KBSettings.read) ?? KBSettings()
        seen = box?.time ?? 0
        if box == nil, !Relay.isKeyboard, let d = first { seen = Relay.putSoon("settings", d) }
        AppGroup.observeChanges()
        token = NotificationCenter.default.addObserver(forName: .ekSettingsChanged, object: nil, queue: .main) { [weak self] _ in self?.reload() }
    }

    func reload() {
        Relay.pullFiles()
        guard let box = Relay.get("settings"), box.time > seen else { return }
        seen = box.time
        guard let fresh = KBSettings.read(box.data), fresh != value else { return }
        mark("settings arrived \(fresh.design)")
        loading = true
        value = fresh
        loading = false
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(value) else { return }
        seen = Relay.putSoon("settings", data)
    }

    func edit(_ change: (inout KBSettings) -> Void) {
        var copy = value
        change(&copy)
        value = copy
    }
}

/// One-tap designs (Design.kt).
struct DesignStyle: Identifiable {
    let id, title, subtitle, skin, shape, font: String
    let corner: Double
    let weight: Int

    static let all: [DesignStyle] = [
        .init(id: "EXPRESSIVE", title: "Material 3 Expressive", subtitle: T("Forme a biscotto e tasti che si trasformano", "Cookie shapes and morphing keys"), skin: "", shape: "COOKIE_12", font: "ROUNDED", corner: 16, weight: 700),
        .init(id: "MATERIAL", title: "Material 3 · Google", subtitle: T("Come Gboard: tasti ordinati, colori Material You", "Like Gboard: tidy keys, Material You colours"), skin: "builtin.material", shape: "CIRCLE", font: "SYSTEM", corner: 8, weight: 500),
        .init(id: "GLASS", title: "Liquid Glass", subtitle: T("Vetro satinato, font Inter e Invio blu", "Frosted glass, Inter font and a blue Return"), skin: "builtin.liquid-glass", shape: "CIRCLE", font: "INTER", corner: 10.5, weight: 400),
        .init(id: "CLASSIC", title: T("Classico", "Classic"), subtitle: T("Tasti bianchi su grigio, Invio blu", "White keys on grey, blue Return"), skin: "builtin.classic", shape: "CIRCLE", font: "SYSTEM", corner: 6, weight: 400),
        .init(id: "NEON", title: "Neon", subtitle: T("Sfondo quasi nero e contorni luminosi", "Near-black with glowing outlines"), skin: "builtin.neon", shape: "CIRCLE", font: "TEKTUR", corner: 7, weight: 500),
        .init(id: "NEUMORPH", title: T("Neumorfismo", "Neumorphism"), subtitle: T("Tasti morbidi in rilievo", "Soft raised keys"), skin: "builtin.neumorph", shape: "CIRCLE", font: "ROUNDED", corner: 14, weight: 600),
        .init(id: "MINECRAFT", title: "Pixel", subtitle: T("Pietra e terra a pixel, Invio verde", "Pixel stone and dirt, green Return"), skin: "builtin.minecraft", shape: "CIRCLE", font: "PIXEL", corner: 0, weight: 500),
        .init(id: "SAMSUNG", title: "One UI", subtitle: T("Tasti chiari e piatti, accento blu", "Light flat keys, blue accent"), skin: "builtin.samsung", shape: "CIRCLE", font: "SYSTEM", corner: 9, weight: 400),
        .init(id: "NOTHING", title: "Nothing", subtitle: T("Bianco e nero, font a matrice, accento rosso", "Monochrome, dot-matrix font, red accent"), skin: "builtin.nothing", shape: "CIRCLE", font: "MATRIX", corner: 10, weight: 400)
    ]

    func apply(to s: inout KBSettings) {
        s.design = id
        s.skin = skin
        s.shape = shape
        s.font = font
        s.fontWeight = weight
        s.cornerRadius = corner
        s.cornerUser = false
        // a new design starts from its own colours; the accent the user picked stays
        s.colors = ColorOverrides(accent: s.colors.accent, accentText: s.colors.accentText)
    }
}

import PhotosUI
import SwiftUI

private struct PreviewCard: View {
    @EnvironmentObject var store: SettingsStore
    @Environment(\.colorScheme) var mode
    var body: some View {
        let s = store.value
        KeyboardPreview(settings: s, dark: mode == .dark).frame(height: CGFloat(s.keyHeight * 4 + s.rowSpacing * 3 + 16) * 0.86).clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .accessibilityLabel(T("Anteprima della tastiera", "Keyboard preview"))
    }
}

/// Colour picker bound to a "#AARRGGBB" string; empty means automatic.
struct ColorRow: View {
    let title: String
    @Binding var hex: String
    let auto: RGBA
    var body: some View {
        HStack {
            ColorPicker(title, selection: Binding(get: { (RGBA(hex: hex) ?? auto).color }, set: { hex = RGBA(UIColor($0)).hex }))
            if !hex.isEmpty { Button { hex = "" } label: { Image(systemName: "arrow.counterclockwise") }.accessibilityLabel(T("Automatico", "Automatic")) }
        }
    }
}

struct LookView: View {
    @EnvironmentObject var store: SettingsStore
    @Environment(\.colorScheme) var mode
    @State private var photo: PhotosPickerItem?
    @State private var file: SharedFile?
    private let seeds = ["#FF6750A4", "#FF0061A4", "#FF006E1C", "#FF8B5000", "#FFBA1A1A", "#FF9C4275", "#FF006A6A", "#FF5E6300", "#FF000000"]

    var body: some View {
        let t = Theme.make(store.value, systemDark: mode == .dark), p = t.palette
        Page(title: T("Aspetto", "Look")) {
            PreviewCard()
            Card(title: T("Tema", "Theme")) {
                Pick(title: T("Modalità", "Mode"), value: $store.value.themeMode, options: [("SYSTEM", T("Come il telefono", "Follow the phone")), ("LIGHT", T("Chiaro", "Light")), ("DARK", T("Scuro", "Dark")), ("AMOLED", T("Nero", "Black"))])
                Toggle(T("Sfondo unito alla barra di iOS", "Blend with the iOS bar below"), isOn: $store.value.seamless)
                options(t)
            }
            Card(title: T("Colore principale", "Main colour")) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 46), spacing: 10)], spacing: 10) {
                    ForEach(seeds, id: \.self) { h in
                        Button { store.value.seed = h } label: {
                            ZStack { ExpressiveShape(id: store.value.seed == h ? "COOKIE_9" : "CIRCLE").fill((RGBA(hex: h) ?? .black).color); if store.value.seed == h { Image(systemName: "checkmark").foregroundColor(.white) } }.frame(width: 44, height: 44)
                        }.accessibilityLabel(h)
                    }
                }
                ColorPicker(T("Altro colore", "Another colour"), selection: Binding(get: { (RGBA(hex: store.value.seed) ?? .black).color }, set: { store.value.seed = RGBA(UIColor($0)).hex }), supportsOpacity: false)
            }
            Card(title: T("Colori dei tasti", "Key colours")) {
                ColorRow(title: T("Sfondo", "Background"), hex: $store.value.colors.background, auto: p.background)
                ColorRow(title: T("Tasti", "Keys"), hex: $store.value.colors.key, auto: p.letter)
                ColorRow(title: T("Lettere", "Letters"), hex: $store.value.colors.keyText, auto: p.onLetter)
                ColorRow(title: T("Tasti funzione", "Function keys"), hex: $store.value.colors.func, auto: p.function)
                ColorRow(title: T("Accento", "Accent"), hex: $store.value.colors.accent, auto: p.accent)
                ColorRow(title: T("Testo sull'accento", "Text on accent"), hex: $store.value.colors.accentText, auto: p.onAccent)
                SliderRow(title: T("Opacità dei tasti", "Key opacity"), value: $store.value.keyOpacity, range: 0.2...1, step: 0.05)
                Toggle(T("Contorno dei tasti", "Key outlines"), isOn: $store.value.keyBorders)
                Toggle(T("Riquadro sotto le lettere", "Key plates"), isOn: $store.value.keyPlates)
            }
            Card(title: T("Forme", "Shapes")) {
                Pick(title: T("Quante forme", "How many shapes"), value: $store.value.shapeAmount, options: [("FULL", T("Tante", "Lots")), ("ACCENTS", T("Solo accenti", "Accents only")), ("NONE", T("Nessuna", "None"))])
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 46), spacing: 8)], spacing: 8) {
                    ForEach(ShapeLibrary.order, id: \.self) { s in
                        Button { store.value.shape = s } label: { ExpressiveShape(id: s).fill((store.value.shape == s ? t.scheme.primary : t.scheme.primaryContainer).color).frame(width: 42, height: 42) }.accessibilityLabel(s)
                    }
                }
            }
            Card(title: T("Lettere", "Letters")) {
                Pick(title: "Font", value: $store.value.font, options: Fonts.names.map { ($0.id, $0.title) })
                SliderRow(title: T("Spessore", "Weight"), value: Binding(get: { Double(store.value.fontWeight) }, set: { store.value.fontWeight = Int($0) }), range: 300...900, step: 100)
                SliderRow(title: T("Grandezza", "Size"), value: $store.value.labelScale, range: 0.7...1.4, step: 0.05)
                Toggle(T("Simboli piccoli nell'angolo", "Small corner symbols"), isOn: $store.value.showHints)
            }
            Card(title: T("Foto di sfondo", "Background picture")) {
                PhotosPicker(selection: $photo, matching: .images) { Label(T("Scegli una foto", "Choose a photo"), systemImage: "photo") }
                if store.value.bgImage > 0 {
                    SliderRow(title: T("Velo sopra la foto", "Tint over the photo"), value: $store.value.bgDim, range: 0...0.9, step: 0.05)
                    Button(T("Togli la foto", "Remove the photo"), role: .destructive) { store.value.bgImage = 0 }
                }
            }
            Card(title: T("Animazioni", "Animations")) {
                Toggle(T("Tasti elastici", "Springy keys"), isOn: $store.value.pressAnimation)
                Pick(title: T("Cambio di lettere e pannelli", "Changing page"), value: $store.value.animPanel, options: [("WAVE", T("A onda", "Wave")), ("WAVE_SCALE", T("Onda elastica", "Growing wave")), ("CENTER", T("Dal centro", "From the centre")), ("SPLIT", T("A metà", "Split")), ("FOLD", T("Pieghevole", "Fold")), ("FADE", T("Dissolvenza", "Fade")), ("NONE", T("Nessuno", "None"))])
                SliderRow(title: T("Velocità", "Speed"), value: $store.value.panelAnimSpeed, range: 0.5...2, step: 0.1)
                Pick(title: T("All'apertura", "When opening"), value: $store.value.openAnimation, options: [("NONE", T("Nessuna", "None")), ("SPRING", T("Molla", "Spring")), ("DOMINO", "Domino"), ("RIPPLE", T("Onda", "Ripple")), ("CASCADE", T("Cascata", "Cascade"))])
            }
            Card(title: T("Condividi il tema", "Share the theme")) {
                Text(T("Crea un file con i tuoi colori, compatibile con l'app Android.", "Makes a file with your colours that the Android app can open too.")).font(.footnote).foregroundColor(.secondary)
                Button { file = ThemeExport.make(t) } label: { Label(T("Esporta tema", "Export theme"), systemImage: "square.and.arrow.up") }
            }
        }
        .onChange(of: photo) { item in Task { await setPhoto(item) } }
        .sheet(item: $file) { ShareSheet(url: $0.url) }
    }

    /// Options declared by the current theme ("Blue Enter", "Texture"…).
    @ViewBuilder private func options(_ t: Theme) -> some View {
        let id = store.value.skin
        if let list = PluginStore.shared.byId(id)?.skin?["options"] as? [JSONMap] {
            ForEach(Array(list.enumerated()), id: \.offset) { _, o in
                let key = o["id"] as? String ?? "", title = L10n.plugin(o["title"] as? String ?? key)
                if o["type"] as? String == "choice" {
                    let choices = (o["choices"] as? [JSONMap] ?? []).map { ($0["id"] as? String ?? "", L10n.plugin($0["title"] as? String ?? "")) }
                    Pick(title: title, value: option(id, key, o["default"] as? String ?? choices.first?.0 ?? ""), options: choices)
                } else {
                    let v = option(id, key, (o["default"] as? Bool ?? false) ? "true" : "false")
                    Toggle(title, isOn: Binding(get: { v.wrappedValue == "true" }, set: { v.wrappedValue = $0 ? "true" : "false" }))
                }
            }
        }
    }
    private func option(_ skin: String, _ key: String, _ d: String) -> Binding<String> {
        Binding(get: { store.value.skinOptions[skin]?[key] ?? d }, set: { store.value.skinOptions[skin, default: [:]][key] = $0 })
    }

    private func setPhoto(_ item: PhotosPickerItem?) async {
        guard let data = try? await item?.loadTransferable(type: Data.self), let img = UIImage(data: data) else { return }
        // the extension has little memory: a keyboard-sized copy is enough
        let k = min(1, 1100 / max(img.size.width, img.size.height)), size = CGSize(width: img.size.width * k, height: img.size.height * k)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
        guard let jpg = small.jpegData(compressionQuality: 0.85), (try? jpg.write(to: AppGroup.file("background.jpg"), options: .atomic)) != nil else { return }
        Relay.pushFiles()   // the picture must be there before the setting that shows it
        await MainActor.run { store.value.bgImage += 1 }
    }
}

enum ThemeExport {
    static func make(_ t: Theme) -> SharedFile? {
        let p = t.palette, s = t.settings, id = "user.theme-" + String(Int(Date().timeIntervalSince1970), radix: 36)
        let keys: JSONMap = ["*": ["radius": s.cornerRadius, "fontWeight": s.fontWeight] as JSONMap]
        let skin: JSONMap = ["keyboard": ["background": p.background.hex, "corner": t.corner] as JSONMap,
                             "colors": ["background": p.background.hex, "key": p.letter.hex, "keyText": p.onLetter.hex, "func": p.function.hex, "funcText": p.onFunction.hex, "accent": p.accent.hex, "accentText": p.onAccent.hex],
                             "keys": keys]
        let o: JSONMap = ["id": id, "name": T("Il mio tema", "My theme"), "version": "1.0", "icon": "🎨", "skin": skin]
        guard let d = try? JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys]) else { return nil }
        return SharedFile.write(d, "tema.json")
    }
}

struct SizeView: View {
    @EnvironmentObject var store: SettingsStore
    var body: some View {
        Page(title: T("Dimensioni e tasti", "Size and keys")) {
            PreviewCard()
            Card(title: T("Misure", "Sizes")) {
                SliderRow(title: T("Altezza dei tasti", "Key height"), value: $store.value.keyHeight, range: 38...72, unit: " pt")
                SliderRow(title: T("Spazio tra i tasti", "Gap between keys"), value: $store.value.keySpacing, range: 0...12, unit: " pt")
                SliderRow(title: T("Spazio tra le righe", "Gap between rows"), value: $store.value.rowSpacing, range: 0...16, unit: " pt")
                SliderRow(title: T("Margine ai lati", "Side margin"), value: $store.value.sidePadding, range: 0...24, unit: " pt")
                SliderRow(title: T("Margine in basso", "Bottom margin"), value: $store.value.bottomPadding, range: 0...40, unit: " pt")
                SliderRow(title: T("Altezza della barra", "Toolbar height"), value: $store.value.headerHeight, range: 40...60, unit: " pt")
                Toggle(T("Angoli su misura", "Custom corners"), isOn: $store.value.cornerUser)
                if store.value.cornerUser { SliderRow(title: T("Arrotondamento", "Corner radius"), value: $store.value.cornerRadius, range: 0...32, unit: " pt") }
            }
            Card(title: T("Una mano", "One hand")) {
                Pick(title: T("Posizione", "Position"), value: $store.value.oneHanded, options: [("OFF", T("Spenta", "Off")), ("LEFT", T("A sinistra", "Left")), ("RIGHT", T("A destra", "Right"))])
                SliderRow(title: T("Larghezza", "Width"), value: $store.value.oneHandedWidth, range: 0.6...0.95, step: 0.05)
                SliderRow(title: T("Larghezza normale", "Normal width"), value: $store.value.keyboardWidth, range: 0.6...1, step: 0.05)
                Toggle(T("Dividi in orizzontale", "Split in landscape"), isOn: $store.value.splitLandscape)
            }
            Card(title: T("Tasti", "Keys")) {
                Toggle(T("Riga dei numeri", "Number row"), isOn: $store.value.numberRow)
                Toggle(T("Tasto lingua", "Language key"), isOn: $store.value.showGlobe)
                Toggle(T("Tasto emoji", "Emoji key"), isOn: $store.value.showEmojiKey)
                TextField(T("Tasto a sinistra dello spazio (es. ,)", "Key left of space (e.g. ,)"), text: $store.value.spaceLeft).textInputAutocapitalization(.never)
                TextField(T("Tasto a destra dello spazio (es. .)", "Key right of space (e.g. .)"), text: $store.value.spaceRight).textInputAutocapitalization(.never)
            }
            Card(title: T("Al tocco", "Feedback")) {
                Toggle(T("Vibrazione", "Haptics"), isOn: $store.value.haptics)
                if store.value.haptics { Pick(title: T("Tipo", "Kind"), value: $store.value.hapticStyle, options: [("LIGHT", T("Leggera", "Light")), ("SOFT", T("Morbida", "Soft")), ("RIGID", T("Secca", "Crisp")), ("MEDIUM", T("Media", "Medium"))]) }
                Toggle(T("Suono", "Sound"), isOn: $store.value.sound)
                Toggle(T("Lettera ingrandita", "Letter preview"), isOn: $store.value.popupPreview)
            }
        }
    }
}

struct LanguagesView: View {
    @EnvironmentObject var store: SettingsStore
    @State private var search = ""
    var body: some View {
        let on = store.value.languages
        List {
            Section(T("Attive (trascina per ordinare)", "Active (drag to reorder)")) {
                ForEach(on.compactMap { LanguageStore.shared.byId($0) }) { l in
                    NavigationLink { RowsEditor(language: l) } label: { row(l) }
                }
                .onMove { from, to in store.value.languages.move(fromOffsets: from, toOffset: to) }
                .onDelete { i in
                    guard store.value.languages.count > i.count else { return }
                    store.edit { s in
                        s.languages.remove(atOffsets: i)
                        if !s.languages.contains(s.currentLanguage) { s.currentLanguage = s.languages[0] }
                    }
                }
            }
            Section(T("Aggiungi", "Add")) {
                ForEach(LanguageStore.shared.all.filter { l in !on.contains(l.id) && (search.isEmpty || l.name.localizedCaseInsensitiveContains(search) || l.space.localizedCaseInsensitiveContains(search) || l.id == search.lowercased()) }) { l in
                    Button { store.edit { $0.languages.append(l.id) } } label: { HStack { row(l); Spacer(); Image(systemName: "plus.circle.fill") } }.foregroundColor(.primary)
                }
            }
        }
        .searchable(text: $search)
        .navigationTitle(T("Lingue", "Languages"))
        .toolbar { EditButton() }
    }
    private func row(_ l: Language) -> some View {
        VStack(alignment: .leading) {
            Text(l.name)
            Text(l.space + (l.dict == nil || !AppGroup.assetExists("dict/\(l.dict!).txt") ? T(" · senza dizionario", " · no dictionary") : "")).font(.caption).foregroundColor(.secondary)
        }
    }
}

struct RowsEditor: View {
    @EnvironmentObject var store: SettingsStore
    let language: Language
    @State private var rows: [String] = []
    private let presets: [(String, [String])] = [("QWERTY", ["qwertyuiop", "asdfghjkl", "zxcvbnm"]), ("QWERTZ", ["qwertzuiop", "asdfghjkl", "yxcvbnm"]), ("AZERTY", ["azertyuiop", "qsdfghjklm", "wxcvbn"]),
                                                 ("Colemak", ["qwfpgjluy", "arstdhneio", "zxcvbkm"]), ("Dvorak", ["pyfgcrl", "aoeuidhtns", "qjkxbmwvz"])]
    var body: some View {
        Form {
            Section(footer: Text(T("Una riga per ogni fila. Con gli spazi puoi mettere più lettere su un tasto: «sh ch q».", "One line per row. Use spaces for keys with several letters: “sh ch q”."))) {
                ForEach(rows.indices, id: \.self) { i in TextField("", text: Binding(get: { rows.indices.contains(i) ? rows[i] : "" }, set: { if rows.indices.contains(i) { rows[i] = $0 } })).textInputAutocapitalization(.never).autocorrectionDisabled().font(.system(.body, design: .monospaced)) }
            }
            Section { ForEach(presets, id: \.0) { p in Button(p.0) { rows = p.1; save() } } }
            Section {
                Button(T("Salva", "Save")) { save() }
                Button(T("Ripristina", "Reset"), role: .destructive) { store.edit { $0.customRows[language.id] = nil }; fill(language.rows) }
            }
        }
        .navigationTitle(language.name)
        .onAppear { fill(store.value.customRows[language.id] ?? language.rows) }
    }
    private func fill(_ r: [[String]]) { rows = r.map { $0.contains { $0.count > 1 } ? $0.joined(separator: " ") : $0.joined() } }
    private func save() {
        let r = rows.map { $0.contains(" ") ? $0.split(separator: " ").map(String.init) : $0.map { String($0) } }.filter { !$0.isEmpty }
        if !r.isEmpty, r.allSatisfy({ $0.count <= 14 }) { store.edit { $0.customRows[language.id] = r } }
    }
}

struct TypingView: View {
    @EnvironmentObject var store: SettingsStore
    var body: some View {
        Page(title: T("Scrittura", "Typing")) {
            Card(title: T("Suggerimenti e correzione", "Suggestions and correction")) {
                Toggle(T("Suggerimenti", "Suggestions"), isOn: $store.value.suggestions)
                Toggle(T("Emoji nei suggerimenti", "Emoji in suggestions"), isOn: $store.value.emojiSuggestions)
                Toggle(T("Correzione automatica", "Autocorrect"), isOn: $store.value.autoCorrect)
                if store.value.autoCorrect { Pick(title: T("Quanto corregge", "Strength"), value: $store.value.correctionStrength, options: [("SAFE", T("Prudente", "Careful")), ("NORMAL", T("Normale", "Normal"))]) }
                Toggle(T("Impara le mie parole", "Learn my words"), isOn: $store.value.learnWords)
                Button(T("Cancella le parole imparate", "Erase learned words"), role: .destructive) { try? FileManager.default.removeItem(at: AppGroup.file("learned.json")); Relay.put("learned.reset", Data()) }
            }
            Card(title: T("Gesti", "Gestures")) {
                Toggle(T("Scrivi scorrendo il dito", "Glide typing"), isOn: $store.value.glide)
                Toggle(T("Scia del dito", "Finger trail"), isOn: $store.value.glideTrail)
                Toggle(T("Scorri in su per il simbolo", "Flick up for the symbol"), isOn: $store.value.swipeUpSymbols)
                Toggle(T("Scorri ⌫ a sinistra per eliminare parole", "Swipe ⌫ left to delete words"), isOn: $store.value.backspaceSwipe)
                Pick(title: T("Scorri sullo spazio", "Swipe on space"), value: $store.value.spaceSwipe, options: [("CURSOR", T("Muove il cursore", "Moves the cursor")), ("LANGUAGE", T("Cambia lingua", "Changes language")), ("OFF", T("Niente", "Nothing"))])
                SliderRow(title: T("Pressione lunga", "Long press"), value: $store.value.longPressMs, range: 180...700, step: 20, unit: " ms")
            }
            Card(title: T("Mentre scrivi", "While typing")) {
                Toggle(T("Maiuscola a inizio frase", "Capitalise sentences"), isOn: $store.value.autoCapitalize)
                Toggle(T("Doppio spazio = punto", "Double space = full stop"), isOn: $store.value.doubleSpacePeriod)
                Toggle(T("Spazio dopo la punteggiatura", "Space after punctuation"), isOn: $store.value.autoSpacePunctuation)
                Toggle(T("Chiudi le parentesi da sola", "Close brackets automatically"), isOn: $store.value.autoPair)
                Toggle(T("Calcola «12*3=»", "Work out “12*3=”"), isOn: $store.value.calculator)
                Toggle(T("Torna alle lettere dopo un simbolo", "Back to letters after a symbol"), isOn: $store.value.symbolsReturn)
                Toggle(T("Incognito: non salvare parole e appunti", "Incognito: do not save words or clips"), isOn: $store.value.incognito)
            }
        }
    }
}

/// Text field that keeps its value in the Keychain.
struct SecretField: View {
    let title, name: String
    @State private var value = ""
    var body: some View {
        SecureField(title, text: $value).textContentType(.password).autocorrectionDisabled().textInputAutocapitalization(.never)
            .onAppear { value = Secrets.get(name) }
            .onChange(of: value) { v in Secrets.set(name, v.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }
}

struct PanelsView: View {
    @EnvironmentObject var store: SettingsStore
    private let names: [String: String] = ["plugins": T("Plugin", "Plugins"), "translate": T("Traduttore", "Translator"), "ai_fix": T("Scrivi con l'IA", "AI writing"), "gif": "GIF", "clipboard": T("Appunti", "Clipboard"),
                                           "undo": T("Annulla", "Undo"), "redo": T("Ripeti", "Redo"), "emoji": "Emoji", "one_handed": T("Una mano", "One hand"), "incognito": T("Incognito", "Incognito"), "settings": T("Impostazioni", "Settings"), "hide": T("Chiudi tastiera", "Hide keyboard")]
    var body: some View {
        Page(title: T("Barra e pannelli", "Toolbar and panels")) {
            Card(title: T("Barra in alto", "Top bar")) {
                Toggle(T("Mostra la barra", "Show the bar"), isOn: $store.value.showHeader)
                Toggle(T("Pulsante microfono", "Microphone button"), isOn: $store.value.showMic)
                Divider()
                let order = KBSettings.allTools.sorted { (store.value.toolbar.firstIndex(of: $0) ?? 99) < (store.value.toolbar.firstIndex(of: $1) ?? 99) }
                ForEach(order, id: \.self) { id in
                    HStack {
                        Toggle(names[id] ?? id, isOn: Binding(get: { !store.value.toolbarHidden.contains(id) }, set: { on in store.edit { $0.toolbarHidden.removeAll { $0 == id }; if !on { $0.toolbarHidden.append(id) } } }))
                        Button { move(order, id) } label: { Image(systemName: "arrow.up") }.disabled(order.first == id).accessibilityLabel(T("Sposta su", "Move up"))
                    }
                }
            }
            Card(title: "GIF") {
                Text(T("Con una chiave gratuita cerchi tra tutte le GIF: si crea su partner.klipy.com o developers.giphy.com.", "A free key lets you search every GIF: get one at partner.klipy.com or developers.giphy.com.")).font(.footnote).foregroundColor(.secondary)
                SecretField(title: T("Chiave KLIPY", "KLIPY key"), name: "klipy")
                SecretField(title: T("Chiave GIPHY", "GIPHY key"), name: "giphy")
            }
            Card(title: T("Appunti", "Clipboard")) {
                Toggle(T("Cronologia", "History"), isOn: $store.value.clipboardHistory)
                Toggle(T("Proponi l'ultimo testo copiato", "Offer the last copied text"), isOn: $store.value.clipboardOffer)
                SliderRow(title: T("Quanti testi tenere", "How many to keep"), value: Binding(get: { Double(store.value.clipboardSize) }, set: { store.value.clipboardSize = Int($0) }), range: 10...200, step: 10)
                Text(T("Se iOS chiede ogni volta il permesso: Impostazioni → Expressive → Incolla da altre app → Consenti.", "If iOS asks every time: Settings → Expressive → Paste from Other Apps → Allow.")).font(.footnote).foregroundColor(.secondary)
            }
            Card(title: "Emoji") {
                Pick(title: T("Stile", "Style"), value: $store.value.emojiStyle, options: [("SYSTEM", "Apple"), ("twemoji", "Twemoji"), ("noto", "Noto (Google)"), ("blob", "Blob"), ("openmoji", "OpenMoji")])
                Text(T("Lo stile cambia solo nella tastiera: nei messaggi si vedono le emoji di Apple.", "The style only changes inside the keyboard: messages show Apple's emoji.")).font(.footnote).foregroundColor(.secondary)
                SliderRow(title: T("Grandezza", "Size"), value: $store.value.emojiSize, range: 24...46, unit: " pt")
            }
        }
    }
    private func move(_ order: [String], _ id: String) {
        guard let i = order.firstIndex(of: id), i > 0 else { return }
        var o = order
        o.swapAt(i, i - 1)
        store.value.toolbar = o
    }
}

struct AIView: View {
    @EnvironmentObject var store: SettingsStore
    @State private var result: [String: String] = [:]
    @State private var edited: CustomAI?
    private var services: [(String, String)] {
        var out = [("AUTO", T("Automatico", "Automatic"))]
        if OnDevice.available { out.append(("APPLE", T("Sul telefono (Apple)", "On this phone (Apple)"))) }
        for p in AIProvider.all { out.append((p.id, p.title)) }
        for c in store.value.customAI { out.append(("CUSTOM:" + c.id, c.name.isEmpty ? c.url : c.name)) }
        out.append(("LANGUAGETOOL", T("Solo LanguageTool", "LanguageTool only")))
        return out
    }
    private func model(_ p: AIProvider) -> String {
        let own = store.value.aiModels[p.id] ?? ""
        return own.isEmpty ? p.model : own
    }
    private let links = ["GEMINI": "aistudio.google.com/apikey", "CLAUDE": "console.anthropic.com", "OPENAI": "platform.openai.com/api-keys", "GROQ": "console.groq.com/keys", "OPENROUTER": "openrouter.ai/keys"]

    var body: some View {
        Page(title: T("Intelligenza artificiale", "Artificial intelligence")) {
            Card {
                Text(T("«Correggi» funziona subito e gratis con LanguageTool. Riscrittura, risposte, istruzioni e pulizia della dettatura usano il servizio che scegli qui, con la tua chiave.", "“Fix” works right away for free with LanguageTool. Rewriting, replies, instructions and dictation clean-up use the service you choose here, with your own key.")).font(.subheadline)
                Pick(title: T("Usa per primo", "Use first"), value: $store.value.aiProvider, options: services)
            }
            ForEach(AIProvider.all) { p in
                Card(title: p.title) {
                    SecretField(title: T("Chiave API", "API key"), name: "ai." + p.id)
                    TextField(p.model, text: Binding(get: { store.value.aiModels[p.id] ?? "" }, set: { store.value.aiModels[p.id] = $0 })).autocorrectionDisabled().textInputAutocapitalization(.never)
                    if let l = links[p.id], let u = URL(string: "https://" + l) { Link(T("Ottieni una chiave", "Get a key") + " · " + l, destination: u).font(.footnote) }
                    test(p.id) { try await AI.test(kind: p.kind, base: p.base, key: Secrets.get("ai." + p.id), model: model(p)) }
                }
            }
            Card(title: T("Altri servizi (Ollama, DeepSeek, Mistral…)", "Other services (Ollama, DeepSeek, Mistral…)")) {
                ForEach(store.value.customAI) { c in Button { edited = c } label: { HStack { Text(c.name.isEmpty ? c.url : c.name); Spacer(); Image(systemName: "pencil") } } }
                Button { edited = CustomAI() } label: { Label(T("Aggiungi", "Add"), systemImage: "plus") }
            }
        }
        .sheet(item: $edited) { CustomAIEditor(item: $0).environmentObject(store) }
    }
    private func test(_ id: String, _ run: @escaping () async throws -> String) -> some View {
        HStack {
            Button(T("Prova", "Test")) {
                result[id] = "…"
                Task { @MainActor in do { result[id] = "✓ " + (try await run()) } catch { result[id] = "✕ " + error.localizedDescription } }
            }.buttonStyle(.bordered)
            Text(result[id] ?? "").font(.footnote).foregroundColor(.secondary)
        }
    }
}

struct CustomAIEditor: View {
    @EnvironmentObject var store: SettingsStore
    @Environment(\.dismiss) var dismiss
    @State var item: CustomAI
    private let presets: [(String, String, String)] = [("DeepSeek", "https://api.deepseek.com/v1", "deepseek-chat"), ("Mistral", "https://api.mistral.ai/v1", "mistral-small-latest"), ("xAI Grok", "https://api.x.ai/v1", ""),
        ("Cerebras", "https://api.cerebras.ai/v1", ""), ("Together", "https://api.together.xyz/v1", ""), ("Ollama", "http://192.168.1.2:11434/v1", ""), ("LM Studio", "http://192.168.1.2:1234/v1", "")]
    var body: some View {
        NavigationStack {
            Form {
                Section(T("Modelli pronti", "Presets")) { ScrollView(.horizontal, showsIndicators: false) { HStack { ForEach(presets, id: \.0) { p in Button(p.0) { item.name = p.0; item.url = p.1; item.model = p.2 }.buttonStyle(.bordered) } } } }
                Section {
                    TextField(T("Nome", "Name"), text: $item.name)
                    TextField(T("Indirizzo", "Address"), text: $item.url).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField(T("Modello", "Model"), text: $item.model).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecretField(title: T("Chiave (facoltativa)", "Key (optional)"), name: "ai.custom." + item.id)
                    Toggle(T("Formato Anthropic", "Anthropic format"), isOn: $item.anthropic)
                }
                Section { Button(T("Elimina", "Delete"), role: .destructive) { store.edit { $0.customAI.removeAll { $0.id == item.id } }; Secrets.set("ai.custom." + item.id, ""); dismiss() } }
            }
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(T("Salva", "Save")) {
                store.edit { s in if let i = s.customAI.firstIndex(where: { $0.id == item.id }) { s.customAI[i] = item } else { s.customAI.append(item) } }
                dismiss()
            }.disabled(item.url.isEmpty) } }
        }
    }
}

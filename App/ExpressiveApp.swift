import SwiftUI

@main
struct ExpressiveApp: App {
    @StateObject private var store = SettingsStore.shared
    @State private var voice: VoiceRequest?
    var body: some Scene {
        WindowGroup {
            HomeView()
                .environmentObject(store)
                .onOpenURL { url in
                    if url.host == "voice" {
                        let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
                        voice = VoiceRequest(language: q?.first { $0.name == "lang" }?.value ?? "it-IT")
                    } else if url.isFileURL { FileImport.open(url) }
                }
                .fullScreenCover(item: $voice) { VoiceView(request: $0).environmentObject(store) }
        }
    }
}

struct VoiceRequest: Identifiable { let id = UUID(); let language: String }

/// Colours of the app follow the chosen accent and light/dark mode, like the keyboard.
struct AppPalette {
    let scheme: Scheme
    init(_ s: KBSettings, _ c: ColorScheme) {
        scheme = Scheme.make(seed: RGBA(hex: s.seed) ?? RGBA(0xFF6750A4), dark: c == .dark)
    }
}

struct Card<Content: View>: View {
    @EnvironmentObject var store: SettingsStore
    @Environment(\.colorScheme) var mode
    var title: String?
    @ViewBuilder let content: () -> Content
    var body: some View {
        let p = AppPalette(store.value, mode).scheme
        VStack(alignment: .leading, spacing: 14) {
            if let t = title { Text(t).font(.system(.headline, design: .rounded).weight(.bold)).foregroundColor(p.primary.color) }
            content()
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 26, style: .continuous).fill(p.surfaceContainer.color))
    }
}

struct Page<Content: View>: View {
    @EnvironmentObject var store: SettingsStore
    @Environment(\.colorScheme) var mode
    let title: String
    @ViewBuilder let content: () -> Content
    var body: some View {
        let p = AppPalette(store.value, mode).scheme
        ScrollView { VStack(spacing: 14) { content() }.padding(16) }
            .background(p.background.color.ignoresSafeArea())
            .tint(p.primary.color)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
    }
}

struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step = 1.0
    var unit = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack { Text(title); Spacer(); Text((step < 1 ? String(format: "%.2g", value) : String(Int(value))) + unit).foregroundColor(.secondary).monospacedDigit() }
            Slider(value: $value, in: range, step: step).accessibilityLabel(title)
        }
    }
}

struct Pick: View {
    let title: String
    @Binding var value: String
    let options: [(String, String)]
    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Picker(title, selection: $value) { ForEach(options, id: \.0) { Text($0.1).tag($0.0) } }.pickerStyle(.menu).labelsHidden()
        }
    }
}

/// The real key area, drawn by the same code as the keyboard.
struct KeyboardPreview: UIViewRepresentable {
    let settings: KBSettings
    let dark: Bool
    var compact = false

    final class Holder: UIView {
        let back = BackdropView(), canvas = KeyboardCanvas()
        var rows: [KeyRow] = []
        var theme: Theme?
        override init(frame: CGRect) {
            super.init(frame: frame)
            clipsToBounds = true
            canvas.interactive = false
            isUserInteractionEnabled = false
            addSubview(back)
            addSubview(canvas)
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
        override func layoutSubviews() {
            super.layoutSubviews()
            guard let t = theme else { return }
            back.frame = bounds
            back.apply(t)
            canvas.frame = bounds.insetBy(dx: 0, dy: 8)
            canvas.show(rows, theme: t, shift: .off, returnGlyph: .enter)
        }
    }
    func makeUIView(context: Context) -> Holder { Holder() }
    func updateUIView(_ v: Holder, context: Context) {
        var s = settings
        s.oneHanded = "OFF"
        s.keyboardWidth = 1
        s.themeMode = s.themeMode == "SYSTEM" ? (dark ? "DARK" : "LIGHT") : s.themeMode
        if compact { s.showHints = false; s.keySpacing = 3; s.rowSpacing = 4; s.numberRow = false; s.labelScale = 0.62; s.showGlobe = false; s.cornerRadius = min(s.cornerRadius, 10) }
        let lang = LanguageStore.shared.enabled(s).first { $0.id == s.currentLanguage } ?? LanguageStore.shared.enabled(s)[0]
        v.rows = LayoutBuilder.rows(lang, page: 0, settings: s)
        v.theme = Theme.make(s, systemDark: dark)
        v.setNeedsLayout()
    }
}

enum Status {
    static var enabled: Bool {
        guard let id = Bundle.main.bundleIdentifier, let list = UserDefaults.standard.object(forKey: "AppleKeyboards") as? [String] else { return false }
        return list.contains { $0.hasPrefix(id) }
    }
    static var fullAccess: Bool { Relay.hello?.value.full ?? false }
}

struct HomeView: View {
    @EnvironmentObject var store: SettingsStore
    @Environment(\.colorScheme) var mode
    @Environment(\.scenePhase) var phase
    @State private var enabled = Status.enabled
    @State private var full = Status.fullAccess
    @State private var sample = ""

    var body: some View {
        let p = AppPalette(store.value, mode).scheme
        NavigationStack {
            Page(title: "Expressive Keyboard") {
                if !enabled || !full { setup(p) }
                Card(title: T("Prova qui", "Try it here")) {
                    TextField(T("Scrivi qualcosa…", "Type something…"), text: $sample, axis: .vertical).lineLimit(1...5).padding(12)
                        .background(RoundedRectangle(cornerRadius: 14).fill(p.surfaceContainerHighest.color))
                }
                Card(title: T("Stile", "Design")) { designs(p) }
                VStack(spacing: 4) {
                    link("paintpalette.fill", T("Colori, forme e sfondo", "Colours, shapes and background"), "COOKIE_9", p) { LookView() }
                    link("textformat.size", T("Dimensioni e tasti", "Size and keys"), "SQUARE", p) { SizeView() }
                    link("globe", T("Lingue e layout", "Languages and layouts"), "CLOVER_4", p) { LanguagesView() }
                    link("character.cursor.ibeam", T("Scrittura", "Typing"), "GEM", p) { TypingView() }
                    link("menubar.rectangle", T("Barra e pannelli", "Toolbar and panels"), "COOKIE_6", p) { PanelsView() }
                    link("wand.and.stars", T("Intelligenza artificiale", "Artificial intelligence"), "SOFT_BURST", p) { AIView() }
                    link("puzzlepiece.extension.fill", T("Plugin e temi", "Plugins and themes"), "PUFFY", p) { PluginsView() }
                    link("externaldrive.fill", T("Backup", "Backup"), "PENTAGON", p) { BackupView() }
                    link("info.circle.fill", T("Informazioni e licenze", "About and licences"), "COOKIE_12", p) { AboutView() }
                }
                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            }
        }
        .tint(p.primary.color)
        .onChange(of: phase) { now in enabled = Status.enabled; full = Status.fullAccess; store.reload(); if now == .active { Relay.pushFiles() } }
    }

    private func setup(_ p: Scheme) -> some View {
        Card(title: T("Attiva la tastiera", "Turn the keyboard on")) {
            step(1, enabled, T("Impostazioni → Generali → Tastiera → Tastiere → Aggiungi nuova tastiera → Expressive", "Settings → General → Keyboard → Keyboards → Add New Keyboard → Expressive"), p)
            step(2, full, T("Tocca Expressive e attiva «Consenti accesso completo»: serve per GIF, traduttore, IA, appunti e vibrazione", "Tap Expressive and turn on “Allow Full Access”: GIFs, translator, AI, clipboard and haptics need it"), p)
            step(3, false, T("In un campo di testo tieni premuto 🌐 e scegli Expressive", "In a text field hold 🌐 and choose Expressive"), p)
            Button { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } } label: { Text(T("Apri Impostazioni", "Open Settings")).bold().frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).controlSize(.large)
        }
    }
    private func step(_ n: Int, _ done: Bool, _ text: String, _ p: Scheme) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack { ExpressiveShape(id: "COOKIE_9").fill((done ? p.primary : p.primaryContainer).color); if done { Image(systemName: "checkmark").foregroundColor(p.onPrimary.color) } else { Text("\(n)").bold().foregroundColor(p.onPrimaryContainer.color) } }.frame(width: 32, height: 32)
            Text(text).font(.subheadline).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func designs(_ p: Scheme) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(DesignStyle.all) { d in
                    let on = store.value.skin == d.skin
                    Button { store.edit { d.apply(to: &$0) } } label: {
                        VStack(alignment: .leading, spacing: 0) {
                            KeyboardPreview(settings: sampleSettings(d), dark: mode == .dark, compact: true).frame(width: 190, height: 116)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(d.title).font(.subheadline.bold()).lineLimit(1)
                                Text(d.subtitle).font(.caption).foregroundColor(.secondary).lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
                            }.padding(10)
                        }
                        .frame(width: 190).background((on ? p.primaryContainer : p.surfaceContainerHigh).color)
                        .clipShape(RoundedRectangle(cornerRadius: on ? 24 : 18, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: on ? 24 : 18, style: .continuous).strokeBorder((on ? p.primary : p.outlineVariant).color, lineWidth: on ? 2.5 : 1))
                    }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }
    private func sampleSettings(_ d: DesignStyle) -> KBSettings { var s = store.value; d.apply(to: &s); s.bgImage = 0; return s }

    private func link<V: View>(_ icon: String, _ title: String, _ shape: String, _ p: Scheme, @ViewBuilder _ to: @escaping () -> V) -> some View {
        NavigationLink(destination: to) {
            HStack(spacing: 14) {
                ZStack { ExpressiveShape(id: shape).fill(p.primaryContainer.color); Image(systemName: icon).font(.system(size: 17, weight: .semibold)).foregroundColor(p.onPrimaryContainer.color) }.frame(width: 44, height: 44)
                Text(title).font(.system(.body, design: .rounded).weight(.semibold)).foregroundColor(p.onSurface.color).multilineTextAlignment(.leading)
                Spacer()
                Image(systemName: "chevron.right").foregroundColor(.secondary)
            }
            .padding(12).background(p.surfaceContainer.color)
        }
    }
}

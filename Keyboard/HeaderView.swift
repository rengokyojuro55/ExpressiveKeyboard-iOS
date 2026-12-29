import SwiftUI

/// Round theme button at the ends of the header: the cookie of the Expressive design, or the theme's own style.
struct CookieButton<Icon: View>: View {
    let theme: Theme
    let size: CGFloat
    let action: () -> Void
    @ViewBuilder let icon: () -> Icon
    var body: some View { Button(action: action) { icon() }.buttonStyle(CookieStyle(theme: theme, size: size)) }
}

struct CookieStyle: ButtonStyle {
    let theme: Theme
    let size: CGFloat
    func makeBody(configuration c: Configuration) -> some View { CookieFace(theme: theme, size: size, down: c.isPressed) { c.label } }
}

/// Shrinks and turns under the finger; a quick tap is held long enough to be seen.
struct CookieFace<Icon: View>: View {
    let theme: Theme
    let size: CGFloat
    var down = false
    @ViewBuilder let icon: () -> Icon
    @State private var held = false
    var body: some View {
        ZStack {
            if let st = theme.skin?.buttons { PlateView(style: st, base: theme.palette.function, dark: theme.dark, radius: size / 2) }
            else {
                ExpressiveShape(id: theme.accentShape).fill(theme.palette.accent.color)
                    .rotationEffect(.degrees(held ? 25 : 0)).animation(Motion.spring(300, 0.6), value: held)
            }
            icon()
        }
        .frame(width: size, height: size)
        .foregroundColor((theme.skin?.buttons.map { $0.text ?? theme.palette.onFunction } ?? theme.palette.onAccent).color)
        .contentShape(Rectangle())
        .scaleEffect(held ? 0.86 : 1).animation(Motion.spring(600, 0.45), value: held)
        .onChange(of: down) { d in
            if d { held = true } else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.09 * Motion.slow) { held = false } }
        }
    }
}

struct SpringPress: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View {
        c.label.scaleEffect(c.isPressed ? 0.88 : 1).animation(.spring(response: 0.25, dampingFraction: 0.55), value: c.isPressed)
    }
}

/// A theme style used as a SwiftUI background.
struct PlateView: UIViewRepresentable {
    let style: KeyStyle
    let base: RGBA
    let dark: Bool
    var radius: CGFloat = 12

    final class Holder: UIView {
        let plate = KeyPlate()
        var look = KeyPlate.Look()
        override init(frame: CGRect) { super.init(frame: frame); isUserInteractionEnabled = false; addSubview(plate) }
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
        override func layoutSubviews() { super.layoutSubviews(); plate.place(bounds, look, false) }
    }
    func makeUIView(context: Context) -> Holder { Holder() }
    func updateUIView(_ v: Holder, context: Context) {
        v.look = KeyPlate.Look(bg: base, pressedBg: base, rest: radius, down: radius, style: style, dark: dark)
        v.setNeedsLayout()
    }
}

extension View {
    /// Chips and pills: theme style when there is one, plain colour otherwise.
    @ViewBuilder func plate(_ t: Theme, _ st: KeyStyle?, _ base: RGBA, radius: CGFloat) -> some View {
        if let s = st { background(PlateView(style: s, base: s.material == "none" ? .clear : base, dark: t.dark, radius: radius)) }
        else { background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(base.color)) }
    }
}

struct HeaderView: View {
    @ObservedObject var model: KeyboardModel
    private var t: Theme { model.theme }
    private var s: KBSettings { t.settings }

    var body: some View {
        VStack(spacing: 0) {
            ZStack { box.id(boxKind).transition(.boxIn(s)) }.animation(.default, value: boxKind)
            if s.showHeader { bar.frame(maxHeight: .infinity) } else { Spacer(minLength: 0) }
        }
        .padding(.horizontal, CGFloat(s.sidePadding) + 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }

    private var boxKind: String { model.target != .field ? "\(model.target)" : model.panel == .ai ? "ai" : "" }

    @ViewBuilder private var box: some View {
        switch model.target {
        case .translator: TranslatorBar(model: model).frame(height: 104)
        case .aiPrompt: PromptBar(model: model, title: T("Cosa deve fare l'IA?", "What should the AI do?"), icon: "wand.and.stars") { model.runAI(.custom, instruction: model.buffer) }.frame(height: 54)
        case .gifSearch: PromptBar(model: model, title: T("Cerca una GIF", "Search GIFs"), icon: "magnifyingglass") { model.target = .field; model.panel = .gif }.frame(height: 54)
        case .script: PromptBar(model: model, title: model.scriptPrompt?.hint.isEmpty == false ? model.scriptPrompt!.hint : model.scriptPrompt?.title ?? "", icon: "checkmark") {
            let p = model.scriptPrompt, text = model.buffer
            model.closeBox()
            p?.done(text)
        }.frame(height: 54)
        case .emojiSearch: EmojiSearchBar(model: model).frame(height: 100)
        case .field: if model.panel == .ai { AIBar(model: model).frame(height: 60) }
        }
    }

    private var showTools: Bool { model.toolbarOpen || (model.panel != .keyboard && model.panel != .ai && model.panel != .translate) || (model.fieldEmpty && model.target == .field && model.panel == .keyboard) || !s.suggestions }

    private var bar: some View {
        let size = max(32, CGFloat(s.headerHeight) - 6)
        return HStack(spacing: 5) {
            CookieButton(theme: t, size: size, action: leftTap) {
                if model.panel != .keyboard || model.target != .field { Image(systemName: "arrow.left").font(.system(size: 18, weight: .bold)) }
                else { GridGlyph().frame(width: 21, height: 21) }
            }
            .accessibilityLabel(model.panel == .keyboard ? T("Funzioni", "Tools") : T("Indietro", "Back"))
            ZStack { middle.id(mode).transition(.headerSwap(s)) }.animation(.default, value: mode).frame(maxWidth: .infinity)
            if s.showMic { mic(size) }
        }
    }

    /// The app records and transcribes: a keyboard cannot use the microphone on iOS.
    @ViewBuilder private func mic(_ size: CGFloat) -> some View {
        if let url = URL(string: "expressivekb://voice?lang=\(model.language.locale)") {
            Link(destination: url) { Image(systemName: "mic.fill").font(.system(size: 18, weight: .bold)) }
                .buttonStyle(CookieStyle(theme: t, size: size))
                .accessibilityLabel(T("Dettatura", "Voice typing"))
        }
    }

    private func leftTap() {
        model.canvasTick()
        if model.panel != .keyboard || model.target != .field { model.closeBox() } else { model.toolbarOpen.toggle() }
    }

    /// What the middle of the header shows; the same order as `middle`.
    private var mode: String {
        if model.status != nil { return "status" }
        if model.busyTask != nil { return "busy" }
        if !model.candidates.isEmpty { return "candidates" }
        if model.offer != nil, model.target == .field, model.panel == .keyboard, !model.toolbarOpen { return "offer" }
        return showTools && model.target == .field ? "tools" : "suggestions"
    }

    @ViewBuilder private var middle: some View {
        if let st = model.status { line(st) }
        else if model.busyTask != nil {
            HStack(spacing: 8) { ProgressView().tint(t.palette.accent.color); Text(T("L'IA sta scrivendo…", "The AI is writing…")).font(t.swiftFont(14, 600)) }
                .foregroundColor(t.palette.onLetter.color)
        }
        else if !model.candidates.isEmpty { CandidateStrip(model: model) }
        else if let clip = model.offer, model.target == .field, model.panel == .keyboard, !model.toolbarOpen { ClipOffer(model: model, text: clip) }
        else if showTools && !(model.target != .field) { ToolbarPill(model: model) }
        else { SuggestionStrip(model: model) }
    }

    private func line(_ text: String) -> some View {
        Text(text).font(t.swiftFont(13, 600)).foregroundColor(t.palette.onLetter.color).lineLimit(2).minimumScaleFactor(0.7)
            .multilineTextAlignment(.center).padding(.horizontal, 10).frame(maxWidth: .infinity).frame(height: 40).plate(t, nil, t.palette.panel, radius: 20)
    }
}

/// Two squares and two circles: the menu mark of the original app.
struct GridGlyph: View {
    var body: some View {
        GeometryReader { g in
            let u = g.size.width / 24
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 2.4 * u).frame(width: 8 * u, height: 8 * u).offset(x: 3 * u, y: 3 * u)
                Circle().frame(width: 8 * u, height: 8 * u).offset(x: 13 * u, y: 3 * u)
                Circle().frame(width: 8 * u, height: 8 * u).offset(x: 3 * u, y: 13 * u)
                RoundedRectangle(cornerRadius: 2.4 * u).frame(width: 8 * u, height: 8 * u).offset(x: 13 * u, y: 13 * u)
            }
        }
    }
}

struct SuggestionStrip: View {
    @ObservedObject var model: KeyboardModel
    @State private var down = -1
    var body: some View {
        let t = model.theme, chips = t.skin?.chips, plain = chips?.material == "none"
        HStack(spacing: plain ? 0 : 6) {
            ForEach(Array(model.suggestions.prefix(3).enumerated()), id: \.offset) { i, x in
                if plain, i > 0 { Rectangle().fill(t.palette.onLetter.alpha(0.18).color).frame(width: 1, height: 18) }
                Text(x.kind == .result ? "= " + x.text : x.text)
                    .font(t.swiftFont(x.kind == .emoji ? 21 : 15, x.primary ? 800 : 600))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .foregroundColor(color(t, chips, x.primary))
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity)
                    .frame(height: 40)
                    .plate(t, chips, x.primary ? t.palette.accentSoft : t.palette.function, radius: down == i ? 10 : 20)
                    .animation(Motion.spring(800, 0.6), value: down)
                    .contentShape(Rectangle())
                    .onTapGesture { model.choose(x) }
                    .onLongPressGesture(perform: { if x.kind == .word { model.forget(x.text) } }, onPressingChanged: { down = $0 ? i : -1 })
                    .accessibilityAddTraits(.isButton)
            }
        }
    }
    private func color(_ t: Theme, _ c: KeyStyle?, _ primary: Bool) -> Color {
        if let c = c { return ((primary ? c.pressedText ?? c.text : c.text) ?? t.palette.onLetter).color }
        return (primary ? t.palette.onAccentSoft : t.palette.onFunction).color
    }
}

struct CandidateStrip: View {
    @ObservedObject var model: KeyboardModel
    var body: some View {
        let t = model.theme
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(model.candidates.enumerated()), id: \.offset) { i, c in
                    Button { model.pick(i) } label: {
                        Text(c.text).font(.system(size: 19, weight: i == 0 ? .bold : .medium)).foregroundColor((i == 0 ? t.palette.onAccentSoft : t.palette.onFunction).color)
                            .padding(.horizontal, 12).frame(height: 40).plate(t, t.skin?.chips, i == 0 ? t.palette.accentSoft : t.palette.function, radius: 20)
                    }.buttonStyle(SpringPress())
                }
            }
        }
    }
}

struct ClipOffer: View {
    @ObservedObject var model: KeyboardModel
    let text: String
    var body: some View {
        let t = model.theme
        HStack(spacing: 8) {
            Image(systemName: "doc.on.clipboard")
            Text(text.replacingOccurrences(of: "\n", with: " ")).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            Button { model.offer = nil } label: { Image(systemName: "xmark").padding(8) }.accessibilityLabel(T("Chiudi", "Close"))
        }
        .font(t.swiftFont(14, 600)).foregroundColor(t.palette.onAccentSoft.color).padding(.leading, 14).frame(height: 40)
        .plate(t, nil, t.palette.accentSoft, radius: 20)
        .onTapGesture { model.paste(text) }
    }
}

struct ToolbarPill: View {
    @ObservedObject var model: KeyboardModel
    @ObservedObject var scripts: ScriptHost
    init(model: KeyboardModel) { self.model = model; scripts = model.scripts }

    private struct Tool: Identifiable { let id, title, icon: String }

    private static let base: [String: (String, String)] = [
        "plugins": (T("Plugin", "Plugins"), "puzzlepiece.extension.fill"), "translate": (T("Traduttore", "Translator"), "character.bubble.fill"),
        "ai_fix": (T("Scrivi con l'IA", "AI writing"), "wand.and.stars"), "gif": ("GIF", "gif"), "clipboard": (T("Appunti", "Clipboard"), "doc.on.clipboard.fill"),
        "undo": (T("Annulla", "Undo"), "arrow.uturn.backward"), "redo": (T("Ripeti", "Redo"), "arrow.uturn.forward"), "emoji": ("Emoji", "face.smiling.inverse"),
        "one_handed": (T("Una mano", "One hand"), "hand.point.up.left.fill"), "incognito": (T("Incognito", "Incognito"), "eye.slash.fill"),
        "settings": (T("Impostazioni", "Settings"), "gearshape.fill"), "hide": (T("Chiudi tastiera", "Hide keyboard"), "keyboard.chevron.compact.down")]

    private var tools: [Tool] {
        var out: [Tool] = model.s.toolbarVisible.compactMap { id in Self.base[id].map { Tool(id: id, title: $0.0, icon: $0.1) } }
        let extra = scripts.buttons.map { Tool(id: "btn:" + $0.id, title: $0.title, icon: "text:" + $0.icon) }
        out.insert(contentsOf: extra, at: min(1, out.count))
        return out
    }

    var body: some View {
        let t = model.theme
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                ForEach(tools) { x in
                    if x.id == "settings", let url = URL(string: "expressivekb://settings") { Link(destination: url) { face(x, t) } }
                    else { Button { model.tool(x.id) } label: { face(x, t) }.buttonStyle(SpringPress()) }
                }
            }
            .padding(.horizontal, 6)
        }
        .frame(height: 44)
        .plate(t, t.skin?.chips, t.palette.function, radius: 22)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    @ViewBuilder private func face(_ x: Tool, _ t: Theme) -> some View {
        let on = active(x.id), fg = (t.skin?.chips?.text ?? t.palette.onFunction).color
        ZStack {
            Capsule().fill(t.palette.accent.color).padding(3).scaleEffect(on ? 1 : 0.6).opacity(on ? 1 : 0).animation(Motion.spring(700, 0.55), value: on)
            if x.icon == "gif" { Text("GIF").font(.system(size: 12, weight: .black)).padding(3).overlay(RoundedRectangle(cornerRadius: 4).stroke(lineWidth: 1.8)) }
            else if x.icon.hasPrefix("text:") { Text(ScriptIcon.text(String(x.icon.dropFirst(5)))).font(.system(size: 17)) }
            else { Image(systemName: x.icon).font(.system(size: 17, weight: .semibold)) }
        }
        .foregroundColor(on ? t.palette.onAccent.color : fg)
        .frame(width: 42, height: 40)
        .contentShape(Rectangle())
        .accessibilityLabel(x.title)
    }

    private func active(_ id: String) -> Bool {
        switch id {
        case "plugins": return model.panel == .plugins
        case "gif": return model.panel == .gif
        case "clipboard": return model.panel == .clipboard
        case "emoji": return model.panel == .emoji
        case "one_handed": return model.s.oneHanded != "OFF"
        case "incognito": return model.s.incognito
        default: return false
        }
    }
}

// MARK: boxes above the keys

/// Text typed inside the keyboard, with a blinking caret.
struct BoxText: View {
    let text: String, hint: String
    let theme: Theme
    @State private var on = true
    var body: some View {
        ScrollViewReader { r in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 1) {
                    if text.isEmpty { caret; Text(hint).foregroundColor(theme.palette.muted.color) } else { Text(text.replacingOccurrences(of: "\n", with: " ")).foregroundColor(theme.palette.onLetter.color); caret }
                    Color.clear.frame(width: 1, height: 1).id("end")
                }.font(theme.swiftFont(16, 500))
            }.onChange(of: text) { _ in r.scrollTo("end", anchor: .trailing) }
        }
        .onAppear { withAnimation(.easeInOut(duration: 0.55).repeatForever()) { on = false } }
    }
    private var caret: some View { RoundedRectangle(cornerRadius: 1).fill(theme.palette.accent.color).frame(width: 2, height: 20).opacity(on ? 1 : 0) }
}

struct PromptBar: View {
    @ObservedObject var model: KeyboardModel
    let title, icon: String
    let go: () -> Void
    var body: some View {
        let t = model.theme
        HStack(spacing: 8) {
            BoxText(text: model.buffer, hint: title, theme: t).frame(maxWidth: .infinity)
            Button(action: go) { Image(systemName: icon).font(.system(size: 16, weight: .bold)).foregroundColor(t.palette.onAccent.color).frame(width: 36, height: 36).background(Circle().fill(t.palette.accent.color)) }
                .accessibilityLabel(T("Conferma", "Confirm"))
        }
        .padding(.leading, 16).padding(.trailing, 5).frame(height: 46).plate(t, t.skin?.panel, t.palette.panel, radius: 23)
    }
}

struct TranslatorBar: View {
    @ObservedObject var model: KeyboardModel
    private var targets: [String] {
        let s = model.s
        var seen = Set<String>()
        return ([s.translateTarget] + s.recentTargets + s.languages + ["en", "it", "es", "fr", "de", "pt", "ru", "zh", "ja", "ar", "uk"]).filter { seen.insert(Translator.code($0)).inserted }
    }
    var body: some View {
        let t = model.theme
        VStack(spacing: 5) {
            HStack(spacing: 8) {
                BoxText(text: model.buffer, hint: T("Scrivi qui: traduco subito", "Type here: translated as you go"), theme: t).frame(maxWidth: .infinity)
                Menu {
                    ForEach(targets.prefix(12), id: \.self) { c in Button(name(c)) { model.setTranslateTarget(c) } }
                    Menu(T("Tutte le lingue", "All languages")) { ForEach(LanguageStore.shared.builtIn.filter { $0.composer != "BANGLA_PHONETIC" }) { l in Button(l.name) { model.setTranslateTarget(l.id) } } }
                } label: {
                    HStack(spacing: 4) { Text(name(model.s.translateTarget)).lineLimit(1); Image(systemName: "chevron.down") }
                        .font(t.swiftFont(13, 700)).foregroundColor(t.palette.onAccentSoft.color).padding(.horizontal, 12).frame(height: 32).background(Capsule().fill(t.palette.accentSoft.color))
                }
            }
            HStack(spacing: 8) {
                ScrollView { Text(model.translation.isEmpty ? "…" : model.translation).font(t.swiftFont(16, 600)).foregroundColor((model.translation.isEmpty ? t.palette.muted : t.palette.onLetter).color).frame(maxWidth: .infinity, alignment: .leading) }
                if model.translating { ProgressView().tint(t.palette.accent.color) }
                Button { model.insertTranslation() } label: { Image(systemName: "arrow.down.to.line").font(.system(size: 16, weight: .bold)).foregroundColor(t.palette.onAccent.color).frame(width: 38, height: 38).background(Circle().fill(t.palette.accent.color)) }
                    .disabled(model.translation.isEmpty).accessibilityLabel(T("Inserisci traduzione", "Insert translation"))
            }.frame(height: 42)
        }
        .padding(.horizontal, 12).padding(.vertical, 8).plate(t, t.skin?.panel, t.palette.panel, radius: 20)
    }
    private func name(_ c: String) -> String { LanguageStore.shared.byId(c)?.name ?? c.uppercased() }
}

struct AIBar: View {
    @ObservedObject var model: KeyboardModel
    var body: some View {
        let t = model.theme
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if !model.replies.isEmpty {
                    ForEach(model.replies, id: \.self) { r in chip(t, nil, r, accent: true) { model.useReply(r) } }
                } else {
                    chip(t, "wand.and.stars", T("Istruzione", "Instruction"), accent: true) { model.search(.aiPrompt) }
                    chip(t, "arrow.uturn.backward", T("Annulla", "Undo"), accent: false) { model.undo() }
                    ForEach(AITask.tools) { x in chip(t, x.icon, x.title, accent: false, busy: model.busyTask == x.id) { model.runAI(x) } }
                }
            }.padding(.horizontal, 2)
        }.frame(height: 48)
    }
    private func chip(_ t: Theme, _ icon: String?, _ title: String, accent: Bool, busy: Bool = false, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: 6) {
                if busy { ProgressView().tint(t.palette.accent.color) } else if let i = icon { Image(systemName: i) }
                Text(title).lineLimit(2).frame(maxWidth: 230)
            }
            .fixedSize(horizontal: true, vertical: false)
            .font(t.swiftFont(14, 600)).foregroundColor((accent ? t.palette.onAccentSoft : t.palette.onFunction).color)
            .padding(.horizontal, 14).frame(height: 42).background(Capsule().fill((accent ? t.palette.accentSoft : t.palette.function).color))
        }.buttonStyle(SpringPress()).disabled(model.busyTask != nil)
    }
}

struct EmojiSearchBar: View {
    @ObservedObject var model: KeyboardModel
    var body: some View {
        VStack(spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 4) {
                    ForEach(EmojiCatalog.shared.search(model.buffer)) { e in
                        Button {
                            let x = e.emoji
                            model.closeBox()
                            model.emoji(x)
                        } label: { EmojiGlyph(emoji: e.emoji, size: 32, style: model.s.emojiStyle) }
                    }
                }
            }.frame(height: 44)
            PromptBar(model: model, title: T("Cerca un'emoji", "Search emoji"), icon: "face.smiling") { model.closeBox(); model.open(.emoji) }
        }
    }
}

import ImageIO
import SwiftUI
import UIKit

struct PanelHost: View {
    @ObservedObject var model: KeyboardModel
    var body: some View {
        Group {
            switch model.panel {
            case .emoji: EmojiPanel(model: model)
            case .gif: GifPanel(model: model)
            case .clipboard: ClipboardPanel(model: model)
            case .plugins: PluginsPanel(model: model, scripts: model.scripts)
            default: Color.clear
            }
        }
        .padding(.horizontal, CGFloat(model.s.sidePadding))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct PanelTab: View {
    let theme: Theme
    let on: Bool
    let text: String
    let run: () -> Void
    var body: some View {
        Button(action: run) {
            Text(text).font(theme.swiftFont(14, 600)).lineLimit(1).foregroundColor((on ? theme.palette.onAccent : theme.palette.onFunction).color)
                .padding(.horizontal, 14).frame(height: 34)
                .background(RoundedRectangle(cornerRadius: on ? 17 : 11, style: .continuous).fill((on ? theme.palette.accent : theme.palette.function).color))
                .animation(.easeOut(duration: 0.18), value: on)
        }.buttonStyle(SpringPress())
    }
}

/// Delete key of the panels: repeats while held.
struct RepeatDelete: View {
    @ObservedObject var model: KeyboardModel
    @State private var timer: Timer?
    var body: some View {
        let t = model.theme
        Image(systemName: "delete.left.fill").font(.system(size: 18)).foregroundColor(t.palette.onFunction.color).frame(width: 52, height: 36)
            .background(Capsule().fill(t.palette.function.color))
            .gesture(DragGesture(minimumDistance: 0).onChanged { _ in
                guard timer == nil else { return }
                model.canvasTick()
                model.canvasDelete(count: 1)
                timer = Timer.scheduledTimer(withTimeInterval: 0.09, repeats: true) { _ in model.canvasDelete(count: 1) }
                timer?.fireDate = Date(timeIntervalSinceNow: 0.42)
            }.onEnded { _ in timer?.invalidate(); timer = nil })
            .onDisappear { timer?.invalidate(); timer = nil }
            .accessibilityLabel(T("Cancella", "Delete"))
    }
}

struct EmojiPanel: View {
    @ObservedObject var model: KeyboardModel
    @State private var tones: EmojiItem?
    @State private var current = "smileys"
    var body: some View {
        let t = model.theme, size = CGFloat(model.s.emojiSize), style = model.s.emojiStyle
        let columns = [GridItem(.adaptive(minimum: size + 8), spacing: 2)]
        VStack(spacing: 6) {
            ScrollViewReader { reader in
                VStack(spacing: 6) {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 4, pinnedViews: []) {
                            if !model.recents.isEmpty {
                                Section(header: title(T("Recenti", "Recent"), t).id("recent")) {
                                    ForEach(model.recents, id: \.self) { e in Button { model.emoji(e) } label: { EmojiGlyph(emoji: e, size: size, style: style) } }
                                }
                            }
                            ForEach(EmojiCatalog.shared.groups) { g in
                                Section(header: title(name(g.id), t).id(g.id).onAppear { current = g.id }) {
                                    ForEach(g.items) { x in
                                        EmojiGlyph(emoji: x.emoji, size: size, style: style)
                                            .onTapGesture { model.emoji(x.emoji) }
                                            .onLongPressGesture { if !x.variants.isEmpty { model.canvasTick(); tones = x } }
                                            .accessibilityAddTraits(.isButton)
                                    }
                                }
                            }
                        }
                    }
                    HStack(spacing: 4) {
                        Button { model.closeBox() } label: { Text("ABC").font(t.swiftFont(14, 700)).foregroundColor(t.palette.onFunction.color).frame(width: 48, height: 36).background(Capsule().fill(t.palette.function.color)) }
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 0) {
                                tab("magnifyingglass", false, t) { model.search(.emojiSearch) }
                                if !model.recents.isEmpty { tab("clock", false, t) { reader.scrollTo("recent", anchor: .top) } }
                                ForEach(EmojiCatalog.shared.groups) { g in
                                    Button { withAnimation { reader.scrollTo(g.id, anchor: .top) }; current = g.id } label: {
                                        Text(g.icon).font(.system(size: 18)).frame(width: 34, height: 34).background(Circle().fill(current == g.id ? t.palette.accentSoft.color : .clear))
                                    }
                                }
                            }
                        }
                        RepeatDelete(model: model)
                    }
                }
            }
        }
        .overlay { if let x = tones { tonePicker(x, t) } }
    }
    private func tab(_ icon: String, _ on: Bool, _ t: Theme, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { Image(systemName: icon).font(.system(size: 16, weight: .semibold)).foregroundColor(t.palette.onFunction.color).frame(width: 34, height: 34) }
    }
    private func title(_ s: String, _ t: Theme) -> some View {
        Text(s).font(t.swiftFont(12, 700)).foregroundColor(t.palette.muted.color).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
    }
    private func name(_ id: String) -> String {
        ["smileys": T("Faccine", "Smileys"), "people": T("Persone", "People"), "nature": T("Natura", "Nature"), "food": T("Cibo", "Food"), "travel": T("Viaggi", "Travel"),
         "activities": T("Attività", "Activities"), "objects": T("Oggetti", "Objects"), "symbols": T("Simboli", "Symbols"), "flags": T("Bandiere", "Flags")][id] ?? id
    }
    private func tonePicker(_ x: EmojiItem, _ t: Theme) -> some View {
        ZStack {
            Color.black.opacity(0.25).onTapGesture { tones = nil }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) { ForEach([x.emoji] + x.variants, id: \.self) { e in Button { model.emoji(e); tones = nil } label: { EmojiGlyph(emoji: e, size: 38, style: model.s.emojiStyle) } } }.padding(10)
            }.fixedSize(horizontal: x.variants.count < 7, vertical: true).background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(t.palette.panel.color)).padding(8)
        }
    }
}

/// Plays a GIF frame by frame without decoding it all: the extension has little memory.
struct AnimatedGif: UIViewRepresentable {
    let url: String
    final class Player: UIImageView {
        var key = ""
        var job: Task<Void, Never>?
        private var token = 0
        func load(_ u: String) {
            guard u != key else { return }
            key = u
            stop()
            image = nil
            let mine = token
            job = Task { @MainActor [weak self] in
                let d = try? await GifCache.data(u)
                guard let self = self, self.token == mine else { return }
                guard let d = d else { self.failed(); return }
                self.contentMode = .scaleAspectFill
                let state = CGAnimateImageDataWithBlock(d as CFData, nil) { [weak self] _, frame, stop in
                    guard let me = self, me.token == mine, me.window != nil else { stop.pointee = true; return }
                    me.image = UIImage(cgImage: frame)
                }
                if state != noErr { if let still = UIImage(data: d) { self.image = still } else { self.failed() } }
            }
        }
        private func failed() {
            tintColor = .secondaryLabel
            contentMode = .center
            image = UIImage(systemName: "wifi.slash")
        }
        func stop() { token += 1; job?.cancel() }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { stop() } else if image == nil || job == nil { let k = key; key = ""; if !k.isEmpty { load(k) } }
        }
    }
    func makeUIView(context: Context) -> Player {
        let v = Player()
        v.contentMode = .scaleAspectFill
        v.clipsToBounds = true
        v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        v.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        return v
    }
    func updateUIView(_ v: Player, context: Context) { v.load(url) }
    static func dismantleUIView(_ v: Player, coordinator: ()) { v.stop() }
}

enum GifCache {
    static func clear() { cache.removeAllObjects() }
    private static let cache: NSCache<NSString, NSData> = { let c = NSCache<NSString, NSData>(); c.totalCostLimit = 6_000_000; return c }()
    static func data(_ u: String) async throws -> Data {
        if let d = cache.object(forKey: u as NSString) { return d as Data }
        var got = try? await Net.data(u, timeout: 15)
        try Task.checkCancellation()
        if got == nil { got = try? await Net.data(u.replacingOccurrences(of: "//media.giphy.com", with: "//i.giphy.com"), timeout: 30) }   // the second address of the same file
        guard let d = got else { mark("gif failed \(u)"); throw ServiceError("no gif") }
        mark("gif \(d.count) bytes")
        guard d.count < 3_000_000 else { throw ServiceError("too large") }
        cache.setObject(d as NSData, forKey: u as NSString, cost: d.count)
        return d
    }
}

struct GifPanel: View {
    @ObservedObject var model: KeyboardModel
    @State private var category = ""
    @State private var items: [GifItem] = []
    @State private var next: String?
    @State private var loading = false
    @State private var problem: String?
    private var query: String { model.buffer.isEmpty ? category : model.buffer }

    var body: some View {
        let t = model.theme
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Button { model.search(.gifSearch) } label: {
                    HStack(spacing: 6) { Image(systemName: "magnifyingglass"); if !model.buffer.isEmpty { Text(model.buffer).lineLimit(1).frame(maxWidth: 110) } }
                        .font(t.swiftFont(14, 600)).foregroundColor(t.palette.onAccent.color).padding(.horizontal, 12).frame(height: 34).background(Capsule().fill(t.palette.accent.color))
                }.accessibilityLabel(T("Cerca una GIF", "Search GIFs"))
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) { ForEach(Gifs.categories, id: \.query) { c in PanelTab(theme: t, on: model.buffer.isEmpty && category == c.query, text: c.title) { model.buffer = ""; category = c.query } } }
                }
            }
            if !model.fullAccess { note(T("Le GIF richiedono l'Accesso completo: Impostazioni → Generali → Tastiera → Tastiere.", "GIFs need Full Access: Settings → General → Keyboard → Keyboards."), t) }
            else {
                ScrollView {
                    if let p = problem { note(p, t) }
                    HStack(alignment: .top, spacing: 6) { column(0); column(1) }
                    if next != nil { ProgressView().padding().onAppear { Task { await load(false) } } }
                    if !Gifs.online { note(T("Raccolta di base. Per cercare tra tutte le GIF aggiungi nell'app una chiave gratuita KLIPY o GIPHY.", "Basic set. To search every GIF, add a free KLIPY or GIPHY key in the app."), t) }
                }
                .overlay { if loading, items.isEmpty { ProgressView().tint(t.palette.accent.color) } }
            }
        }
        .task(id: query) { items = []; next = nil; await load(true) }
    }
    private func column(_ side: Int) -> some View {
        LazyVStack(spacing: 6) {
            ForEach(items.enumerated().filter { $0.offset % 2 == side }.map(\.element)) { g in
                Button { model.send(g) } label: { AnimatedGif(url: g.preview).frame(height: 104).frame(maxWidth: .infinity).background(model.theme.palette.panel.color).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous)) }
                    .buttonStyle(SpringPress()).accessibilityLabel(g.title)
            }
        }
    }
    private func note(_ s: String, _ t: Theme) -> some View {
        Text(s).font(t.swiftFont(13, 500)).foregroundColor(t.palette.muted.color).multilineTextAlignment(.center).padding(12).frame(maxWidth: .infinity)
    }
    @MainActor private func load(_ fresh: Bool) async {
        guard model.fullAccess, fresh || (!loading && next != nil) else { return }
        loading = true
        let page = await Gifs.load(query, next: fresh ? nil : next)
        guard !Task.isCancelled else { return }
        let known = Set(items.map(\.id))
        items += page.items.filter { !known.contains($0.id) }
        next = page.next
        problem = page.error
        loading = false
    }
}

struct ClipboardPanel: View {
    @ObservedObject var model: KeyboardModel
    var body: some View {
        let t = model.theme, list = model.pinned + model.clips.filter { !model.pinned.contains($0) }
        VStack(spacing: 6) {
            HStack {
                Text(T("Appunti", "Clipboard")).font(t.swiftFont(16, 700)).foregroundColor(t.palette.onLetter.color)
                Spacer()
                if !model.clips.isEmpty { PanelTab(theme: t, on: false, text: T("Svuota", "Clear")) { model.clearClips() } }
                RepeatDelete(model: model)
            }
            if list.isEmpty {
                Spacer()
                Text(!model.fullAccess ? T("Per la cronologia degli appunti serve l'Accesso completo.", "Clipboard history needs Full Access.")
                     : model.s.incognito ? T("In incognito gli appunti non vengono salvati.", "Clips are not saved in incognito.") : T("Copia un testo: lo ritrovi qui.", "Copy some text and it shows up here."))
                    .font(t.swiftFont(14, 500)).foregroundColor(t.palette.muted.color).multilineTextAlignment(.center).padding()
                Spacer()
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                        ForEach(list, id: \.self) { c in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(c).font(t.swiftFont(14, 500)).foregroundColor(t.palette.onLetter.color).lineLimit(4).frame(maxWidth: .infinity, alignment: .leading)
                                HStack {
                                    Button { model.togglePin(c) } label: { Image(systemName: model.pinned.contains(c) ? "pin.fill" : "pin").frame(width: 32, height: 28) }.accessibilityLabel(T("Fissa", "Pin"))
                                    Spacer()
                                    Button { model.removeClip(c) } label: { Image(systemName: "trash").frame(width: 32, height: 28) }.accessibilityLabel(T("Elimina", "Delete"))
                                }.font(.system(size: 14, weight: .semibold)).foregroundColor(t.palette.muted.color)
                            }
                            .padding(10).background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(t.palette.panel.color)).contentShape(Rectangle())
                            .onTapGesture { model.paste(c) }
                        }
                    }
                }
            }
        }
    }
}

/// "@name" icons used by plugins.
enum ScriptIcon {
    private static let map = ["@calc": "🧮", "@note": "📝", "@music": "🎵", "@date": "📅", "@case": "🔠", "@layout_swap": "🔀", "@magic": "✨", "@edit": "✏️", "@keyboard": "⌨️", "@language": "🌐",
                              "@send": "📤", "@delete": "🗑", "@clipboard": "📋", "@select_all": "▣", "@check": "✓", "@add": "＋", "@star": "⭐️", "@search": "🔍", "@settings": "⚙️"]
    static func text(_ s: String) -> String { map[s] ?? (s.hasPrefix("@") || s.hasPrefix("data:") ? "🧩" : s) }
}

struct PluginsPanel: View {
    @ObservedObject var model: KeyboardModel
    @ObservedObject var scripts: ScriptHost
    @State private var tab = ""

    private struct Tab: Identifiable { let id, title: String; var actions: [PluginAction] = []; var symbols: [String] = []; var panel: ScriptPanel? }
    private var tabs: [Tab] {
        var out: [Tab] = []
        for p in PluginStore.shared.active(model.s) {
            if !p.actions.isEmpty { out.append(Tab(id: p.id, title: p.title, actions: p.actions)) }
            for (i, g) in p.symbols.enumerated() { out.append(Tab(id: "\(p.id)#\(i)", title: g.icon + " " + L10n.plugin(g.title), symbols: g.items)) }
        }
        return out + scripts.panels.map { Tab(id: $0.id, title: ScriptIcon.text($0.icon) + " " + $0.title, panel: $0) }
    }

    var body: some View {
        let t = model.theme, all = tabs, now = all.first { $0.id == tab } ?? all.first
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 6) { ForEach(all) { x in PanelTab(theme: t, on: x.id == now?.id, text: x.title) { tab = x.id } } } }
                RepeatDelete(model: model)
            }
            ScrollView {
                if let x = now {
                    if let p = x.panel {
                        VStack(spacing: 8) { ForEach(scripts.nodes(p)) { ScriptNodeView(node: $0, scripts: scripts, theme: t) } }.padding(.bottom, 6)
                    } else if !x.symbols.isEmpty {
                        let wide = x.symbols.contains { $0.count > 3 }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: wide ? 104 : 44), spacing: 6)], spacing: 6) {
                            ForEach(x.symbols, id: \.self) { c in cell(c, t) { model.canvasTick(); model.insert(c) } }
                        }
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 6)], spacing: 6) {
                            ForEach(Array(x.actions.enumerated()), id: \.offset) { _, a in cell(ScriptIcon.text(a.icon) + "\n" + L10n.plugin(a.title), t, height: 58) { model.run(a) } }
                        }
                    }
                } else { Text(T("Nessun plugin attivo", "No active plugins")).foregroundColor(t.palette.muted.color).padding() }
            }
        }
    }
    private func cell(_ s: String, _ t: Theme, height: CGFloat = 44, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Text(s).font(t.swiftFont(14, 600)).multilineTextAlignment(.center).lineLimit(3).minimumScaleFactor(0.6).foregroundColor(t.palette.onLetter.color)
                .padding(4).frame(maxWidth: .infinity).frame(height: height).background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(t.palette.panel.color))
        }.buttonStyle(SpringPress())
    }
}

/// Draws the interface a mod describes.
struct ScriptNodeView: View {
    let node: ScriptNode
    let scripts: ScriptHost
    let theme: Theme
    var body: some View { content }

    private var kids: some View { ForEach(node.children) { AnyView(ScriptNodeView(node: $0, scripts: scripts, theme: theme)) } }

    @ViewBuilder private var content: some View {
        let t = theme
        switch node.type {
        case "text":
            Text(node.text("text")).font(t.swiftFont(node.num("size", 15), node.flag("bold") ? 700 : 500))
                .foregroundColor(((node.props["color"] as? String).flatMap(RGBA.init(hex:)) ?? t.palette.onLetter).color)
                .frame(maxWidth: .infinity, alignment: node.flag("center") || node.props["align"] as? String == "center" ? .center : .leading)
        case "button": button(t)
        case "row": HStack(spacing: 6) { kids }
        case "column": VStack(spacing: 6) { kids }
        case "scroll": ScrollView(node.flag("horizontal") ? .horizontal : .vertical) { VStack(spacing: 6) { kids } }.frame(maxHeight: node.num("height", 160))
        case "box", "card":
            VStack(alignment: .leading, spacing: 6) { kids }.padding(node.num("padding", 12)).frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(t.palette.panel.color)).contentShape(Rectangle())
                .onTapGesture { scripts.fire(node, "onClick") }
        case "grid":
            let fixed = Int(node.num("columns", 0))
            LazyVGrid(columns: fixed > 0 ? Array(repeating: GridItem(.flexible(), spacing: 5), count: fixed) : [GridItem(.adaptive(minimum: node.num("minWidth", 56)), spacing: 5)], spacing: 5) {
                ForEach(Array(node.items.enumerated()), id: \.offset) { _, x in
                    Button { scripts.fire(node, "onClick", x.value) } label: {
                        Text((x.icon.isEmpty ? "" : ScriptIcon.text(x.icon) + " ") + x.title).font(t.swiftFont(16, 600)).foregroundColor(t.palette.onLetter.color)
                            .frame(maxWidth: .infinity).frame(height: node.num("height", 42)).background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(t.palette.panel.color))
                    }.buttonStyle(SpringPress())
                }
            }
        case "tabs", "chips":
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(node.items.enumerated()), id: \.offset) { _, x in
                        let title = (x.icon.isEmpty ? "" : ScriptIcon.text(x.icon) + " ") + x.title
                        PanelTab(theme: t, on: node.selected == x.value.toString(), text: title) { scripts.fire(node, "onClick", x.value) }
                    }
                }
            }
        case "toggle", "switch":
            Toggle(node.text("text"), isOn: Binding(get: { node.flag("checked") || node.flag("value") }, set: { scripts.fire(node, "onChange", $0) })).tint(t.palette.accent.color).foregroundColor(t.palette.onLetter.color)
        case "slider":
            let lo = Double(node.num("min", 0)), hi = max(lo + 0.001, Double(node.num("max", 1)))
            Slider(value: Binding(get: { min(hi, max(lo, Double(node.num("value", 0)))) }, set: { scripts.fire(node, "onChange", $0) }), in: lo...hi).tint(t.palette.accent.color)
        case "progress": ProgressView(value: min(1, max(0, Double(node.num("value", 0))))).tint(t.palette.accent.color)
        case "input":
            Button { scripts.editInput(node) } label: {
                Text(node.text("value").isEmpty ? node.text("hint") : node.text("value")).foregroundColor((node.text("value").isEmpty ? t.palette.muted : t.palette.onLetter).color).font(t.swiftFont(15, 500))
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading).background(RoundedRectangle(cornerRadius: 14).stroke(t.palette.outline.color))
            }
        case "canvas": CanvasNode(items: node.props["items"] as? [JSONMap] ?? []).frame(height: node.num("height", 100)).frame(maxWidth: .infinity)
        case "image": Text(ScriptIcon.text(node.text("src"))).font(.system(size: node.num("size", 48) * 0.8))
        case "divider": Divider()
        case "spacer": Color.clear.frame(width: node.num("size", 8), height: node.num("size", 8))
        default: EmptyView()
        }
    }
    private func button(_ t: Theme) -> some View {
        let accent = node.flag("accent"), icon = node.text("icon"), text = node.text("text")
        return HStack(spacing: 6) { if !icon.isEmpty { Text(ScriptIcon.text(icon)) }; if !text.isEmpty { Text(text).lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.7) } }
            .font(t.swiftFont(15, 600)).foregroundColor((accent ? t.palette.onAccent : t.palette.onLetter).color).padding(.horizontal, 12).frame(minWidth: 42, minHeight: 42)
            .frame(maxWidth: text.isEmpty ? nil : .infinity).background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill((accent ? t.palette.accent : t.palette.panel).color)).contentShape(Rectangle())
            .onTapGesture { scripts.fire(node, "onClick") }
            .onLongPressGesture { scripts.fire(node, "onLongClick") }
            .accessibilityAddTraits(.isButton)
    }
}

private struct CanvasNode: UIViewRepresentable {
    let items: [JSONMap]
    func makeUIView(context: Context) -> OverlayView { OverlayView() }
    func updateUIView(_ v: OverlayView, context: Context) { v.items = items }
}

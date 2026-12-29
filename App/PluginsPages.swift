import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct SharedFile: Identifiable {
    let url: URL
    var id: String { url.path }
    static func write(_ d: Data, _ name: String) -> SharedFile? {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        return (try? d.write(to: u, options: .atomic)) == nil ? nil : SharedFile(url: u)
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [url], applicationActivities: nil) }
    func updateUIViewController(_ c: UIActivityViewController, context: Context) {}
}

enum FileImport {
    /// Result line for the user.
    @discardableResult
    static func open(_ url: URL) -> String {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let p = try PluginStore.shared.install(try Data(contentsOf: url))
            // a theme is applied at once; a mod waits for the user to switch it on after reading its permissions
            SettingsStore.shared.edit { if p.isTheme { $0.skin = p.id } else { $0.pluginsOn[p.id] = p.script == nil } }
            return "✓ " + p.title
        } catch { return "✕ " + error.localizedDescription }
    }
}

struct PluginsView: View {
    @EnvironmentObject var store: SettingsStore
    @ObservedObject var plugins = PluginStore.shared
    @State private var picking = false
    @State private var message: String?
    var body: some View {
        List {
            Section(footer: Text(message ?? T("Funzionano i file .json e .js dell'app Android. Installa solo mod di cui ti fidi.", "The Android app's .json and .js files work here. Only install mods you trust."))) {
                Button { picking = true } label: { Label(T("Importa da File", "Import from Files"), systemImage: "square.and.arrow.down") }
            }
            Section(T("Temi", "Themes")) {
                ForEach(plugins.themes) { p in
                    Button { store.edit { $0.skin = $0.skin == p.id ? "" : p.id } } label: { HStack { Text(p.icon.hasPrefix("@") ? "🎨" : p.icon); Text(p.title); Spacer(); if store.value.skin == p.id { Image(systemName: "checkmark") } } }
                        .foregroundColor(.primary).swipeActions { if !p.builtIn { Button(T("Elimina", "Delete"), role: .destructive) { remove(p) } } }
                }
            }
            Section("Plugin") {
                ForEach(plugins.all.filter { !$0.isTheme }) { p in NavigationLink { PluginPage(plugin: p) } label: { HStack { Text(icon(p)); Text(p.title); Spacer(); if plugins.isOn(p, store.value) { Image(systemName: "checkmark").foregroundColor(.secondary) } } } }
            }
        }
        .navigationTitle(T("Plugin e temi", "Plugins and themes"))
        .fileImporter(isPresented: $picking, allowedContentTypes: [.json, .javaScript, .plainText, .data]) { r in if case .success(let u) = r { message = FileImport.open(u) } }
    }
    private func icon(_ p: Plugin) -> String { ["builtin.calculator": "🧮", "builtin.notes": "📝", "builtin.studio": "🎹"][p.id] ?? (p.icon.hasPrefix("@") || p.icon.count > 3 ? "🧩" : p.icon) }
    private func remove(_ p: Plugin) { if store.value.skin == p.id { store.value.skin = "" }; plugins.remove(p) }
}

struct PluginPage: View {
    @EnvironmentObject var store: SettingsStore
    @Environment(\.dismiss) var dismiss
    let plugin: Plugin
    private var log: [String] { AppGroup.defaults.stringArray(forKey: "modlog." + plugin.id) ?? [] }
    private func value(_ id: String, _ d: Any?) -> Binding<String> {
        let base = (d as? Bool).map { $0 ? "true" : "false" } ?? d.map { "\($0)" } ?? ""
        return Binding(get: { store.value.pluginConfig[plugin.id]?[id] ?? base }, set: { store.value.pluginConfig[plugin.id, default: [:]][id] = $0 })
    }
    var body: some View {
        Form {
            Section(footer: Text(plugin.builtIn ? "" : plugin.info)) {
                Toggle(T("Attivo", "On"), isOn: Binding(get: { PluginStore.shared.isOn(plugin, store.value) }, set: { store.value.pluginsOn[plugin.id] = $0 }))
            }
            if !plugin.permissions.isEmpty {
                Section(T("Permessi", "Permissions")) { ForEach(plugin.permissions.sorted(), id: \.self) { Text(name($0)) } }
            }
            if !plugin.config.isEmpty {
                Section(T("Opzioni", "Options")) {
                    ForEach(Array(plugin.config.enumerated()), id: \.offset) { _, o in option(o) }
                }
            }
            if !log.isEmpty { Section(T("Registro", "Log")) { ForEach(Array(log.suffix(12).enumerated()), id: \.offset) { Text($0.element).font(.system(.caption, design: .monospaced)) } } }
            if !plugin.builtIn { Button(T("Elimina", "Delete"), role: .destructive) { PluginStore.shared.remove(plugin); dismiss() } }
        }.navigationTitle(plugin.title)
    }
    @ViewBuilder private func option(_ o: JSONMap) -> some View {
        let id = o["id"] as? String ?? "", title = L10n.plugin(o["title"] as? String ?? id), v = value(id, o["default"])
        switch o["type"] as? String ?? "" {
        case "toggle": Toggle(title, isOn: Binding(get: { v.wrappedValue == "true" }, set: { v.wrappedValue = $0 ? "true" : "false" }))
        case "slider": SliderRow(title: title, value: Binding(get: { Double(v.wrappedValue) ?? 0 }, set: { v.wrappedValue = String($0) }), range: Double(number(o["min"]) ?? 0)...max(Double(number(o["min"]) ?? 0) + 0.01, Double(number(o["max"]) ?? 1)), step: Double(number(o["step"]) ?? 1))
        case "choice": Pick(title: title, value: v, options: (o["choices"] as? [JSONMap] ?? []).map { ($0["id"] as? String ?? "", L10n.plugin($0["title"] as? String ?? "")) })
        case "color": ColorRow(title: title, hex: v, auto: .white)
        case "text", "textarea": TextField(title, text: v, axis: .vertical)
        default: EmptyView()
        }
    }
    private func name(_ p: String) -> String {
        ["read_text": T("Legge il testo che scrivi", "Reads the text you type"), "clipboard": T("Legge gli appunti", "Reads the clipboard"), "network": T("Usa Internet", "Uses the internet"), "ai": T("Usa la tua chiave IA", "Uses your AI key")][p] ?? p
    }
}

struct BackupView: View {
    @EnvironmentObject var store: SettingsStore
    @State private var file: SharedFile?
    @State private var picking = false
    @State private var message = ""
    var body: some View {
        Page(title: "Backup") {
            Card {
                Text(T("Contiene impostazioni, plugin e parole imparate. Le chiavi IA e GIF restano fuori.", "Holds settings, plugins and learned words. AI and GIF keys are left out.")).font(.subheadline)
                Button { save() } label: { Label(T("Crea backup", "Create a backup"), systemImage: "square.and.arrow.up") }
                Button { picking = true } label: { Label(T("Ripristina", "Restore"), systemImage: "square.and.arrow.down") }
                if !message.isEmpty { Text(message).font(.footnote) }
            }
        }
        .sheet(item: $file) { ShareSheet(url: $0.url) }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.json, .data]) { r in if case .success(let u) = r { load(u) } }
    }
    private func save() {
        var o: JSONMap = ["format": "expressive-ios-1"]
        if let d = try? JSONEncoder().encode(store.value) { o["settings"] = Net.json(d) }
        if let d = try? Data(contentsOf: AppGroup.file("learned.json")) { o["learned"] = Net.json(d) }
        o["plugins"] = PluginStore.shared.all.filter { !$0.builtIn }.compactMap { String(data: $0.source, encoding: .utf8) }
        if let d = try? JSONSerialization.data(withJSONObject: o) { file = SharedFile.write(d, "expressive-backup.json") }
    }
    private func load(_ u: URL) {
        let scoped = u.startAccessingSecurityScopedResource()
        defer { if scoped { u.stopAccessingSecurityScopedResource() } }
        guard let d = try? Data(contentsOf: u), let o = Net.json(d) as? JSONMap, o["format"] as? String == "expressive-ios-1" else { message = T("Non è un backup di questa app", "This is not a backup of this app"); return }
        for p in o["plugins"] as? [String] ?? [] { _ = try? PluginStore.shared.install(Data(p.utf8)) }
        if let l = o["learned"], let x = try? JSONSerialization.data(withJSONObject: l) { try? x.write(to: AppGroup.file("learned.json"), options: .atomic) }
        if let s = o["settings"], let x = try? JSONSerialization.data(withJSONObject: s), let v = KBSettings.read(x) { store.value = v }
        message = "✓ " + T("Ripristinato", "Restored")
    }
}

struct AboutView: View {
    private let credits: [(String, String)] = [
        ("Expressive Keyboard (Android)", "© 2026 kotlalipopus, PythonEather · MIT"), (T("Reti neurali per lo swipe", "Swipe neural networks"), "© 2026 Destin Moss · © 2025 FUTO · MIT"),
        ("FrequencyWords", "Hermit Dave · CC BY-SA 4.0"), ("Mozc, pinyin-data, OpenCC", "Google · BSD, MIT, Apache 2.0"), (T("Coppie di parole", "Word pairs"), "Peter Norvig · Google Books Ngram CC BY 3.0 · Leipzig Corpora CC BY 4.0 · OpenSubtitles 2018"), ("Twemoji", "CC BY 4.0"), ("Noto Emoji, Blob", "Google · Apache 2.0 / OFL"), ("OpenMoji", "CC BY-SA 4.0"),
        ("Inter, Geist, Tektur, Pixelify Sans", "SIL OFL 1.1")]
    var body: some View {
        Page(title: T("Informazioni", "About")) {
            Card { Text(T("Versione iOS non ufficiale di Expressive Keyboard, scritta in Swift a partire dal codice pubblico.", "Unofficial iOS edition of Expressive Keyboard, written in Swift from the public code.")) }
            Card(title: T("Privacy", "Privacy")) {
                Text(T("Quello che scrivi resta sul telefono. Esce solo quando usi tu il traduttore (Google, MyMemory), l'IA (il servizio scelto o LanguageTool) o cerchi una GIF, o se attivi un plugin con permesso Internet.", "What you type stays on the phone. It leaves only when you use the translator (Google, MyMemory), the AI (the service you chose, or LanguageTool) or search for a GIF, or if you turn on a plugin with internet permission.")).font(.subheadline)
            }
            Card(title: T("Collegamento con la tastiera", "Link with the keyboard")) {
                let h = Relay.hello
                VStack(alignment: .leading, spacing: 6) {
                    Text(T("Cartella condivisa: ", "Shared folder: ") + (AppGroup.linked ? AppGroup.id : T("no, uso il portachiavi", "no, using the keychain")))
                    if let h = h {
                        Text(T("Ultima risposta della tastiera: ", "Last answer from the keyboard: ") + h.time.formatted(date: .abbreviated, time: .shortened))
                        Text(T("Cartella vista dalla tastiera: ", "Folder seen by the keyboard: ") + (h.value.group.isEmpty ? "no" : h.value.group))
                        Text(T("Accesso completo: ", "Full Access: ") + (h.value.full ? T("sì", "yes") : "no"))
                    } else { Text(T("La tastiera non ha ancora risposto: aprila una volta in un campo di testo.", "The keyboard has not answered yet: open it once in a text field.")) }
                }.font(.footnote)
            }
            Card(title: T("Licenze", "Licences")) { ForEach(credits, id: \.0) { c in VStack(alignment: .leading) { Text(c.0).font(.subheadline.bold()); Text(c.1).font(.caption).foregroundColor(.secondary) } } }
        }
    }
}

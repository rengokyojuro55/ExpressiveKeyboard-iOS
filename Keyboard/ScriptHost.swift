import AVFoundation
import JavaScriptCore
import SwiftUI
import UIKit

/// Toolbar button added by a mod.
struct ScriptButton: Identifiable { let id, title, icon: String }

struct ScriptPanel: Identifiable {
    let id: String          // "plugin/panel"
    let title, icon: String
    fileprivate let render: JSValue
}

/// One element of a panel described by a mod: { type, text, children, onClick … }.
struct ScriptNode: Identifiable {
    let id: String
    let type: String
    let props: JSONMap
    let children: [ScriptNode]
    let items: [(title: String, icon: String, value: JSValue)]
    fileprivate let raw: JSValue

    func text(_ k: String) -> String { (props[k] as? String).map(L10n.plugin) ?? (props[k] as? NSNumber).map { $0.stringValue } ?? "" }
    func num(_ k: String, _ d: CGFloat) -> CGFloat { number(props[k]) ?? d }
    func flag(_ k: String) -> Bool { props[k] as? Bool ?? false }
    var selected: String { raw.forProperty("selected")?.toString() ?? "" }
}

/// Runs JavaScript mods with JavaScriptCore and gives them the `kb` object (ScriptEngine.kt).
final class ScriptHost: ObservableObject {
    private final class Mod {
        let plugin: Plugin
        let context: JSContext
        var handlers: [String: [JSValue]] = [:]
        var panels: [ScriptPanel] = []
        var buttons: [(button: ScriptButton, run: JSValue)] = []
        var timers: [Int: Timer] = [:]
        var overlay: [JSONMap] = []
        init(_ p: Plugin, _ c: JSContext) { plugin = p; context = c }
        func can(_ p: String) -> Bool { plugin.permissions.contains(p) }
        func stop() { timers.values.forEach { $0.invalidate() }; timers = [:]; handlers = [:] }
    }

    private unowned let model: KeyboardModel
    private var mods: [Mod] = []
    private var signature: [String] = []
    private var configs: [String: [String: String]] = [:]
    private var nextTimer = 1
    private lazy var speaker = AVSpeechSynthesizer()
    private var tones: ToneBox?
    @Published private(set) var version = 0

    /// One JavaScript machine for all mods: each would cost about a megabyte.
    private static let machine = JSVirtualMachine()

    init(_ m: KeyboardModel) { model = m }
    deinit { mods.forEach { $0.stop() } }

    /// The keyboard was put away: iOS may keep the old controller, so nothing heavy stays in it.
    func unload() {
        mods.forEach { $0.stop() }
        mods = []
        signature = []
    }

    var panels: [ScriptPanel] { mods.flatMap(\.panels) }
    var buttons: [ScriptButton] { mods.flatMap { $0.buttons.map(\.button) } }

    func load(_ plugins: [Plugin]) {
        let scripts = plugins.filter { $0.script != nil }
        let sig = scripts.map { $0.id + $0.version + String($0.source.count) }
        configs = model.s.pluginConfig
        guard sig != signature else { return }
        signature = sig
        mods.forEach { $0.stop() }
        model.controller?.setOverlay([])
        model.controller?.canvas.capture = nil
        model.controller?.sparks = nil
        mods = scripts.compactMap(start)
        version += 1
    }

    /// Options changed in the app: each mod hears about its own.
    func settingsChanged(_ plugins: [Plugin]) {
        let old = configs
        configs = model.s.pluginConfig
        for m in mods {
            let a = old[m.plugin.id] ?? [:], b = configs[m.plugin.id] ?? [:]
            for (k, v) in b where a[k] != v { call(m, "option", [["id": k, "value": Self.plain(v)] as JSONMap]) }
        }
        load(plugins)
    }

    // MARK: events

    private func call(_ m: Mod, _ event: String, _ args: [Any]) {
        for h in m.handlers[event] ?? [] { h.call(withArguments: args) }
    }
    private static let needs = ["word": "read_text", "typing": "read_text", "voice": "read_text", "clipboard": "clipboard", "key": "read_text", "start": "read_text"]

    func emit(_ event: String, _ value: String? = nil) {
        if model.secure, ["word", "typing", "voice"].contains(event) { return }
        for m in mods where m.handlers[event] != nil {
            if let need = Self.needs[event], !m.can(need) { continue }
            var args: [Any] = []
            if let v = value { args = [["text": v, "id": v]] }
            call(m, event, args)
        }
    }

    /// A mod can replace the typed character; "" swallows it.
    func key(_ text: String) -> String? {
        for m in mods where m.can("read_text") {
            for h in m.handlers["key"] ?? [] {
                if let r = h.call(withArguments: [["text": text]]), !r.isUndefined, !r.isNull {
                    if r.isString { return r.toString() }
                    if r.isBoolean, !r.toBool() { return "" }
                }
            }
        }
        return nil
    }

    func press(_ id: String) {
        for m in mods { for b in m.buttons where b.button.id == id { b.run.call(withArguments: []) } }
        version += 1
    }

    // MARK: panels

    func nodes(_ p: ScriptPanel) -> [ScriptNode] {
        guard let v = p.render.isObject ? p.render.call(withArguments: []) : nil else { return [] }
        return list(v, "0")
    }

    private func list(_ v: JSValue, _ path: String) -> [ScriptNode] {
        guard v.isArray else { return [] }
        let n = Int(v.forProperty("length")?.toInt32() ?? 0)
        return (0..<min(n, 400)).compactMap { i in
            guard let o = v.atIndex(i), o.isObject else { return nil }
            let map = o.toDictionary() as? JSONMap ?? [:]
            var items: [(title: String, icon: String, value: JSValue)] = []
            if let arr = o.forProperty("items"), arr.isArray, map["type"] as? String != "canvas" {
                let count = Int(arr.forProperty("length")?.toInt32() ?? 0)
                for k in 0..<min(count, 400) {
                    guard let it = arr.atIndex(k) else { continue }
                    if it.isObject {
                        let value = it.forProperty("value")
                        items.append((L10n.plugin(it.forProperty("text")?.isString == true ? it.forProperty("text").toString() : ""),
                                      it.forProperty("icon")?.isString == true ? it.forProperty("icon").toString() : "", value?.isUndefined == false ? value! : it))
                    } else { items.append((L10n.plugin(it.toString()), "", it)) }
                }
            }
            let kids = o.forProperty("children").map { list($0, "\(path).\(i)") } ?? []
            return ScriptNode(id: "\(path).\(i)", type: map["type"] as? String ?? "text", props: map, children: kids, items: items, raw: o)
        }
    }

    func fire(_ n: ScriptNode, _ event: String, _ value: Any? = nil) {
        guard let f = n.raw.forProperty(event), f.isObject else { return }
        var args: [Any] = []
        if let v = value { args.append(v) }
        f.call(withArguments: args)
        version += 1
    }

    /// "input" element: the text is typed in the box above the keys.
    func editInput(_ n: ScriptNode) {
        model.scriptPrompt = (n.text("title"), n.text("hint"), { [weak self] t in
            guard let self = self, let t = t else { return }
            self.fire(n, "onChange", t)
            self.fire(n, "onSubmit", t)
            self.model.panel = .plugins
        })
        let old = n.text("value")
        model.search(.script)
        model.buffer = old
    }

    // MARK: start one mod

    private static func plain(_ s: String) -> Any {
        if s == "true" || s == "false" { return s == "true" }
        if let d = Double(s) { return d }
        return s
    }

    private static func string(_ x: Any) -> String {
        if let n = x as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue ? "true" : "false" }
        return "\(x)"
    }

    private func config(_ p: Plugin) -> JSONMap {
        var out: JSONMap = [:]
        for c in p.config { if let id = c["id"] as? String, let d = c["default"] { out[id] = d } }
        for (k, v) in configs[p.id] ?? [:] { out[k] = Self.plain(v) }
        return out
    }

    private func start(_ p: Plugin) -> Mod? {
        guard let source = p.script, let c = JSContext(virtualMachine: Self.machine), let kb = JSValue(newObjectIn: c) else { return nil }
        let m = Mod(p, c)
        c.name = p.id
        c.exceptionHandler = { [weak self] _, e in self?.log(p.id, "✕ " + (e?.toString() ?? "")) }
        weak var mod: Mod? = m
        weak var host = self
        // blocks are passed as objects: JavaScriptCore turns them into functions
        func add(_ name: String, _ f: AnyObject, to o: JSValue? = nil) { (o ?? kb).setObject(f, forKeyedSubscript: name as NSString) }
        func object(_ name: String) -> JSValue { let o = JSValue(newObjectIn: c)!; kb.setObject(o, forKeyedSubscript: name as NSString); return o }

        // text
        let commit: @convention(block) (JSValue) -> Void = { v in host?.model.insert(v.toString()); host?.model.contextChanged() }
        let deleteBefore: @convention(block) (JSValue) -> Void = { v in host?.model.remove(min(2000, max(0, v.isNumber ? Int(v.toInt32()) : 1))) }
        let textBefore: @convention(block) (JSValue) -> String = { v in
            guard mod?.can("read_text") == true, let m = host?.model, !m.secure else { return "" }
            return String((m.proxy?.documentContextBeforeInput ?? "").suffix(v.isNumber ? max(0, Int(v.toInt32())) : 1000))
        }
        let textAfter: @convention(block) (JSValue) -> String = { v in
            guard mod?.can("read_text") == true, let m = host?.model, !m.secure else { return "" }
            return String((m.proxy?.documentContextAfterInput ?? "").prefix(v.isNumber ? max(0, Int(v.toInt32())) : 1000))
        }
        let selected: @convention(block) () -> String = { mod?.can("read_text") == true ? host?.model.proxy?.selectedText ?? "" : "" }
        let language: @convention(block) () -> String = { host?.model.language.id ?? "" }
        let setLanguage: @convention(block) (String) -> Void = { id in host?.model.selectLanguage(id) }
        let pressKey: @convention(block) (String) -> Void = { k in
            switch k.lowercased() {
            case "backspace", "del": host?.model.canvasDelete(count: 1)
            case "space": host?.model.insert(" ")
            default: host?.model.editKey(k.lowercased())
            }
        }
        add("commit", unsafeBitCast(commit, to: AnyObject.self)); add("insert", unsafeBitCast(commit, to: AnyObject.self)); add("deleteBefore", unsafeBitCast(deleteBefore, to: AnyObject.self)); add("textBefore", unsafeBitCast(textBefore, to: AnyObject.self)); add("textAfter", unsafeBitCast(textAfter, to: AnyObject.self))
        add("selectedText", unsafeBitCast(selected, to: AnyObject.self)); add("replaceSelection", unsafeBitCast(commit, to: AnyObject.self)); add("language", unsafeBitCast(language, to: AnyObject.self)); add("setLanguage", unsafeBitCast(setLanguage, to: AnyObject.self)); add("pressKey", unsafeBitCast(pressKey, to: AnyObject.self)); add("key", unsafeBitCast(pressKey, to: AnyObject.self))

        // clipboard and storage
        let clipboard: @convention(block) () -> [String] = { mod?.can("clipboard") == true ? Array((host?.model.clips ?? []).prefix(20)) : [] }
        let copy: @convention(block) (String) -> Void = { t in if host?.model.fullAccess == true { UIPasteboard.general.string = t } }
        add("clipboard", unsafeBitCast(clipboard, to: AnyObject.self)); add("copy", unsafeBitCast(copy, to: AnyObject.self))
        let storage = object("storage"), prefix = "mod.\(p.id)."
        let read: @convention(block) (String) -> Any = { k in
            if let v = AppGroup.defaults.string(forKey: prefix + k) { return v }
            return NSNull()
        }
        let write: @convention(block) (String, String) -> Void = { k, v in if v.utf8.count < 500_000 { AppGroup.defaults.set(v, forKey: prefix + k) } }
        let drop: @convention(block) (String) -> Void = { k in AppGroup.defaults.removeObject(forKey: prefix + k) }
        add("get", unsafeBitCast(read, to: AnyObject.self), to: storage); add("set", unsafeBitCast(write, to: AnyObject.self), to: storage); add("remove", unsafeBitCast(drop, to: AnyObject.self), to: storage)

        // options
        let configF: @convention(block) (JSValue) -> Any = { v in
            let all = host?.config(p) ?? [:]
            guard v.isString else { return all }
            return all[v.toString()] ?? NSNull()
        }
        let setConfigs: @convention(block) (JSValue) -> Void = { v in
            guard let map = v.toDictionary() as? JSONMap else { return }
            host?.model.store.edit { s in for (k, x) in map { s.pluginConfig[p.id, default: [:]][k] = Self.string(x) } }
        }
        add("config", unsafeBitCast(configF, to: AnyObject.self)); add("setConfigs", unsafeBitCast(setConfigs, to: AnyObject.self))

        // interface
        let on: @convention(block) (String, JSValue) -> Void = { e, f in mod?.handlers[e, default: []].append(f) }
        let refresh: @convention(block) () -> Void = { DispatchQueue.main.async { host?.version += 1 } }
        let status: @convention(block) (String) -> Void = { t in host?.model.flash(L10n.plugin(t)) }
        let addPanel: @convention(block) (JSValue) -> Void = { o in
            guard let id = o.forProperty("id")?.toString(), let f = o.forProperty("render"), f.isObject else { return }
            mod?.panels.append(ScriptPanel(id: p.id + "/" + id, title: L10n.plugin(o.forProperty("title")?.toString() ?? p.name), icon: o.forProperty("icon")?.toString() ?? p.icon, render: f))
        }
        let addButton: @convention(block) (JSValue) -> Void = { o in
            guard let id = o.forProperty("id")?.toString(), let f = o.forProperty("onClick"), f.isObject else { return }
            mod?.buttons.append((ScriptButton(id: p.id + ":" + id, title: L10n.plugin(o.forProperty("title")?.toString() ?? id), icon: o.forProperty("icon")?.toString() ?? "🧩"), f))
        }
        let openPanel: @convention(block) () -> Void = { host?.model.panel = .plugins }
        let closePanel: @convention(block) () -> Void = { host?.model.closeBox() }
        let prompt: @convention(block) (JSValue, JSValue) -> Void = { o, f in
            host?.model.scriptPrompt = (L10n.plugin(o.forProperty("title")?.isString == true ? o.forProperty("title").toString() : p.title),
                                        L10n.plugin(o.forProperty("hint")?.isString == true ? o.forProperty("hint").toString() : ""), { t in
                var answer: Any = NSNull()
                if let t = t { answer = t }
                f.call(withArguments: [answer])
                host?.version += 1
                host?.model.panel = .plugins
            })
            host?.model.search(.script)
        }
        let none: @convention(block) (JSValue) -> Void = { _ in }
        let supports: @convention(block) (String) -> Bool = { ["pointer", "overlay", "speak", "tone", "sparks"].contains($0) }
        let size: @convention(block) () -> [String: Any] = { let b = host?.model.controller?.canvas.bounds ?? .zero; return ["width": b.width, "height": b.height] }
        add("on", unsafeBitCast(on, to: AnyObject.self)); add("refresh", unsafeBitCast(refresh, to: AnyObject.self)); add("status", unsafeBitCast(status, to: AnyObject.self)); add("toast", unsafeBitCast(status, to: AnyObject.self)); add("addPanel", unsafeBitCast(addPanel, to: AnyObject.self)); add("addButton", unsafeBitCast(addButton, to: AnyObject.self)); add("addCommand", unsafeBitCast(none, to: AnyObject.self))
        add("openPanel", unsafeBitCast(openPanel, to: AnyObject.self)); add("closePanel", unsafeBitCast(closePanel, to: AnyObject.self)); add("prompt", unsafeBitCast(prompt, to: AnyObject.self)); add("supports", unsafeBitCast(supports, to: AnyObject.self)); add("keyboardSize", unsafeBitCast(size, to: AnyObject.self))
        add("postEffect", unsafeBitCast(none, to: AnyObject.self)); add("keyboardEffect", unsafeBitCast(none, to: AnyObject.self))

        // drawing over the keys
        let overlay: @convention(block) (JSValue) -> Void = { v in
            mod?.overlay = v.toArray() as? [JSONMap] ?? []
            host?.model.controller?.setOverlay(host?.mods.flatMap(\.overlay) ?? [])
        }
        let capture: @convention(block) (Bool) -> Void = { on in
            guard on else { host?.model.controller?.canvas.capture = nil; return }
            host?.model.controller?.canvas.capture = { (type: String, pt: CGPoint) in
                let size = host?.model.controller?.canvas.bounds.size ?? .zero
                // the ✕ corner always gives the keyboard back
                let quit = type == "down" && pt.x > size.width - 44 && pt.y < 44
                if quit { host?.model.controller?.canvas.capture = nil }
                if let m = mod { host?.call(m, "touch", [["type": quit ? "cancel" : type, "x": pt.x, "y": pt.y] as JSONMap]) }
            }
        }
        add("overlay", unsafeBitCast(overlay, to: AnyObject.self)); add("captureTouches", unsafeBitCast(capture, to: AnyObject.self))
        let particles = object("particles")
        let setP: @convention(block) (String, JSValue) -> Void = { _, o in
            guard o.forProperty("emitOnTouch")?.toInt32() ?? 0 > 0 else { return }
            host?.model.controller?.sparks = RGBA(hex: o.forProperty("color")?.toString() ?? "") ?? RGBA(0xFFFFB74D)
        }
        let removeP: @convention(block) (String) -> Void = { _ in host?.model.controller?.sparks = nil }
        let countP: @convention(block) (String) -> Int = { _ in 0 }
        add("set", unsafeBitCast(setP, to: AnyObject.self), to: particles); add("remove", unsafeBitCast(removeP, to: AnyObject.self), to: particles); add("count", unsafeBitCast(countP, to: AnyObject.self), to: particles); add("emit", unsafeBitCast(none, to: AnyObject.self), to: particles)

        // feedback and sound
        let haptic: @convention(block) (JSValue) -> Void = { _ in host?.model.canvasTick() }
        let speak: @convention(block) (String) -> Void = { t in
            let u = AVSpeechUtterance(string: L10n.plugin(t))
            u.voice = AVSpeechSynthesisVoice(language: host?.model.language.locale ?? "it-IT")
            host?.speaker.speak(u)
        }
        let hush: @convention(block) () -> Void = { _ = host?.speaker.stopSpeaking(at: .immediate) }
        let tone: @convention(block) (Double, Double, JSValue) -> Void = { hz, ms, o in
            if host?.tones == nil { host?.tones = ToneBox() }
            let opts = o.isObject ? o.toDictionary() as? JSONMap ?? [:] : [:]
            host?.tones?.play(hz, ms, opts["wave"] as? String ?? "sine", Float(number(opts["volume"]) ?? 0.5))
        }
        add("haptic", unsafeBitCast(haptic, to: AnyObject.self)); add("vibrate", unsafeBitCast(haptic, to: AnyObject.self)); add("speak", unsafeBitCast(speak, to: AnyObject.self)); add("stopSpeaking", unsafeBitCast(hush, to: AnyObject.self)); add("tone", unsafeBitCast(tone, to: AnyObject.self))

        // network, only with permission
        let http: @convention(block) (JSValue, JSValue) -> Void = { o, f in
            let map = o.toDictionary() as? JSONMap ?? [:]
            guard mod?.can("network") == true, host?.model.fullAccess == true, let url = map["url"] as? String, url.hasPrefix("https://") else {
                f.call(withArguments: ["network not allowed"]); return
            }
            Task { @MainActor in
                do {
                    let d = try await Net.data(url, method: (map["method"] as? String ?? "GET").uppercased(), headers: map["headers"] as? [String: String] ?? [:], body: (map["body"] as? String).map { Data($0.utf8) })
                    f.call(withArguments: [NSNull(), ["status": 200, "text": String(data: d, encoding: .utf8) ?? "", "body": String(data: d, encoding: .utf8) ?? ""] as JSONMap])
                } catch { f.call(withArguments: [error.localizedDescription]) }
            }
        }
        let ai: @convention(block) (JSValue, JSValue) -> Void = { o, f in
            guard mod?.can("ai") == true || mod?.can("network") == true, let m = host?.model, m.fullAccess else { f.call(withArguments: ["ai not allowed"]); return }
            let prompt = o.forProperty("prompt")?.toString() ?? "", text = o.forProperty("text")?.isString == true ? o.forProperty("text").toString() ?? "" : ""
            Task { @MainActor in
                do { f.call(withArguments: [NSNull(), try await AI.run(.custom, text: text, instruction: prompt, settings: m.s, language: m.language.base).0]) }
                catch { f.call(withArguments: [error.localizedDescription]) }
            }
        }
        let translate: @convention(block) (String, String, JSValue) -> Void = { t, to, f in
            guard mod?.can("network") == true, host?.model.fullAccess == true else { f.call(withArguments: ["network not allowed"]); return }
            Task { @MainActor in
                do { f.call(withArguments: [NSNull(), try await Translator.translate(t, to: to)]) } catch { f.call(withArguments: [error.localizedDescription]) }
            }
        }
        let logF: @convention(block) (JSValue) -> Void = { v in host?.log(p.id, v.toString()) }
        let asset: @convention(block) (String) -> Any = { path in
            if let d = p.files[path], let t = String(data: d, encoding: .utf8) { return t }
            return NSNull()
        }
        add("http", unsafeBitCast(http, to: AnyObject.self)); add("ai", unsafeBitCast(ai, to: AnyObject.self)); add("translate", unsafeBitCast(translate, to: AnyObject.self)); add("log", unsafeBitCast(logF, to: AnyObject.self)); add("asset", unsafeBitCast(asset, to: AnyObject.self))
        c.setObject(kb, forKeyedSubscript: "kb" as NSString)

        // timers
        func timer(_ repeats: Bool) -> @convention(block) (JSValue, Double) -> Int {
            { f, ms in
                guard let h = host, let m = mod, m.timers.count < 64 else { return 0 }
                let id = h.nextTimer
                h.nextTimer += 1
                m.timers[id] = Timer.scheduledTimer(withTimeInterval: max(0.016, (ms.isFinite ? ms : 0) / 1000), repeats: repeats) { _ in
                    if !repeats { mod?.timers[id] = nil }
                    f.call(withArguments: [])
                }
                return id
            }
        }
        let clear: @convention(block) (JSValue) -> Void = { v in let id = Int(v.toInt32()); mod?.timers[id]?.invalidate(); mod?.timers[id] = nil }
        let clearBlock = unsafeBitCast(clear, to: AnyObject.self)
        let once = timer(false), often = timer(true)
        c.setObject(unsafeBitCast(once, to: AnyObject.self), forKeyedSubscript: "setTimeout" as NSString)
        c.setObject(unsafeBitCast(often, to: AnyObject.self), forKeyedSubscript: "setInterval" as NSString)
        c.setObject(clearBlock, forKeyedSubscript: "clearTimeout" as NSString)
        c.setObject(clearBlock, forKeyedSubscript: "clearInterval" as NSString)

        mods.append(m)          // handlers registered while the script runs may already need it
        defer { mods.removeAll { $0 === m } }
        c.evaluateScript(Self.prelude)
        c.evaluateScript(source, withSourceURL: URL(string: p.id + ".js"))
        return m
    }

    private func log(_ id: String, _ line: String) {
        let key = "modlog." + id
        let old = AppGroup.defaults.stringArray(forKey: key) ?? []
        AppGroup.defaults.set(Array((old + [line]).suffix(40)), forKey: key)
    }

    private static let prelude = """
    (function () {
      var storage = kb.storage, read = storage.get, write = storage.set;
      storage.get = function (k, d) { var r = read(k); return r === null || r === undefined ? d : JSON.parse(r); };
      storage.set = function (k, v) { write(k, JSON.stringify(v)); };
      function later(f) { return new Promise(f); }
      function done(res, rej) { return function (e, r) { if (e) rej(new Error(e)); else res(r); }; }
      kb.fetch = function (url, o) { var q = {}; o = o || {}; for (var k in o) q[k] = o[k]; q.url = url; return later(function (a, b) { kb.http(q, done(a, b)); }); };
      kb.ask = function (p, t) { return later(function (a, b) { kb.ai({ prompt: p, text: t || "" }, done(a, b)); }); };
      kb.translateAsync = function (t, to) { return later(function (a, b) { kb.translate(t, to, done(a, b)); }); };
      kb.sleep = function (ms) { return later(function (a) { setTimeout(a, ms || 0); }); };
      kb.input = function (o) { return later(function (a) { kb.prompt(o || {}, a); }); };
      var cache = {};
      kb.require = function (name) {
        var path = String(name).replace(/^\\.\\//, "");
        var tries = [path, path + ".js", path + "/index.js", path + ".json"];
        for (var i = 0; i < tries.length; i++) {
          var p = tries[i];
          if (cache[p]) return cache[p].exports;
          var src = kb.asset(p);
          if (typeof src !== "string") continue;
          var m = cache[p] = { exports: {} };
          if (/\\.json$/.test(p)) m.exports = JSON.parse(src);
          else new Function("module", "exports", "require", "kb", src)(m, m.exports, kb.require, kb);
          return m.exports;
        }
        throw new Error("require: no file " + name);
      };
      this.console = { log: kb.log, warn: kb.log, error: kb.log };
    }).call(this);
    """
}

/// Small synthesizer for kb.tone.
private final class ToneBox {
    private let engine = AVAudioEngine()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 22050, channels: 1)!
    private var nodes: [AVAudioPlayerNode] = []
    private var turn = 0

    init() {
        try? AVAudioSession.sharedInstance().setCategory(.ambient)
        for _ in 0..<4 { let n = AVAudioPlayerNode(); engine.attach(n); engine.connect(n, to: engine.mainMixerNode, format: format); nodes.append(n) }
        try? engine.start()
    }
    func play(_ hz: Double, _ ms: Double, _ wave: String, _ volume: Float) {
        guard engine.isRunning, hz > 20, hz < 9000 else { return }
        let n = AVAudioFrameCount(22050 * min(3000, max(20, ms)) / 1000)
        guard let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: n), let out = b.floatChannelData?[0] else { return }
        b.frameLength = n
        for i in 0..<Int(n) {
            let ph = (Double(i) * hz / 22050).truncatingRemainder(dividingBy: 1)
            let v: Double
            switch wave {
            case "square": v = ph < 0.5 ? 0.5 : -0.5
            case "saw": v = 2 * ph - 1
            case "triangle": v = 4 * abs(ph - 0.5) - 1
            default: v = sin(2 * .pi * ph)
            }
            let env = min(1, Double(i) / 120) * pow(1 - Double(i) / Double(n), 1.6)
            out[i] = Float(v * env) * volume * 0.6
        }
        turn = (turn + 1) % nodes.count
        nodes[turn].scheduleBuffer(b, at: nil, options: .interrupts)
        nodes[turn].play()
    }
}

/// Shapes and text drawn by mods above the keys.
final class OverlayView: UIView {
    var items: [JSONMap] = [] { didSet { setNeedsDisplay() } }
    override init(frame: CGRect) { super.init(frame: frame); isOpaque = false; backgroundColor = .clear; isUserInteractionEnabled = false }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
    override func draw(_ rect: CGRect) {
        guard let g = UIGraphicsGetCurrentContext() else { return }
        OverlayView.paint(g, items)
    }
    static func paint(_ g: CGContext, _ items: [JSONMap]) {
        for o in items {
            let c = (o["color"] as? String).flatMap(RGBA.init(hex:)) ?? .white
            let x = number(o["x"]) ?? 0, y = number(o["y"]) ?? 0, w = number(o["w"] ?? o["width"]) ?? 0, h = number(o["h"] ?? o["height"]) ?? 0
            g.setFillColor(c.cg)
            g.setStrokeColor(c.cg)
            switch o["type"] as? String ?? "" {
            case "path", "line":
                let pts = (o["points"] as? [[NSNumber]] ?? []).filter { $0.count > 1 }.map { CGPoint(x: $0[0].doubleValue, y: $0[1].doubleValue) }
                guard pts.count > 1 else { continue }
                g.setLineWidth(max(0.5, number(o["width"]) ?? 3)); g.setLineCap(.round); g.setLineJoin(.round)
                g.addLines(between: pts); g.strokePath()
            case "rect": g.addPath(UIBezierPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: number(o["radius"]) ?? 0).cgPath); g.fillPath()
            case "circle": let r = number(o["r"] ?? o["radius"]) ?? 8; g.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
            case "text": (L10n.plugin(o["text"] as? String ?? "") as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [.font: UIFont.systemFont(ofSize: number(o["size"]) ?? 14, weight: .semibold), .foregroundColor: c.ui])
            default: break
            }
        }
    }
}

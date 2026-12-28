import Foundation
import UIKit

typealias JSONMap = [String: Any]

func deepMerge(_ a: JSONMap, _ b: JSONMap) -> JSONMap {
    a.merging(b) { old, new in
        if let x = old as? JSONMap, let y = new as? JSONMap, x["pattern"] == nil, y["pattern"] == nil, y["colors"] == nil || x["colors"] == nil { return deepMerge(x, y) }
        return new
    }
}

func number(_ v: Any?) -> CGFloat? {
    if let n = v as? NSNumber { return CGFloat(n.doubleValue) }
    if let s = v as? String, let d = Double(s) { return CGFloat(d) }
    return nil
}

/// Solid colour, gradient or tiled pattern.
enum Fill: Hashable {
    case solid(RGBA)
    case gradient([RGBA], angle: CGFloat, radial: Bool)
    case pattern(String, [RGBA], cell: CGFloat, seed: Int)

    init?(_ v: Any?, _ vars: [String: RGBA]) {
        if let s = v as? String, let c = Fill.color(s, vars) { self = .solid(c); return }
        guard let o = v as? JSONMap else { return nil }
        let cs = (o["colors"] as? [String] ?? []).compactMap { Fill.color($0, vars) }
        guard !cs.isEmpty else { return nil }
        if let kind = o["pattern"] as? String {
            self = .pattern(kind, cs, cell: number(o["cell"]) ?? 3, seed: Int(number(o["seed"]) ?? 0))
        } else {
            self = cs.count == 1 ? .solid(cs[0]) : .gradient(cs, angle: number(o["angle"]) ?? 90, radial: (o["type"] as? String) == "radial" || (o["radial"] as? Bool) == true)
        }
    }

    /// "#RRGGBB" or "$name", "$name@40%", "$name+15%".
    static func color(_ s: String, _ vars: [String: RGBA]) -> RGBA? {
        guard s.hasPrefix("$") else { return RGBA(hex: s) }
        let name = s.dropFirst().prefix { $0.isLetter || $0.isNumber || $0 == "_" }
        guard var c = vars[String(name)] else { return nil }
        var rest = s.dropFirst(name.count + 1)
        while let op = rest.first {
            rest = rest.dropFirst()
            let num = rest.prefix { $0.isNumber || $0 == "." }
            rest = rest.dropFirst(num.count)
            let percent = rest.first == "%"
            if percent { rest = rest.dropFirst() }
            guard let d = Double(num) else { return c }
            let k = CGFloat(percent ? d / 100 : d)
            switch op {
            case "@": c = c.alpha(c.a * min(1, k))
            case "+": c = c.mix(RGBA.white.alpha(c.a), k)
            case "-": c = c.mix(RGBA.black.alpha(c.a), k)
            default: return c
            }
        }
        return c
    }

    var main: RGBA {
        switch self {
        case .solid(let c): return c
        case .gradient(let c, _, _), .pattern(_, let c, _, _): return c[0]
        }
    }
}

struct Glass: Hashable { var highlight: CGFloat = 0.7, rim: CGFloat = 0.7, frost: CGFloat = 0, tint: RGBA? }

/// One key style; nil means "inherit" (Skins.kt, KeyStyle).
struct KeyStyle: Hashable {
    var material: String?
    var fill, pressedFill, border, activeFill: Fill?
    var text, pressedText, activeText, shadowColor, glow, textGlow, textShadow, hintColor, iconColor: RGBA?
    var borderWidth, radius, pressedRadius, shadow, shadowY, fontScale, pressScale, inset, bevel: CGFloat?
    var shape, press, font, label, borderStyle, shapePreset: String?
    var fontWeight: Int?
    var italic, hideHint: Bool?
    var glass: Glass?

    init(_ o: JSONMap, _ vars: [String: RGBA]) {
        func c(_ k: String) -> RGBA? { (o[k] as? String).flatMap { Fill.color($0, vars) } }
        material = (o["material"] as? String)?.lowercased()
        fill = Fill(o["background"], vars); pressedFill = Fill(o["pressedBackground"], vars)
        border = Fill(o["border"], vars); activeFill = Fill(o["activeBackground"] ?? o["activeFill"], vars)
        text = c("text"); pressedText = c("pressedText"); activeText = c("activeText"); shadowColor = c("shadowColor")
        glow = c("glow"); textGlow = c("textGlow"); textShadow = c("textShadow"); hintColor = c("hintColor"); iconColor = c("iconColor")
        borderWidth = number(o["borderWidth"]); radius = number(o["radius"]); pressedRadius = number(o["pressedRadius"])
        shadow = number(o["shadow"]); shadowY = number(o["shadowY"]); fontScale = number(o["fontScale"])
        pressScale = number(o["pressScale"]); inset = number(o["inset"]); bevel = number(o["bevel"])
        shape = (o["shape"] as? String)?.lowercased(); press = (o["press"] as? String)?.lowercased()
        font = o["font"] as? String; label = o["label"] as? String
        borderStyle = (o["borderStyle"] as? String)?.lowercased(); shapePreset = (o["shapePreset"] as? String)?.uppercased()
        fontWeight = number(o["fontWeight"]).map { Int($0) }
        italic = o["italic"] as? Bool; hideHint = o["hideHint"] as? Bool
        if let g = o["glass"] as? JSONMap {
            glass = Glass(highlight: number(g["highlight"]) ?? 0.7, rim: number(g["rim"]) ?? 0.7, frost: number(g["frost"]) ?? 0,
                          tint: (g["tint"] as? String).flatMap { Fill.color($0, vars) })
        }
    }

    /// Fields of this style on top of `b`.
    func over(_ b: KeyStyle) -> KeyStyle {
        var n = b
        func put<V>(_ path: WritableKeyPath<KeyStyle, V?>) { if let v = self[keyPath: path] { n[keyPath: path] = v } }
        put(\.material); put(\.fill); put(\.pressedFill); put(\.border); put(\.activeFill)
        put(\.text); put(\.pressedText); put(\.activeText); put(\.shadowColor); put(\.glow); put(\.textGlow); put(\.textShadow)
        put(\.hintColor); put(\.iconColor); put(\.borderWidth); put(\.radius); put(\.pressedRadius); put(\.shadow); put(\.shadowY)
        put(\.fontScale); put(\.pressScale); put(\.inset); put(\.bevel); put(\.shape); put(\.press); put(\.font); put(\.label)
        put(\.borderStyle); put(\.shapePreset); put(\.fontWeight); put(\.italic); put(\.hideHint); put(\.glass)
        return n
    }
}

struct Orb: Hashable { var color: RGBA, x: CGFloat, y: CGFloat, r: CGFloat }

/// A theme from Assets/plugins or an imported plugin, resolved for light or dark and the chosen options.
struct Skin {
    var background: Fill?
    var blurTint: RGBA?
    var usesBlur = false
    var orbs: [Orb] = []
    var trail: RGBA?
    var corner: CGFloat?
    var font: String?
    var colors = ColorOverrides()
    var styles: [String: KeyStyle] = [:]
    var multi: [String: [String]] = [:]      // "key:a,s,d" selectors by letter
    var popup, chips, buttons, panel: KeyStyle?

    init(_ source: JSONMap, dark: Bool, options: [String: String]) {
        var o = source
        for opt in source["options"] as? [JSONMap] ?? [] {
            guard let id = opt["id"] as? String else { continue }
            let type = opt["type"] as? String ?? "toggle"
            if type == "toggle" {
                let on = options[id].map { $0 == "true" } ?? (opt["default"] as? Bool ?? false)
                if let patch = opt[on ? "on" : "off"] as? JSONMap { o = deepMerge(o, patch) }
            } else if type == "choice" {
                let pick = options[id] ?? opt["default"] as? String
                let choice = (opt["choices"] as? [JSONMap] ?? []).first { $0["id"] as? String == pick }
                if let patch = choice?["patch"] as? JSONMap { o = deepMerge(o, patch) }
            }
        }
        if dark, let night = o["dark"] as? JSONMap { o = deepMerge(o, night) }
        if !dark, let day = o["light"] as? JSONMap { o = deepMerge(o, day) }

        var vars: [String: RGBA] = [:]
        for _ in 0..<2 { for (k, v) in o["vars"] as? JSONMap ?? [:] { if let s = v as? String, let c = Fill.color(s, vars) { vars[k] = c } } }

        let kb = o["keyboard"] as? JSONMap ?? [:]
        background = Fill(kb["background"], vars)
        blurTint = (kb["blurTint"] as? String).flatMap { Fill.color($0, vars) }
        usesBlur = (number(kb["windowBlur"]) ?? 0) > 0
        trail = (kb["trail"] as? String).flatMap { Fill.color($0, vars) }
        corner = number(kb["corner"])
        font = (kb["font"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        orbs = (kb["orbs"] as? [JSONMap] ?? []).compactMap { b in
            (b["color"] as? String).flatMap { Fill.color($0, vars) }.map {
                Orb(color: $0, x: number(b["x"]) ?? 0.5, y: number(b["y"]) ?? 0.5, r: number(b["r"]) ?? 0.35)
            }
        }
        let c = o["colors"] as? JSONMap ?? [:]
        func col(_ k: String) -> String { (c[k] as? String).flatMap { Fill.color($0, vars) }?.hex ?? "" }
        colors = ColorOverrides(background: col("background"), key: col("key"), keyText: col("keyText"), func: col("func"),
                                funcText: col("funcText"), accent: col("accent"), accentText: col("accentText"))
        for (sel, v) in o["keys"] as? JSONMap ?? [:] {
            guard let m = v as? JSONMap else { continue }
            styles[sel.lowercased()] = KeyStyle(m, vars)
            if sel.hasPrefix("key:"), sel.contains(",") {
                for part in sel.dropFirst(4).split(separator: ",") { multi[part.lowercased(), default: []].append(sel.lowercased()) }
            }
        }
        func part(_ k: String) -> KeyStyle? { (o[k] as? JSONMap).map { KeyStyle($0, vars) } }
        popup = part("popup"); chips = part("chips"); buttons = part("buttons"); panel = part("panel")
    }

    func style(for key: KeyModel, row: Int) -> KeyStyle? {
        var chain = ["*"]
        let l = key.label.lowercased()
        switch key.kind {
        case .character:
            chain.append("letter")
            if l.count == 1, let ch = l.first { if ch.isNumber { chain.append("digit") } else if !ch.isLetter { chain.append("punct") } }
        case .space, .enter: break
        default: chain.append("func")
        }
        chain.append("row:\(row)")
        switch key.kind {
        case .shift: chain.append("shift")
        case .backspace: chain.append("backspace")
        case .mode, .page: chain.append("mode")
        case .globe: chain.append("globe")
        case .emoji: chain.append("emoji")
        case .space: chain.append("space")
        case .enter: chain.append("enter")
        case .character: chain += (multi[l] ?? []) + ["key:" + l]
        case .spacer: return nil
        }
        return chain.compactMap { styles[$0] }.reduce(nil) { acc, s in acc.map { s.over($0) } ?? s }
    }
}

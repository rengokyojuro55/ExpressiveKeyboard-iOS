import SwiftUI
import UIKit

/// Everything the drawing code needs, resolved once per settings change.
struct Theme {
    let settings: KBSettings
    let dark: Bool
    let scheme: Scheme
    let palette: Palette
    let skin: Skin?
    let font: String
    /// Changes with every new theme, so views can tell whether they must draw again.
    let stamp: Int
    private static var made = 0

    static func make(_ s: KBSettings, systemDark: Bool) -> Theme {
        let dark = s.themeMode == "SYSTEM" ? systemDark : s.themeMode != "LIGHT"
        let scheme = Scheme.make(seed: RGBA(hex: s.seed) ?? RGBA(0xFF6750A4), dark: dark, amoled: s.themeMode == "AMOLED")
        let skin = s.skin.isEmpty ? nil : PluginStore.shared.byId(s.skin)?.skin.map { Skin($0, dark: dark, options: s.skinOptions[s.skin] ?? [:]) }
        let colors = (skin?.colors ?? ColorOverrides()).over(s.colors)
        made += 1
        return Theme(settings: s, dark: dark, scheme: scheme, palette: Palette.make(scheme, colors, opacity: CGFloat(s.keyOpacity)), skin: skin,
                     font: skin?.font.map(Theme.skinFont) ?? s.font, stamp: made)
    }

    private static func skinFont(_ f: String) -> String {
        switch f.lowercased() {
        case "sans", "system": return "SYSTEM"
        case "nothing": return "MATRIX"
        case "nothing_sc": return "MATRIX_SC"
        default: return f.uppercased()
        }
    }

    var accentShape: String { settings.shapeAmount == "NONE" ? "CIRCLE" : settings.shape }
    var decorShape: String { settings.shapeAmount == "FULL" ? settings.shape : "CIRCLE" }
    /// The system blur shows through themes that ask for it.
    var translucent: Bool { skin?.usesBlur == true && settings.bgImage == 0 }
    var corner: CGFloat { skin?.corner ?? 28 }

    func uiFont(_ size: CGFloat, _ weight: Int? = nil, name: String? = nil, italic: Bool = false) -> UIFont {
        Fonts.font(name.map(Theme.skinFont) ?? font, size: size, weight: weight ?? settings.fontWeight, italic: italic)
    }
    func swiftFont(_ size: CGFloat, _ weight: Int? = nil) -> Font { Font(uiFont(size, weight)) }

    /// Base colours of a key: rest and pressed.
    func keyColors(_ k: KeyKind, shiftOn: Bool) -> (bg: RGBA, fg: RGBA, pressedBg: RGBA, pressedFg: RGBA) {
        let p = palette
        var v: (bg: RGBA, fg: RGBA, pressedBg: RGBA, pressedFg: RGBA)
        switch k {
        case .shift: v = shiftOn ? (p.accent, p.onAccent, p.accentSoft, p.onAccentSoft) : (p.accentSoft, p.onAccentSoft, p.accent, p.onAccent)
        case .backspace: v = (p.function, p.onFunction, p.accent, p.onAccent)
        case .space: v = (p.function, p.onFunction, p.accentSoft, p.onAccentSoft)
        case .enter: v = (p.accent, p.onAccent, p.accent.mix(p.onAccent, 0.18), p.onAccent)
        case .spacer: v = (.clear, .clear, .clear, .clear)
        default: v = (p.letter, p.onLetter, p.accent, p.onAccent)
        }
        if !settings.keyPlates, k != .enter, !(k == .shift && shiftOn) { v.bg = .clear }
        return v
    }
}

/// Repeating tiles for "pattern" fills.
enum PatternTiles {
    private static var cache: [Fill: UIImage] = [:]

    static func image(_ f: Fill) -> UIImage? {
        guard case let .pattern(kind, cs, cell, seed) = f else { return nil }
        if let hit = cache[f] { return hit }
        var rnd = Seeded(state: UInt64(bitPattern: Int64(seed)) &* 6364136223846793005 &+ 1442695040888963407)
        let c1 = cs.count > 1 ? cs[1] : cs[0].shade(0.82)
        func tile(_ w: CGFloat, _ h: CGFloat, _ draw: (CGContext) -> Void) -> UIImage {
            UIGraphicsImageRenderer(size: CGSize(width: w, height: h)).image { r in
                r.cgContext.setShouldAntialias(kind == "dots" || kind == "hex")
                draw(r.cgContext)
            }
        }
        func cells(_ n: Int, _ color: (Int, Int) -> RGBA) -> UIImage {
            tile(CGFloat(n) * cell, CGFloat(n) * cell) { g in
                for y in 0..<n { for x in 0..<n { g.setFillColor(color(x, y).cg); g.fill(CGRect(x: CGFloat(x) * cell, y: CGFloat(y) * cell, width: cell, height: cell)) } }
            }
        }
        let img: UIImage
        switch kind {
        case "dots":
            img = tile(cell, cell) { g in
                g.setFillColor(cs[0].cg); g.fill(CGRect(x: 0, y: 0, width: cell, height: cell))
                g.setFillColor(c1.cg); g.fillEllipse(in: CGRect(x: cell * 0.33, y: cell * 0.33, width: cell * 0.34, height: cell * 0.34))
            }
        case "grid":
            img = tile(cell, cell) { g in
                g.setFillColor(cs[0].cg); g.fill(CGRect(x: 0, y: 0, width: cell, height: cell))
                g.setFillColor(c1.cg); g.fill(CGRect(x: 0, y: 0, width: cell, height: 1)); g.fill(CGRect(x: 0, y: 0, width: 1, height: cell))
            }
        case "checker": img = cells(2) { x, y in (x + y) % 2 == 0 ? cs[0] : c1 }
        case "stripes":
            let n = max(2, cs.count)
            img = tile(cell * CGFloat(n), cell * CGFloat(n)) { g in
                for y in 0..<Int(cell) * n { for x in 0..<Int(cell) * n {
                    let band = Int(CGFloat(x + y) / cell) % n
                    g.setFillColor((cs.count > 1 ? cs[band] : band == 0 ? cs[0] : c1).cg); g.fill(CGRect(x: x, y: y, width: 1, height: 1))
                } }
            }
        case "planks":
            img = cells(16) { x, y in
                let board = y / 4, base = cs[(board + seed) % cs.count]
                if y % 4 == 3 { return base.shade(0.62) }
                if rnd.next(9) == 0 { return base.shade(0.86) }
                return (x + board * 5) % 16 == 0 ? base.shade(0.7) : base
            }
        case "noise": img = cells(32) { _, _ in cs.count > 1 ? cs[rnd.next(cs.count)] : cs[0].shade(0.85 + CGFloat(rnd.next(100)) / 333) }
        default: img = cells(16) { _, _ in rnd.next(100) < 45 || cs.count == 1 ? cs[0] : cs[1 + rnd.next(cs.count - 1)] }
        }
        cache[f] = img
        return img
    }

    private struct Seeded {
        var state: UInt64
        mutating func next(_ n: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(n))
        }
    }
}

extension CGContext {
    /// Fills a path with any theme fill.
    func fill(_ path: CGPath, with f: Fill, alpha: CGFloat = 1) {
        guard alpha > 0.001 else { return }
        saveGState()
        defer { restoreGState() }
        setAlpha(alpha)
        let r = path.boundingBox
        switch f {
        case .solid(let c):
            addPath(path); setFillColor(c.cg); fillPath()
        case .gradient(let cs, let angle, let radial):
            addPath(path); clip()
            guard let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: cs.map(\.cg) as CFArray, locations: nil) else { return }
            if radial {
                drawRadialGradient(g, startCenter: CGPoint(x: r.midX, y: r.midY), startRadius: 0, endCenter: CGPoint(x: r.midX, y: r.midY),
                                   endRadius: max(r.width, r.height) / 2, options: .drawsAfterEndLocation)
            } else {
                let a = angle * .pi / 180, dx = cos(a), dy = sin(a), half = (abs(dx) * r.width + abs(dy) * r.height) / 2
                drawLinearGradient(g, start: CGPoint(x: r.midX - dx * half, y: r.midY - dy * half), end: CGPoint(x: r.midX + dx * half, y: r.midY + dy * half),
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
        case .pattern:
            addPath(path); clip()
            if let img = PatternTiles.image(f) { interpolationQuality = .none; UIColor(patternImage: img).setFill(); fill(r) }
        }
    }
}

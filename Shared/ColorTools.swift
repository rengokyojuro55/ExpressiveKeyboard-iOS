import SwiftUI
import UIKit

/// Colour as four components; easy to store, mix and compare.
struct RGBA: Hashable, Codable {
    var r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat = 1

    static let clear = RGBA(r: 0, g: 0, b: 0, a: 0)
    static let white = RGBA(r: 1, g: 1, b: 1)
    static let black = RGBA(r: 0, g: 0, b: 0)

    init(r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat = 1) { self.r = r; self.g = g; self.b = b; self.a = a }

    init(_ argb: UInt32) {
        self.init(r: CGFloat((argb >> 16) & 255) / 255, g: CGFloat((argb >> 8) & 255) / 255,
                  b: CGFloat(argb & 255) / 255, a: CGFloat(argb >> 24) / 255)
    }

    /// "#RGB", "#RRGGBB" or Android's "#AARRGGBB".
    init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        guard s.hasPrefix("#") else {
            let names: [String: UInt32] = ["white": 0xFFFFFFFF, "black": 0xFF000000, "transparent": 0, "red": 0xFFFF0000,
                                           "green": 0xFF00FF00, "blue": 0xFF0000FF, "yellow": 0xFFFFFF00, "gray": 0xFF888888]
            guard let v = names[s.lowercased()] else { return nil }
            self.init(v); return
        }
        s.removeFirst()
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        if s.count == 6 { s = "FF" + s }
        guard s.count == 8, let v = UInt32(s, radix: 16) else { return nil }
        self.init(v)
    }

    init(_ color: UIColor) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        self.init(r: min(1, max(0, r)), g: min(1, max(0, g)), b: min(1, max(0, b)), a: a)
    }

    var hex: String {
        func h(_ v: CGFloat) -> String { String(format: "%02X", Int((min(1, max(0, v)) * 255).rounded())) }
        return "#" + h(a) + h(r) + h(g) + h(b)
    }
    var ui: UIColor { UIColor(red: r, green: g, blue: b, alpha: a) }
    var cg: CGColor { ui.cgColor }
    var color: Color { Color(ui) }

    func alpha(_ v: CGFloat) -> RGBA { RGBA(r: r, g: g, b: b, a: v) }
    func times(_ v: CGFloat) -> RGBA { RGBA(r: r, g: g, b: b, a: a * v) }
    func shade(_ k: CGFloat) -> RGBA { RGBA(r: min(1, r * k), g: min(1, g * k), b: min(1, b * k), a: a) }
    func mix(_ o: RGBA, _ t: CGFloat) -> RGBA {
        RGBA(r: r + (o.r - r) * t, g: g + (o.g - g) * t, b: b + (o.b - b) * t, a: a + (o.a - a) * t)
    }

    var luminance: CGFloat {
        func lin(_ c: CGFloat) -> CGFloat { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
    }
    /// Readable text colour on top of this one.
    var content: RGBA { luminance > 0.42 ? RGBA(0xFF1B1B1F) : RGBA(0xFFF5F5F7) }

    var hsl: (h: CGFloat, s: CGFloat, l: CGFloat) {
        let mx = max(r, g, b), mn = min(r, g, b), l = (mx + mn) / 2, d = mx - mn
        guard d > 0.0001 else { return (0, 0, l) }
        let s = d / (1 - abs(2 * l - 1))
        var h: CGFloat
        if mx == r { h = ((g - b) / d).truncatingRemainder(dividingBy: 6) } else if mx == g { h = (b - r) / d + 2 } else { h = (r - g) / d + 4 }
        h *= 60
        if h < 0 { h += 360 }
        return (h, s, l)
    }

    static func hsl(_ hue: CGFloat, _ sat: CGFloat, _ light: CGFloat) -> RGBA {
        let h = (hue.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        let s = min(1, max(0, sat)), l = min(1, max(0, light))
        let c = (1 - abs(2 * l - 1)) * s
        let x = c * (1 - abs((h / 60).truncatingRemainder(dividingBy: 2) - 1))
        let m = l - c / 2
        let t: (CGFloat, CGFloat, CGFloat)
        switch h {
        case ..<60: t = (c, x, 0)
        case ..<120: t = (x, c, 0)
        case ..<180: t = (0, c, x)
        case ..<240: t = (0, x, c)
        case ..<300: t = (x, 0, c)
        default: t = (c, 0, x)
        }
        return RGBA(r: t.0 + m, g: t.1 + m, b: t.2 + m)
    }
}

/// Material 3 colour roles built from one seed colour (same formulas as Theme.kt).
struct Scheme: Hashable {
    var primary, onPrimary, primaryContainer, onPrimaryContainer: RGBA
    var secondaryContainer, onSecondaryContainer: RGBA
    var tertiaryContainer, onTertiaryContainer: RGBA
    var background, onSurface, onSurfaceVariant, outlineVariant: RGBA
    var surfaceBright, surfaceContainer, surfaceContainerHigh, surfaceContainerHighest: RGBA

    static func make(seed: RGBA, dark: Bool, amoled: Bool = false) -> Scheme {
        var out = seed == .black ? mono(dark) : tonal(seed, dark)
        if amoled {
            out.background = .black
            out.surfaceContainer = .black
            out.surfaceContainerHigh = RGBA(0xFF1A1A20)
            out.surfaceContainerHighest = RGBA(0xFF24242C)
            out.surfaceBright = RGBA(0xFF26262E)
        }
        return out
    }

    private static func tonal(_ seed: RGBA, _ dark: Bool) -> Scheme {
        let v = seed.hsl
        let h = v.h, s = min(0.9, max(0.25, v.s)), th = h + 60, n: CGFloat = 0.10
        func t(_ h: CGFloat, _ s: CGFloat, _ l: CGFloat) -> RGBA { RGBA.hsl(h, s, l) }
        if dark {
            return Scheme(
                primary: t(h, s * 0.85, 0.80), onPrimary: t(h, s, 0.20),
                primaryContainer: t(h, s * 0.8, 0.30), onPrimaryContainer: t(h, s * 0.9, 0.90),
                secondaryContainer: t(h, s * 0.3, 0.28), onSecondaryContainer: t(h, s * 0.35, 0.90),
                tertiaryContainer: t(th, s * 0.45, 0.30), onTertiaryContainer: t(th, s * 0.5, 0.90),
                background: t(h, n, 0.065), onSurface: t(h, n, 0.90), onSurfaceVariant: t(h, n * 1.5, 0.80), outlineVariant: t(h, n, 0.30),
                surfaceBright: t(h, n, 0.235), surfaceContainer: t(h, n * 1.4, 0.12),
                surfaceContainerHigh: t(h, n * 1.4, 0.165), surfaceContainerHighest: t(h, n * 1.4, 0.21))
        }
        return Scheme(
            primary: t(h, s, 0.40), onPrimary: .white,
            primaryContainer: t(h, s * 0.95, 0.88), onPrimaryContainer: t(h, s, 0.12),
            secondaryContainer: t(h, s * 0.45, 0.88), onSecondaryContainer: t(h, s * 0.4, 0.12),
            tertiaryContainer: t(th, s * 0.6, 0.88), onTertiaryContainer: t(th, s * 0.6, 0.12),
            background: t(h, n, 0.975), onSurface: t(h, n, 0.11), onSurfaceVariant: t(h, n * 1.6, 0.30), outlineVariant: t(h, n, 0.80),
            surfaceBright: t(h, n, 0.985), surfaceContainer: t(h, n * 1.6, 0.935),
            surfaceContainerHigh: t(h, n * 1.6, 0.915), surfaceContainerHighest: t(h, n * 1.6, 0.895))
    }

    private static func mono(_ dark: Bool) -> Scheme {
        func c(_ light: UInt32, _ night: UInt32) -> RGBA { RGBA(dark ? night : light) }
        return Scheme(
            primary: c(0xFF000000, 0xFFFFFFFF), onPrimary: c(0xFFFFFFFF, 0xFF000000),
            primaryContainer: c(0xFFE4E4E4, 0xFF262626), onPrimaryContainer: c(0xFF000000, 0xFFFFFFFF),
            secondaryContainer: c(0xFFECECEC, 0xFF1E1E1E), onSecondaryContainer: c(0xFF000000, 0xFFF5F5F5),
            tertiaryContainer: c(0xFFE0E0E0, 0xFF2B2B2B), onTertiaryContainer: c(0xFF000000, 0xFFFFFFFF),
            background: c(0xFFFFFFFF, 0xFF000000), onSurface: c(0xFF000000, 0xFFFFFFFF),
            onSurfaceVariant: c(0xFF525252, 0xFFB0B0B0), outlineVariant: c(0xFFD6D6D6, 0xFF2A2A2A),
            surfaceBright: c(0xFFFFFFFF, 0xFF2A2A2A), surfaceContainer: c(0xFFEFEFEF, 0xFF141414),
            surfaceContainerHigh: c(0xFFE6E6E6, 0xFF1E1E1E), surfaceContainerHighest: c(0xFFDCDCDC, 0xFF282828))
    }
}

/// Key colours after the user's own choices (KeyPalette.kt).
struct Palette: Hashable {
    var background, letter, onLetter, function, onFunction, accent, onAccent, accentSoft, onAccentSoft, panel, outline, muted: RGBA

    static func make(_ cs: Scheme, _ c: ColorOverrides, opacity: CGFloat) -> Palette {
        func pick(_ hex: String, _ auto: RGBA) -> RGBA { hex.isEmpty ? auto : RGBA(hex: hex) ?? auto }
        let bg = pick(c.background, cs.surfaceContainer)
        let letter = pick(c.key, cs.surfaceBright)
        let onLetter = pick(c.keyText, c.key.isEmpty ? cs.onSurface : letter.content)
        let fn = pick(c.func, cs.secondaryContainer)
        let onFn = pick(c.funcText, c.func.isEmpty ? cs.onSecondaryContainer : fn.content)
        let accent = pick(c.accent, cs.primary)
        let onAccent = pick(c.accentText, c.accent.isEmpty ? cs.onPrimary : accent.content)
        let soft = c.accent.isEmpty ? cs.primaryContainer : accent.mix(bg, 0.62)
        let onSoft = c.accent.isEmpty ? cs.onPrimaryContainer : soft.content
        let panel = c.background.isEmpty ? cs.surfaceContainerHigh : bg.mix(letter, 0.35)
        return Palette(
            background: bg, letter: letter.times(opacity), onLetter: onLetter,
            function: fn.times(opacity), onFunction: onFn, accent: accent.times(opacity), onAccent: onAccent,
            accentSoft: soft.times(opacity), onAccentSoft: onSoft, panel: panel,
            outline: c.background.isEmpty && c.keyText.isEmpty ? cs.outlineVariant : onLetter.alpha(0.16),
            muted: c.key.isEmpty && c.keyText.isEmpty ? cs.onSurfaceVariant : onLetter.alpha(0.66))
    }
}

/// Colours that replace the automatic ones; empty string = automatic.
struct ColorOverrides: Codable, Hashable {
    var background = "", key = "", keyText = "", `func` = "", funcText = "", accent = "", accentText = ""

    /// `other` wins where it has a value.
    func over(_ other: ColorOverrides) -> ColorOverrides {
        func p(_ a: String, _ b: String) -> String { b.isEmpty ? a : b }
        return ColorOverrides(background: p(background, other.background), key: p(key, other.key), keyText: p(keyText, other.keyText),
                              func: p(self.func, other.func), funcText: p(funcText, other.funcText),
                              accent: p(accent, other.accent), accentText: p(accentText, other.accentText))
    }
}
